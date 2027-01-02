"""secure-relay -- the home end of Kevin Texts' secure chat.

Secure chat is end-to-end encrypted with MLS (RFC 9420) on the phones, using
a post-quantum ciphersuite (X-Wing). This relay is the "delivery service" MLS
needs, and nothing more: it passes sealed messages between phones. It cannot
read them, and it never holds a key that could.

A phone signs in with its Kevin login (see login.py) and gets a relay token
of its own, so it keeps working in the background after Kevin's short login
runs out. The token works for 30 days; the phone renews it with a fresh Kevin
login before then. Every other door needs that relay token. The server's
agents, if there are any, sign in with secrets of their own (see agents.py).
The doors:

  GET  /healthz                    is the relay up
  POST /api/devices                (Kevin login) sign this phone in: {"token"}
  POST /api/devices/sign-out       this phone's token stops working
  GET  /api/me                     who am I, key packages left, when my token ends,
                                   and the agents I may chat with, each
                                   with its status
  POST /api/builder/status         (agents only) {"status": "gpu"}
  POST /api/key-packages           {"packages": [b64, ...]} store mine
  POST /api/key-packages/claim     {"account": "x"} take one of theirs, once;
                                   429 after too many in an hour
  GET  /api/people?term=           people who use secure chat
  POST /api/messages               send a sealed message or a chat change;
                                   only a chat's members may change it (403)
  GET  /api/messages?after=&wait=  my waiting messages; waits up to `wait` s
  POST /api/messages/done          {"up_to": id} I have everything up to here
  POST /api/files                  leave a sealed picture for a chat's members:
                                   {"group", "to", "body"} gives {"id"}
  GET  /api/files/<id>             a picture left for me: {"body"}
  POST /api/files/done             {"id": id} I have this picture
"""
import base64
import binascii
import http.server
import json
import os
import sys
import threading
import time
import urllib.parse

import agents
import login
import mailbox
import sealed_files

HOST = os.environ.get("RELAY_HOST", "127.0.0.1")
PORT = int(os.environ.get("RELAY_PORT", "9800"))

MAX_REQUEST_BYTES = 512 * 1024
MAX_FILE_REQUEST_BYTES = 1024 * 1024
MAX_SEALED_BYTES = 256 * 1024
MAX_RECIPIENTS = 50
MAX_GROUP_ID_LENGTH = 128
MAX_WAIT_SECONDS = 50
FILE_PATH = "/api/files/"
# One account's messages still waiting in inboxes. Texts are about 1 KB each,
# so only a phone that tries to fill the disk gets here.
MAX_WAITING_BYTES = 64 * 1024 * 1024

# Wakes every waiting phone when anything new lands; each one re-checks its own inbox.
# The count goes up with each send, so a send between a check and a wait is not missed.
_new_mail = threading.Condition()
_sends_so_far = 0


class BadRequest(Exception):
    """The request is not something the relay accepts. The text says why."""


def decode_sealed(value, field, max_bytes=MAX_SEALED_BYTES):
    """Base64 text from the phone, as bytes. Refuses anything too big."""
    if not isinstance(value, str):
        raise BadRequest(field + " must be base64 text")
    try:
        sealed = base64.b64decode(value, validate=True)
    except (binascii.Error, ValueError):
        raise BadRequest(field + " is not base64") from None
    if not sealed or len(sealed) > max_bytes:
        raise BadRequest(field + " is empty or too big")
    return sealed


def check_group_id(value):
    """The chat's MLS group id, as the phone wrote it."""
    if not isinstance(value, str) or not value or len(value) > MAX_GROUP_ID_LENGTH:
        raise BadRequest("group is missing or too long")
    return value


def check_recipients(value, field):
    """A list of accounts that use secure chat."""
    if not isinstance(value, list) or not value or len(value) > MAX_RECIPIENTS:
        raise BadRequest(field + " must list 1 to 50 accounts")
    recipients = []
    for account in value:
        if not isinstance(account, str) or not mailbox.is_person(account):
            raise BadRequest(field + " names someone who does not use secure chat")
        if account not in recipients:
            recipients.append(account)
    return recipients


def check_epoch(value):
    """The MLS epoch a commit was made at."""
    if not isinstance(value, int) or isinstance(value, bool) or value < 0:
        raise BadRequest("epoch must be a whole number")
    return value


def send_message(sender, body):
    """Queue a sealed chat message (or a typing note) for the other members."""
    group_id = check_group_id(body.get("group"))
    recipients = check_recipients(body.get("to"), "to")
    sealed = decode_sealed(body.get("body"), "body")
    ephemeral = body.get("ephemeral") is True
    try:
        newest = mailbox.post_message(sender, group_id, sealed, recipients, ephemeral)
    except mailbox.NotInChat:
        return 403, {"error": "you or someone you sent to is not in this chat"}
    return 200, {"id": newest}


def send_commit(sender, body):
    """Queue a chat change, plus a welcome for anyone it adds. Refused if stale."""
    group_id = check_group_id(body.get("group"))
    epoch = check_epoch(body.get("epoch"))
    commit = decode_sealed(body.get("body"), "body")
    recipients = []
    if body.get("to"):
        recipients = check_recipients(body.get("to"), "to")
    welcome = None
    welcome_recipients = []
    if body.get("welcome") is not None:
        welcome = decode_sealed(body.get("welcome"), "welcome")
        welcome_recipients = check_recipients(body.get("welcome_to"), "welcome_to")
    removed = []
    if body.get("removed"):
        removed = check_recipients(body.get("removed"), "removed")
    try:
        newest = mailbox.post_commit(sender, group_id, epoch, commit, recipients,
                                     welcome, welcome_recipients, removed)
    except mailbox.NotInChat:
        return 403, {"error": "you are not in this chat"}
    except mailbox.MembersLeftOut:
        return 400, {"error": "a change must go to every member of the chat"}
    if newest is None:
        # The epoch tells a phone how far behind it is.
        return 409, {"error": "the chat changed first: read your messages and try again",
                     "epoch": mailbox.current_epoch(group_id)}
    return 200, {"id": newest, "epoch": epoch + 1}


def send(sender, body):
    """Route a send by its kind."""
    kind = body.get("kind")
    if mailbox.waiting_bytes_from(sender) > MAX_WAITING_BYTES:
        return 429, {"error": "too much is waiting to be read: try again later"}
    if kind == "message":
        status, answer = send_message(sender, body)
    elif kind == "commit":
        status, answer = send_commit(sender, body)
    else:
        raise BadRequest("kind must be message or commit")
    if status == 200:
        announce_new_mail()
    return status, answer


def announce_new_mail():
    """Count this send and wake every waiting phone."""
    global _sends_so_far
    with _new_mail:
        _sends_so_far += 1
        _new_mail.notify_all()


def sends_so_far():
    """How many sends have landed since the relay started."""
    with _new_mail:
        return _sends_so_far


def store_key_packages(account, body):
    """Keep this person's fresh key packages."""
    packages = body.get("packages")
    if not isinstance(packages, list) or not packages or len(packages) > mailbox.MAX_KEY_PACKAGES:
        raise BadRequest("packages must list 1 to 100 key packages")
    decoded = []
    for package in packages:
        decoded.append(decode_sealed(package, "packages"))
    waiting = mailbox.add_key_packages(account, decoded)
    return 200, {"key_packages": waiting}


def may_claim_from(claimer, account):
    """False when an agent is on one side and the claim is not allowed.

    Only its own people may add an agent to a chat, and an agent never adds
    anyone: it waits until a person starts the chat."""
    if agents.with_account(claimer) is not None:
        return False
    agent = agents.with_account(account)
    if agent is not None:
        return agent.may_chat(mailbox.email_of(claimer))
    return True


def agents_for(account):
    """The agents as this person's phone shows them.

    Not one that isn't signed in, because nobody would answer."""
    email = mailbox.email_of(account)
    shown = []
    for agent in agents.ALL_AGENTS:
        if agent.may_chat(email) and mailbox.has_device(agent.account):
            shown.append({"account": agent.account, "name": agent.name, "status": agent.status_now()})
    return shown


def builder_among(shown_agents):
    """The builder, or None. Apps from before the security agent read only this."""
    for shown in shown_agents:
        if shown["account"] == agents.BUILDER.account:
            return shown
    return None


def note_agent_status(account, body):
    """An agent says how it is doing."""
    agent = agents.with_account(account)
    if agent is None:
        return 403, {"error": "only an agent has a status"}
    status = body.get("status")
    if status not in agents.STATUSES:
        raise BadRequest("status must be one of: " + ", ".join(agents.STATUSES))
    agent.set_status(status)
    return 200, {}


def people_answer(term, asking_account):
    """The JSON shape of a people search. An agent is not a person."""
    people = []
    for person in mailbox.find_people(term, asking_account):
        if agents.with_account(person["account"]) is None:
            people.append(person)
    return {"people": people}


def claim_key_package(claimer, body):
    """Give out one key package of another person, so they can be added to a chat."""
    account = body.get("account")
    if not isinstance(account, str) or not account:
        raise BadRequest("account is missing")
    if not may_claim_from(claimer, account):
        return 403, {"error": "you can't start a chat with this account"}
    try:
        package = mailbox.take_key_package(claimer, account)
    except mailbox.TooManyClaims:
        return 429, {"error": "too many new chats in an hour: try again later"}
    if package is None:
        return 404, {"error": "that person's phone has not set up secure chat yet"}
    return 200, {"package": base64.b64encode(package).decode()}


def read_number(query, name, default):
    """A whole number from the query string, or `default`."""
    values = query.get(name)
    if not values:
        return default
    try:
        return int(values[0])
    except ValueError:
        raise BadRequest(name + " must be a whole number") from None


def wait_for_messages(account, after_id, wait_seconds):
    """This person's new messages. With none, wait up to `wait_seconds` for some."""
    deadline = time.monotonic() + max(0, min(wait_seconds, MAX_WAIT_SECONDS))
    seen = sends_so_far()
    messages = mailbox.waiting_for(account, after_id)
    while not messages:
        time_left = deadline - time.monotonic()
        if time_left <= 0:
            break
        with _new_mail:
            _new_mail.wait_for(lambda: _sends_so_far != seen, time_left)
        seen = sends_so_far()
        messages = mailbox.waiting_for(account, after_id)
    return messages


def messages_answer(messages):
    """The JSON shape the phone reads: bodies as base64."""
    shown = []
    for message in messages:
        shown.append({
            "id": message["id"],
            "sender": message["sender"],
            "group": message["group"],
            "kind": message["kind"],
            "body": base64.b64encode(message["body"]).decode(),
        })
    return {"messages": shown}


def mark_delivered(account, body):
    """Forget what the phone already has."""
    up_to_id = body.get("up_to")
    if not isinstance(up_to_id, int) or isinstance(up_to_id, bool):
        raise BadRequest("up_to must be a whole number")
    mailbox.drop_delivered(account, up_to_id)
    return 200, {}


def store_file(sender, body):
    """Keep a sealed picture until the chat's other members have fetched it."""
    group_id = check_group_id(body.get("group"))
    recipients = check_recipients(body.get("to"), "to")
    sealed = decode_sealed(body.get("body"), "body", sealed_files.MAX_FILE_BYTES)
    try:
        file_id = sealed_files.add(sender, group_id, sealed, recipients)
    except mailbox.NotInChat:
        return 403, {"error": "you or someone you sent to is not in this chat"}
    except sealed_files.NoRoom:
        # Not 429: the phone tries that again forever, and its new messages would wait behind it.
        return 413, {"error": "too many pictures are waiting to be fetched"}
    return 200, {"id": file_id}


def file_answer(account, file_id):
    """One sealed picture, for a phone it was left for."""
    sealed = sealed_files.read(account, file_id)
    if sealed is None:
        return 404, {"error": "that picture is not here"}
    return 200, {"body": base64.b64encode(sealed).decode()}


def mark_file_fetched(account, body):
    """Forget a picture this phone already has."""
    file_id = body.get("id")
    if not isinstance(file_id, str) or not file_id:
        raise BadRequest("id is missing")
    sealed_files.mark_fetched(account, file_id)
    return 200, {}


class RelayHandler(http.server.BaseHTTPRequestHandler):
    """The relay's HTTP doors."""

    server_version = "secure-relay"
    # Seconds a connection may sit silent, so idle ones cannot use up threads.
    timeout = 120

    def log_message(self, *args):
        """No access log: who talks to whom, and when, is private too."""

    def send_json(self, status, body):
        """Answer with a JSON body."""
        raw = json.dumps(body).encode()
        self.send_response(status)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(raw)))
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
        self.wfile.write(raw)

    def bearer_token(self):
        """The token after "Bearer ", or an empty string."""
        header = self.headers.get("Authorization", "")
        if not header.startswith("Bearer "):
            return ""
        return header[len("Bearer "):]

    def caller(self):
        """(account, name, added_at) behind the phone's relay token, or None after answering 401."""
        token = self.bearer_token()
        who = None
        if token.startswith(mailbox.DEVICE_TOKEN_PREFIX):
            who = mailbox.device_owner(token)
        if who is None:
            self.send_json(401, {"error": "sign in to secure chat again"})
        return who

    def sign_in_device(self):
        """Swap a Kevin login, or an agent's secret, for a relay token."""
        agent = agents.with_secret(self.bearer_token())
        if agent is not None:
            who = (agent.account, agent.name)
        else:
            who = login.who_is(self.bearer_token())
        if who is None:
            self.send_json(401, {"error": "sign in to Kevin again"})
            return
        email, name = who
        account = mailbox.sign_in_person(email, name, login.old_account_key(email))
        token = mailbox.add_device(account)
        self.send_json(200, {"token": token, "account": account, "name": name})

    def read_json(self, max_bytes=MAX_REQUEST_BYTES):
        """The request body as a JSON object."""
        try:
            length = int(self.headers.get("Content-Length") or 0)
        except ValueError:
            raise BadRequest("the request is empty or too big") from None
        if length <= 0 or length > max_bytes:
            raise BadRequest("the request is empty or too big")
        try:
            body = json.loads(self.rfile.read(length))
        except ValueError:
            raise BadRequest("the request is not JSON") from None
        if not isinstance(body, dict):
            raise BadRequest("the request must be a JSON object")
        return body

    def do_GET(self):
        """The read-only doors."""
        url = urllib.parse.urlsplit(self.path)
        path = url.path.rstrip("/")
        if path == "/healthz":
            self.send_json(200, {"ok": True})
            return
        who = self.caller()
        if who is None:
            return
        account, name, added_at = who
        query = urllib.parse.parse_qs(url.query)
        try:
            if path == "/api/me":
                waiting = mailbox.count_key_packages(account)
                expires_at = int(added_at + mailbox.DEVICE_LIFETIME_SECONDS)
                shown_agents = agents_for(account)
                self.send_json(200, {
                    "account": account,
                    "name": name,
                    "key_packages": waiting,
                    "expires_at": expires_at,
                    "builder": builder_among(shown_agents),
                    "agents": shown_agents,
                    # An app must not offer pictures on a relay from before they came.
                    "takes_pictures": True,
                })
            elif path == "/api/people":
                term = query.get("term", [""])[0]
                self.send_json(200, people_answer(term, account))
            elif path == "/api/messages":
                after_id = read_number(query, "after", 0)
                wait_seconds = read_number(query, "wait", 0)
                messages = wait_for_messages(account, after_id, wait_seconds)
                self.send_json(200, messages_answer(messages))
            elif path.startswith(FILE_PATH):
                status, answer = file_answer(account, path[len(FILE_PATH):])
                self.send_json(status, answer)
            else:
                self.send_json(404, {"error": "no such door"})
        except BadRequest as problem:
            self.send_json(400, {"error": str(problem)})

    def do_POST(self):
        """The doors that change something."""
        path = urllib.parse.urlsplit(self.path).path.rstrip("/")
        if path == "/api/devices":
            self.sign_in_device()
            return
        who = self.caller()
        if who is None:
            return
        account = who[0]
        if path == "/api/devices/sign-out":
            mailbox.drop_device(self.bearer_token())
            self.send_json(200, {})
            return
        try:
            max_bytes = MAX_FILE_REQUEST_BYTES if path == "/api/files" else MAX_REQUEST_BYTES
            body = self.read_json(max_bytes)
            if path == "/api/key-packages":
                status, answer = store_key_packages(account, body)
            elif path == "/api/key-packages/claim":
                status, answer = claim_key_package(account, body)
            elif path == "/api/messages":
                status, answer = send(account, body)
            elif path == "/api/messages/done":
                status, answer = mark_delivered(account, body)
            elif path == "/api/files":
                status, answer = store_file(account, body)
            elif path == "/api/files/done":
                status, answer = mark_file_fetched(account, body)
            elif path == "/api/builder/status":
                status, answer = note_agent_status(account, body)
            else:
                status, answer = 404, {"error": "no such door"}
        except BadRequest as problem:
            status, answer = 400, {"error": str(problem)}
        self.send_json(status, answer)


def clean_up_forever():
    """Every few minutes, forget stale typing notes and what nobody came for."""
    while True:
        mailbox.drop_old()
        sealed_files.drop_old()
        time.sleep(300)


def drop_account(account):
    """For a parent at the server: kubectl exec ... python relay.py drop-account NAME."""
    mailbox.init()
    dropped = mailbox.drop_account_devices(account)
    print("dropped %d relay token(s) for %s" % (dropped, account))


def main():
    """Start the relay."""
    agents.check_settings()
    mailbox.init()
    for agent in agents.ALL_AGENTS:
        if not agent.is_on():
            # Its last relay token would otherwise work for up to 30 more days.
            mailbox.drop_account_devices(agent.account)
    threading.Thread(target=clean_up_forever, daemon=True).start()
    server = http.server.ThreadingHTTPServer((HOST, PORT), RelayHandler)
    server.daemon_threads = True
    server.serve_forever()


if __name__ == "__main__":
    if len(sys.argv) == 3 and sys.argv[1] == "drop-account":
        drop_account(sys.argv[2])
    else:
        main()
