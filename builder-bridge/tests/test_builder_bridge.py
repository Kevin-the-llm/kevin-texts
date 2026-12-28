"""The builder bridge, against the real relay and the real encryption engine.

A stand-in phone uses the same engine as the app. Only Kevin's login check is
faked, so no network is needed."""
import http.client
import http.server
import json
import os
import sys
import tempfile
import threading
import unittest

TESTS_DIRECTORY = os.path.dirname(os.path.abspath(__file__))
BRIDGE_DIRECTORY = os.path.dirname(TESTS_DIRECTORY)
RELAY_DIRECTORY = os.environ.get(
    "RELAY_DIRECTORY", os.path.join(os.path.dirname(BRIDGE_DIRECTORY), "secure-relay"))
sys.path.insert(0, BRIDGE_DIRECTORY)
sys.path.insert(0, RELAY_DIRECTORY)
os.environ["RELAY_DB"] = os.path.join(tempfile.mkdtemp(), "relay-test.db")

import secure_mls  # noqa: E402

import agents  # noqa: E402
import bridge  # noqa: E402
import chats  # noqa: E402
import login  # noqa: E402
import mailbox  # noqa: E402
import relay  # noqa: E402
from relay_client import RelayClient  # noqa: E402
from store import Store  # noqa: E402

ALEX = "alex@home.example"
SAM = "sam@home.example"
BUILDER_SECRET = "a-long-builder-secret-for-the-tests"
AGENT_SECRET = "a-long-agent-secret-for-the-tests-too"


def fake_who_is(token):
    """Kevin's login check: the token is the email."""
    if token in (ALEX, SAM):
        return token, token.split("@")[0].title()
    return None


class Phone:
    """A person's phone, with the app's engine."""

    def __init__(self, relay_url, account):
        self.account = account
        self.relay = RelayClient(relay_url)
        self.relay.sign_in(account)
        self.engine = secure_mls.SecureMls.open(account, None)
        self.last_id = 0

    def start_chat(self, accounts):
        """Start a chat with these accounts. Gives its id."""
        key_packages = []
        for account in accounts:
            answer = self.relay._call("POST", "/api/key-packages/claim", {"account": account})
            key_packages.append(base64_decode(answer["package"]))
        settings = secure_mls.ChatSettings(name=None, kevin_can_help=False, private=False)
        change = self.engine.start_chat(key_packages, settings)
        self.relay._call("POST", "/api/messages", {
            "kind": "commit", "group": change.chat_id, "epoch": change.epoch,
            "body": base64_encode(change.commit), "to": [],
            "welcome": base64_encode(change.welcome), "welcome_to": accounts,
        })
        self.engine.change_accepted(change.chat_id)
        return change.chat_id

    def send(self, chat_id, body, recipient=agents.BUILDER.account):
        """Seal and send one message in the app's JSON."""
        sealed = self.engine.seal(chat_id, json.dumps(body).encode())
        self.relay.send(chat_id, recipient, sealed)

    def read(self):
        """The new messages on this phone, as the app's JSON."""
        bodies = []
        for message in self.relay.fetch(self.last_id, 0):
            self.last_id = message["id"]
            opened = self.engine.open_message(message["body"])
            if opened.is_text():
                bodies.append(json.loads(opened.body))
        return bodies


def base64_encode(raw):
    """Bytes as the relay's base64 text."""
    return relay.base64.b64encode(raw).decode()


def base64_decode(text):
    """The relay's base64 text as bytes."""
    return relay.base64.b64decode(text)


def start_server(server):
    """Run a server in the background. Gives its port."""
    threading.Thread(target=server.serve_forever, daemon=True).start()
    return server.server_address[1]


class BridgeTest(unittest.TestCase):
    """A fresh relay, bridge and phone for each test. Alex is the owner."""

    def setUp(self):
        if os.path.exists(mailbox.DB_PATH):
            os.remove(mailbox.DB_PATH)
        mailbox.init()
        login.who_is = fake_who_is
        agents.BUILDER.secret = BUILDER_SECRET
        agents.BUILDER.people = frozenset({ALEX, SAM})
        self.relay_server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), relay.RelayHandler)
        self.relay_url = "http://127.0.0.1:%d" % start_server(self.relay_server)
        self.db_path = os.path.join(tempfile.mkdtemp(), "bridge.db")
        self.builder = self.open_builder()
        self.builder.listen_once(0)
        self.bridge_server = bridge.make_server(("127.0.0.1", 0), self.builder, AGENT_SECRET)
        self.bridge_port = start_server(self.bridge_server)
        self.alex = Phone(self.relay_url, ALEX)

    def tearDown(self):
        for server in (self.bridge_server, self.relay_server):
            server.shutdown()
            server.server_close()

    def open_builder(self):
        """The builder from the file, as after a restart."""
        builder = chats.BuilderChats(
            Store(self.db_path), RelayClient(self.relay_url), BUILDER_SECRET, frozenset({ALEX}))
        self.addCleanup(builder.store.connection.close)
        builder.open()
        return builder

    def start_confirmed_chat(self):
        """Alex starts the chat and the owner confirms the phone. Gives the chat's id."""
        chat_id = self.alex.start_chat([agents.BUILDER.account])
        self.builder.listen_once(0)
        self.alex.read()
        number = self.alex.engine.safety_number(chat_id, agents.BUILDER.account)
        self.assertTrue(self.builder.confirm_phone(ALEX, number))
        return chat_id

    def call(self, method, path, body=None, secret=AGENT_SECRET):
        """(status, JSON answer) for one request from the agent."""
        connection = http.client.HTTPConnection("127.0.0.1", self.bridge_port, timeout=10)
        raw = json.dumps(body).encode() if body is not None else None
        connection.request(method, path, body=raw, headers={"Authorization": "Bearer " + secret})
        response = connection.getresponse()
        answer = json.loads(response.read())
        connection.close()
        return response.status, answer

    def ask(self):
        """Ask Alex something. Gives the question's id."""
        status, answer = self.call(
            "POST", "/v1/questions", {"text": "Restart the web pod?", "valid_seconds": 600})
        self.assertEqual(status, 200)
        self.assertEqual(answer["sent_to"], [ALEX])
        return answer["id"]

    def events(self):
        """Read the relay once, then what the agent sees."""
        self.builder.listen_once(0)
        _, answer = self.call("GET", "/v1/events")
        return answer["events"]


class Talking(BridgeTest):
    def test_text_goes_both_ways(self):
        chat_id = self.start_confirmed_chat()
        status, answer = self.call("POST", "/v1/messages", {"text": "The backup failed."})
        self.assertEqual((status, answer["sent_to"]), (200, [ALEX]))
        self.assertEqual(self.alex.read()[0]["body"], "The backup failed.")
        self.alex.send(chat_id, {"type": "text", "id": "1", "body": "Why?"})
        event = self.events()[0]
        self.assertEqual((event["kind"], event["account"], event["text"]), ("text", ALEX, "Why?"))

    def test_the_app_shows_that_the_builder_is_on_it(self):
        chat_id = self.start_confirmed_chat()
        self.alex.send(chat_id, {"type": "text", "id": "1", "body": "Why?"})
        self.builder.listen_once(0)
        self.assertEqual(self.alex.read(), [{"type": "typing", "on": True}])

    def test_the_typing_note_goes_when_the_agent_does_not_answer(self):
        chat_id = self.start_confirmed_chat()
        self.alex.send(chat_id, {"type": "text", "id": "1", "body": "Thanks."})
        event = self.events()[0]
        self.alex.read()
        self.call("POST", "/v1/events/done", {"up_to": event["id"]})
        self.assertEqual(self.alex.read(), [{"type": "typing", "on": False}])

    def test_an_answer_needs_no_second_typing_note(self):
        chat_id = self.start_confirmed_chat()
        self.alex.send(chat_id, {"type": "text", "id": "1", "body": "Why?"})
        event = self.events()[0]
        self.call("POST", "/v1/messages", {"text": "Because."})
        self.call("POST", "/v1/events/done", {"up_to": event["id"]})
        self.assertEqual([body["type"] for body in self.alex.read()], ["typing", "text"])

    def test_read_events_go_away(self):
        chat_id = self.start_confirmed_chat()
        self.alex.send(chat_id, {"type": "text", "id": "1", "body": "Hello"})
        event = self.events()[0]
        self.call("POST", "/v1/events/done", {"up_to": event["id"]})
        self.assertEqual(self.events(), [])

    def test_a_restart_keeps_the_chat(self):
        chat_id = self.start_confirmed_chat()
        restarted = self.open_builder()
        restarted.tell("I am back.")
        self.assertEqual(self.alex.read()[0]["body"], "I am back.")
        self.alex.send(chat_id, {"type": "text", "id": "1", "body": "Good"})
        restarted.listen_once(0)
        self.assertEqual(restarted.events(0, 0)[0]["text"], "Good")

    def test_an_ended_login_is_renewed_and_the_chat_stays(self):
        self.start_confirmed_chat()
        mailbox.drop_account_devices(agents.BUILDER.account)
        with self.assertRaises(chats.RelayRefused) as refused:
            self.builder.listen_once(0)
        self.builder._recover(refused.exception)
        self.builder.listen_once(0)
        self.builder.tell("Still here.")
        self.assertEqual(self.alex.read()[0]["body"], "Still here.")

    def test_waiting_for_events_ends_when_one_comes(self):
        chat_id = self.start_confirmed_chat()
        found = []
        waiting = threading.Thread(target=lambda: found.extend(self.builder.events(0, 20)))
        waiting.start()
        self.alex.send(chat_id, {"type": "text", "id": "1", "body": "Hello"})
        self.builder.listen_once(0)
        waiting.join(timeout=5)
        self.assertEqual(found[0]["text"], "Hello")


class Questions(BridgeTest):
    def test_a_tap_answers_the_question(self):
        chat_id = self.start_confirmed_chat()
        question_id = self.ask()
        shown = self.alex.read()[0]
        self.assertEqual((shown["type"], shown["body"]), ("text", "Restart the web pod?"))
        self.assertEqual(shown["ask"]["id"], question_id)
        self.alex.send(chat_id, {"type": "answer", "ask": question_id, "yes": True})
        event = self.events()[0]
        self.assertEqual((event["kind"], event["question"], event["yes"]),
                         ("answer", question_id, True))

    def test_a_second_answer_changes_nothing(self):
        chat_id = self.start_confirmed_chat()
        question_id = self.ask()
        self.alex.read()
        self.alex.send(chat_id, {"type": "answer", "ask": question_id, "yes": False})
        self.alex.send(chat_id, {"type": "answer", "ask": question_id, "yes": True})
        events = self.events()
        self.assertEqual([event["yes"] for event in events], [False])
        self.assertEqual(self.alex.read()[0]["body"], chats.QUESTION_ENDED)

    def test_an_answer_after_the_end_changes_nothing(self):
        chat_id = self.start_confirmed_chat()
        question_id, _ = self.builder.ask("Restart the web pod?", -1)
        self.alex.send(chat_id, {"type": "answer", "ask": question_id, "yes": True})
        self.assertEqual(self.events(), [])

    def test_the_word_yes_is_only_text(self):
        chat_id = self.start_confirmed_chat()
        self.ask()
        self.alex.send(chat_id, {"type": "text", "id": "1", "body": "yes"})
        self.assertEqual([event["kind"] for event in self.events()], ["text"])

    def test_an_answer_must_be_true_or_false(self):
        chat_id = self.start_confirmed_chat()
        question_id = self.ask()
        self.alex.send(chat_id, {"type": "answer", "ask": question_id, "yes": "true"})
        self.assertEqual(self.events(), [])

    def test_a_question_that_reaches_nobody_is_not_kept(self):
        status, _ = self.call("POST", "/v1/questions", {"text": "Hello?", "valid_seconds": 600})
        self.assertEqual(status, 409)
        count = self.builder.store.connection.execute("SELECT count(*) FROM questions").fetchone()[0]
        self.assertEqual(count, 0)


class WhoMayTalk(BridgeTest):
    def test_a_first_phone_may_talk_but_gets_no_questions(self):
        chat_id = self.alex.start_chat([agents.BUILDER.account])
        self.builder.listen_once(0)
        self.alex.send(chat_id, {"type": "text", "id": "1", "body": "Hello"})
        self.assertEqual(self.events()[0]["text"], "Hello")
        self.assertEqual(self.builder.tell("Hello back."), [ALEX])
        status, _ = self.call("POST", "/v1/questions", {"text": "Restart?", "valid_seconds": 600})
        self.assertEqual(status, 409)

    def test_a_tap_from_a_phone_that_is_not_confirmed_changes_nothing(self):
        chat_id = self.start_confirmed_chat()
        question_id = self.ask()
        self.alex.read()
        self.builder.store.confirm(ALEX, "another phone's number")
        self.alex.send(chat_id, {"type": "answer", "ask": question_id, "yes": True})
        self.assertEqual(self.events(), [])
        self.assertEqual(self.alex.read()[0]["body"], chats.NOT_CONFIRMED)

    def test_a_wrong_safety_number_confirms_nothing(self):
        self.alex.start_chat([agents.BUILDER.account])
        self.builder.listen_once(0)
        self.assertFalse(self.builder.confirm_phone(ALEX, "0" * 60))

    def test_a_new_phone_must_be_confirmed_again(self):
        self.start_confirmed_chat()
        new_phone = Phone(self.relay_url, ALEX)
        chat_id = new_phone.start_chat([agents.BUILDER.account])
        self.builder.listen_once(0)
        self.assertEqual(new_phone.read()[-1]["body"], chats.NOT_CONFIRMED)
        new_phone.send(chat_id, {"type": "text", "id": "1", "body": "Hello"})
        self.assertEqual(self.events(), [])
        number = new_phone.engine.safety_number(chat_id, agents.BUILDER.account)
        self.assertTrue(self.builder.confirm_phone(ALEX, number))
        new_phone.send(chat_id, {"type": "text", "id": "2", "body": "Hello again"})
        self.assertEqual(self.events()[0]["text"], "Hello again")

    def test_someone_not_on_the_list_gets_no_chat(self):
        sam = Phone(self.relay_url, SAM)
        sam.start_chat([agents.BUILDER.account])
        self.builder.listen_once(0)
        self.assertEqual(self.builder.engine.chat_ids(), [])
        self.assertEqual(sam.read(), [])

    def test_another_agent_uses_the_same_bridge(self):
        security_secret = "a-long-security-secret-for-the-tests"
        agents.SECURITY.secret = security_secret
        agents.SECURITY.people = frozenset({ALEX})
        self.addCleanup(setattr, agents.SECURITY, "secret", "")
        security = chats.BuilderChats(
            Store(os.path.join(tempfile.mkdtemp(), "security.db")), RelayClient(self.relay_url),
            security_secret, frozenset({ALEX}))
        self.addCleanup(security.store.connection.close)
        security.open()
        security.listen_once(0)
        self.alex.start_chat([agents.SECURITY.account])
        security.listen_once(0)
        self.assertEqual(security.tell("A flaw affects your server."), [ALEX])
        self.assertEqual(self.alex.read()[-1]["body"], "A flaw affects your server.")

    def test_a_chat_with_a_third_person_is_left_out(self):
        sam = Phone(self.relay_url, SAM)
        sam.relay.upload_key_packages(sam.engine.new_key_packages(1))
        self.alex.start_chat([agents.BUILDER.account, SAM])
        self.builder.listen_once(0)
        self.assertEqual(self.builder.engine.chat_ids(), [])

    def test_adding_a_third_person_later_ends_the_talking(self):
        chat_id = self.start_confirmed_chat()
        sam = Phone(self.relay_url, SAM)
        key_package = sam.engine.new_key_packages(1)[0]
        change = self.alex.engine.add_people(chat_id, [key_package])
        self.alex.relay._call("POST", "/api/messages", {
            "kind": "commit", "group": chat_id, "epoch": change.epoch,
            "body": base64_encode(change.commit), "to": [agents.BUILDER.account],
            "welcome": base64_encode(change.welcome), "welcome_to": [SAM],
        })
        self.alex.engine.change_accepted(chat_id)
        self.builder.listen_once(0)
        with self.assertRaises(chats.NobodyToTell):
            self.builder.tell("The backup failed.")


class Doors(BridgeTest):
    def test_the_status_reaches_the_app(self):
        status, _ = self.call("POST", "/v1/status", {"status": "cpu"})
        self.assertEqual(status, 200)
        self.assertEqual(self.alex.relay._call("GET", "/api/me")["builder"]["status"], "cpu")
        status, _ = self.call("POST", "/v1/status", {"status": "purple"})
        self.assertEqual(status, 400)

    def test_the_agents_secret_is_needed(self):
        for method, path in (("GET", "/v1/events"), ("POST", "/v1/messages"), ("POST", "/v1/questions")):
            status, _ = self.call(method, path, {"text": "Hello"}, secret="wrong")
            self.assertEqual(status, 401, path)

    def test_health_needs_no_secret(self):
        status, _ = self.call("GET", "/healthz", secret="")
        self.assertEqual(status, 200)

    def test_health_fails_when_the_relay_was_silent_too_long(self):
        self.builder.last_heard = 0.0
        status, _ = self.call("GET", "/healthz", secret="")
        self.assertEqual(status, 503)

    def test_bad_requests_are_refused(self):
        bad_requests = (
            ("/v1/messages", {"text": ""}),
            ("/v1/messages", {"text": "x" * 8001}),
            ("/v1/questions", {"text": "Restart?"}),
            ("/v1/questions", {"text": "Restart?", "valid_seconds": True}),
            ("/v1/questions", {"text": "Restart?", "valid_seconds": 5}),
            ("/v1/events/done", {"up_to": -1}),
        )
        for path, body in bad_requests:
            status, _ = self.call("POST", path, body)
            self.assertEqual(status, 400, (path, body))

    def test_the_file_is_for_its_own_user_only(self):
        self.assertEqual(os.stat(self.db_path).st_mode & 0o777, 0o600)


if __name__ == "__main__":
    unittest.main()
