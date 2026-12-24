"""chats.py -- the builder's side of secure chat.

The builder is a member of a chat like a phone is, with the app's own MLS
engine (native/secure_mls). It talks only in a chat with exactly one person
from the bridge's list. A tap on Yes or No counts only from a phone whose
safety number the owner confirmed on the server.
"""
import json
import logging
import threading
import time
import uuid

import secure_mls

from relay_client import RelayRefused

log = logging.getLogger("builder-bridge")

KEY_PACKAGES_LOW = 5
KEY_PACKAGES_BATCH = 20
WAIT_SECONDS = 50
RETRY_SECONDS = 10

NOT_CONFIRMED = (
    "I can't use that from this phone yet. Confirm this chat's safety number on the server "
    "first. The builder bridge's part of the README says how."
)
QUESTION_ENDED = "That question has already ended, so your answer changed nothing."


class NobodyToTell(Exception):
    """No person on the list has a chat that this may go to."""


class BuilderChats:
    """The builder's chats, kept in `store` and moved through `relay`."""

    def __init__(self, store, relay, secret, people):
        self.store = store
        self.relay = relay
        self.secret = secret
        self.people = people
        self.engine = None
        self.last_heard = 0.0
        # Chats that show the builder as typing: chat id -> account.
        self.typing_in = {}
        # The engine, the store and what is sent change together, one caller at a time.
        self.lock = threading.Lock()
        self.news = threading.Condition()

    def open(self):
        """Pick up the saved keys and login, or sign in for the first time."""
        saved_token = self.store.get("relay_token")
        saved_engine = self.store.get("engine")
        if saved_token is None or saved_engine is None:
            self.sign_in()
            return
        self.relay.token = saved_token
        self.engine = secure_mls.SecureMls.open(self.store.get("account"), saved_engine)

    def sign_in(self):
        """Get a relay token with the builder's secret. The keys and chats stay."""
        with self.lock:
            token, account = self.relay.sign_in(self.secret)
            if self.engine is None:
                self.engine = secure_mls.SecureMls.open(account, None)
            self.store.set("relay_token", token)
            self.store.set("account", account)
            self._save()

    def _save(self):
        """Write the engine and the store's other changes together."""
        self.store.set("engine", self.engine.save())
        self.store.save()

    def listen_forever(self):
        """Read new messages until the process ends."""
        while True:
            try:
                self.listen_once(WAIT_SECONDS)
            except RelayRefused as problem:
                log.warning("%s", problem)
                self._recover(problem)
            except OSError as problem:
                log.warning("the relay is out of reach: %s", type(problem).__name__)
                time.sleep(RETRY_SECONDS)

    def _recover(self, problem):
        """Sign in again when the relay token ended. Otherwise just wait."""
        if problem.status == 401:
            try:
                self.sign_in()
                return
            except (RelayRefused, OSError) as second_problem:
                log.warning("could not sign in: %s", second_problem)
        time.sleep(RETRY_SECONDS)

    def listen_once(self, wait_seconds):
        """One round: top up key packages, then wait for messages and read them."""
        self._top_up_key_packages()
        last_id = int(self.store.get("last_message") or 0)
        messages = self.relay.fetch(last_id, wait_seconds)
        self.last_heard = time.time()
        if not messages:
            return
        # Messages to send back once everything is saved: (chat_id, account, body).
        replies = []
        with self.lock:
            for message in messages:
                replies.extend(self._read(message))
            self.store.set("last_message", messages[-1]["id"])
            self._save()
        # Only after both are saved, so a crash can't lose a message.
        self.relay.done(messages[-1]["id"])
        with self.news:
            self.news.notify_all()
        for chat_id, account, body in replies:
            with self.lock:
                self._send(chat_id, account, body)

    def _top_up_key_packages(self):
        """Keep enough key packages at the relay that people can start a chat."""
        if self.relay.key_packages_left() >= KEY_PACKAGES_LOW:
            return
        with self.lock:
            packages = self.engine.new_key_packages(KEY_PACKAGES_BATCH)
            # Saved first: the private halves must not be lost once the public ones are out.
            self._save()
        self.relay.upload_key_packages(packages)

    def _read(self, message):
        """Open one relay message. Gives replies to send, as (chat_id, account, body)."""
        try:
            opened = self.engine.open_message(message["body"])
        except secure_mls.MlsProblem as problem:
            log.warning("a message did not open: %s", type(problem).__name__)
            return []
        if opened.is_joined():
            return self._joined(opened.chat_id, message["sender"])
        if opened.is_removed():
            self.store.drop_chat(opened.chat_id)
        if opened.is_text():
            return self._read_text(opened, message["sender"])
        return []

    def _joined(self, chat_id, sender):
        """Keep a new chat if it is with one person from the list, and only them."""
        members = set(self.engine.chat(chat_id).members)
        if sender not in self.people or members != {self.engine.account(), sender}:
            log.warning("left out a chat that is not with one person from the list")
            self.engine.forget_chat(chat_id)
            return []
        self.store.add_chat(chat_id, sender)
        if self._may_talk(chat_id, sender):
            return []
        return [(chat_id, sender, text_message(NOT_CONFIRMED))]

    def _read_text(self, opened, relay_sender):
        """Queue what a person wrote or answered, for the agent."""
        account = opened.sender
        if account != relay_sender or not self._may_talk(opened.chat_id, account):
            log.warning("left out a message from someone who may not talk to the builder")
            return []
        body = read_body(opened.body)
        if body.get("type") == "text" and isinstance(body.get("body"), str):
            self.store.add_text_event(account, body["body"])
            # The agent can take a while, so the app shows that it is on it. The
            # app takes the note away when the reply comes.
            self.typing_in[opened.chat_id] = account
            return [(opened.chat_id, account, {"type": "typing", "on": True})]
        if body.get("type") == "answer":
            return self._read_answer(opened.chat_id, account, body)
        return []

    def _read_answer(self, chat_id, account, body):
        """Take a tap on Yes or No. Typed words never get here."""
        question_id = body.get("ask")
        said_yes = body.get("yes")
        if not isinstance(question_id, str) or not isinstance(said_yes, bool):
            return []
        if not self._is_confirmed(chat_id, account):
            return [(chat_id, account, text_message(NOT_CONFIRMED))]
        if not self.store.answer_question(question_id, account, said_yes):
            return [(chat_id, account, text_message(QUESTION_ENDED))]
        self.store.add_answer_event(account, question_id, said_yes)
        return []

    def _is_only_with(self, chat_id, account):
        """True when this chat is with this person from the list and nobody else."""
        if account not in self.people:
            return False
        try:
            return set(self.engine.chat(chat_id).members) == {self.engine.account(), account}
        except secure_mls.MlsProblem:
            return False

    def _may_talk(self, chat_id, account):
        """True when plain messages may go both ways: the phone is the first one
        this person used here, or one that the owner confirmed."""
        if not self._is_only_with(chat_id, account):
            return False
        if account not in self.engine.chat(chat_id).changed_keys:
            return True
        return self._is_confirmed(chat_id, account)

    def _is_confirmed(self, chat_id, account):
        """True when the owner confirmed the phone that is in this chat.

        The safety number changes with the phone's key, so a new phone, or a key
        that a taken-over relay swapped, has to be confirmed again."""
        if not self._is_only_with(chat_id, account):
            return False
        return self.engine.safety_number(chat_id, account) == self.store.confirmed_number(account)

    def _newest_chats(self, is_allowed):
        """(chat_id, account) of each person's newest chat that `is_allowed` accepts."""
        chats = []
        for account in sorted(self.people):
            for chat_id in self.store.chats_with(account):
                if is_allowed(chat_id, account):
                    chats.append((chat_id, account))
                    break
        return chats

    def _send(self, chat_id, account, body):
        """Seal and send one message. A typing note is worth nothing a minute later."""
        sealed = self.engine.seal(chat_id, json.dumps(body).encode())
        # Saved before it leaves: a sealing key must never be used twice.
        self._save()
        self.relay.send(chat_id, account, sealed, ephemeral=body["type"] == "typing")

    def _send_to_everyone(self, body, is_allowed):
        """Send to each person's newest allowed chat. Gives the accounts it reached."""
        chats = self._newest_chats(is_allowed)
        if not chats:
            raise NobodyToTell()
        reached = []
        last_problem = None
        for chat_id, account in chats:
            try:
                self._send(chat_id, account, body)
                self.typing_in.pop(chat_id, None)
                reached.append(account)
            except (RelayRefused, OSError) as problem:
                last_problem = problem
        if not reached:
            raise last_problem
        return reached

    def tell(self, text):
        """Send a plain message. Gives the accounts it reached."""
        with self.lock:
            return self._send_to_everyone(text_message(text), self._may_talk)

    def ask(self, text, valid_seconds):
        """Ask a yes or no question. Gives (question id, accounts it reached)."""
        question_id = str(uuid.uuid4())
        expires_at = time.time() + valid_seconds
        body = text_message(text)
        # An app without the buttons ignores "ask" and shows the text.
        body["ask"] = {"id": question_id, "expires": int(expires_at * 1000)}
        with self.lock:
            self.store.add_question(question_id, text, expires_at)
            try:
                reached = self._send_to_everyone(body, self._is_confirmed)
            except (NobodyToTell, RelayRefused, OSError):
                self.store.drop_question(question_id)
                self.store.save()
                raise
        return question_id, reached

    def events(self, after_id, wait_seconds):
        """What people wrote or answered. With nothing new, wait for it."""
        deadline = time.monotonic() + wait_seconds
        while True:
            with self.news:
                with self.lock:
                    events = self.store.events_after(after_id)
                time_left = deadline - time.monotonic()
                if events or time_left <= 0:
                    return events
                self.news.wait(time_left)

    def drop_events(self, up_to_id):
        """The agent has these events."""
        with self.lock:
            self.store.drop_events(up_to_id)
            self.store.save()
            if not self.store.events_after(0):
                self._stop_typing()

    def _stop_typing(self):
        """Take the typing note away where the agent chose not to answer."""
        for chat_id, account in self.typing_in.items():
            try:
                self._send(chat_id, account, {"type": "typing", "on": False})
            except (RelayRefused, OSError) as problem:
                log.warning("could not take a typing note away: %s", type(problem).__name__)
        self.typing_in.clear()

    def confirm_phone(self, account, digits):
        """Let the phone with this safety number answer. False if no chat has it."""
        number = "".join(digits.split())
        for chat_id in self.store.chats_with(account):
            if "".join(self.engine.safety_number(chat_id, account).split()) == number:
                self.store.confirm(account, self.engine.safety_number(chat_id, account))
                self.store.save()
                return True
        return False


def text_message(text):
    """A chat message in the app's own JSON."""
    return {"type": "text", "id": str(uuid.uuid4()), "body": text, "sent": int(time.time() * 1000)}


def read_body(raw):
    """The JSON object inside a message, or an empty one."""
    try:
        body = json.loads(raw)
    except ValueError:
        return {}
    if not isinstance(body, dict):
        return {}
    return body
