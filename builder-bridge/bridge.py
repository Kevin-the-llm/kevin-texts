"""builder-bridge -- lets a server's repair agent talk in Kevin Texts.

The agent looks after the server and is not part of this repository. It uses
this small HTTP service to write to its owner, ask a yes or no question, and
read what comes back. The bridge does the secure chat (see chats.py) and
decides nothing else.

Every door but /healthz needs the agent's secret as a bearer token:

  GET  /healthz                     200 while the relay answers
  POST /v1/messages                 {"text"} -> {"sent_to": [...]}
  POST /v1/questions                {"text", "valid_seconds"} -> {"id", "sent_to"}
  POST /v1/status                   {"status"}: "gpu", "cpu" or "off", for the app's
                                    light. Say it every 15 seconds or so: the
                                    light turns red after 45 seconds of silence
  GET  /v1/events?after=&wait=      {"events": [...]}, waiting up to `wait` s:
         {"id", "kind": "text", "account", "at", "text"}
         {"id", "kind": "answer", "account", "at", "question", "yes"}
  POST /v1/events/done              {"up_to": id} the agent has these

409: there is nobody to send it to. 503: the relay did not take it.
A question goes only to a confirmed phone. Plain messages need no confirming.

An answer event comes only from a tap on a question's button, on a confirmed
phone, once, and before the question ends. Typed words are always "text".

  python bridge.py confirm ACCOUNT "SAFETY NUMBER"   let this phone answer questions
"""
import hmac
import http.server
import json
import logging
import os
import sys
import threading
import time
import urllib.parse

import chats
from relay_client import RelayClient, RelayRefused
from store import Store

HOST = os.environ.get("BRIDGE_HOST", "127.0.0.1")
PORT = int(os.environ.get("BRIDGE_PORT", "9810"))
DB_PATH = os.environ.get("BRIDGE_DB", "/data/bridge.db")

MIN_SECRET_LENGTH = 32
MAX_REQUEST_BYTES = 64 * 1024
MAX_TEXT_LENGTH = 8000
MAX_WAIT_SECONDS = 50
STATUSES = ("gpu", "cpu", "off")
MAX_VALID_SECONDS = 7 * 24 * 3600
# A round at the relay takes up to 50 seconds, so three missed rounds is a problem.
HEALTHY_SECONDS = 180


class BadRequest(Exception):
    """The request is not something the bridge accepts. The text says why."""


def read_text(body):
    """The message text from a request."""
    text = body.get("text")
    if not isinstance(text, str) or not text.strip() or len(text) > MAX_TEXT_LENGTH:
        raise BadRequest("text must have 1 to %d characters" % MAX_TEXT_LENGTH)
    return text


def read_whole_number(value, name, lowest, highest):
    """A whole number in a range, from a request."""
    try:
        number = int(value)
    except (TypeError, ValueError):
        raise BadRequest(name + " must be a whole number") from None
    if isinstance(value, bool) or not lowest <= number <= highest:
        raise BadRequest("%s must be from %d to %d" % (name, lowest, highest))
    return number


class BridgeHandler(http.server.BaseHTTPRequestHandler):
    """The bridge's HTTP doors. `builder` and `agent_secret` are set by make_server."""

    server_version = "builder-bridge"
    # Seconds a connection may sit silent, so idle ones cannot use up threads.
    timeout = 120
    builder = None
    agent_secret = ""

    def log_message(self, *args):
        """No access log: the agent's requests are not worth a line each."""

    def send_json(self, status, body):
        """Answer with a JSON body."""
        raw = json.dumps(body).encode()
        self.send_response(status)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(raw)))
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
        self.wfile.write(raw)

    def is_agent(self):
        """True when the request has the agent's secret."""
        expected = "Bearer " + self.agent_secret
        given = self.headers.get("Authorization", "")
        return hmac.compare_digest(given.encode(), expected.encode())

    def read_json(self):
        """The request body as a JSON object."""
        length = read_whole_number(
            self.headers.get("Content-Length"), "Content-Length", 1, MAX_REQUEST_BYTES)
        body = chats.read_body(self.rfile.read(length))
        if not body:
            raise BadRequest("the request must be a JSON object")
        return body

    def do_GET(self):
        """Health, and what people wrote or answered."""
        url = urllib.parse.urlsplit(self.path)
        if url.path == "/healthz":
            healthy = time.time() - self.builder.last_heard < HEALTHY_SECONDS
            self.send_json(200 if healthy else 503, {"ok": healthy})
            return
        self.answer(lambda: self.get_events(url))

    def do_POST(self):
        """Send a message, ask a question, or drop read events."""
        doors = {
            "/v1/messages": self.post_message,
            "/v1/questions": self.post_question,
            "/v1/status": self.post_status,
            "/v1/events/done": self.post_events_done,
        }
        door = doors.get(self.path, self.no_such_door)
        self.answer(door)

    def answer(self, door):
        """Run one door for the agent, and turn its problems into a status."""
        if not self.is_agent():
            self.send_json(401, {"error": "the agent's secret is missing or wrong"})
            return
        try:
            status, body = door()
        except BadRequest as problem:
            status, body = 400, {"error": str(problem)}
        except chats.NobodyToTell:
            status, body = 409, {"error": "nobody has a chat with the builder that this can go to"}
        except (RelayRefused, OSError):
            status, body = 503, {"error": "the relay did not take the message"}
        self.send_json(status, body)

    def no_such_door(self):
        """Any other path."""
        return 404, {"error": "no such door"}

    def get_events(self, url):
        """GET /v1/events"""
        if url.path != "/v1/events":
            return self.no_such_door()
        query = urllib.parse.parse_qs(url.query)
        after_id = read_whole_number(query.get("after", ["0"])[0], "after", 0, 2**62)
        wait_seconds = read_whole_number(query.get("wait", ["0"])[0], "wait", 0, MAX_WAIT_SECONDS)
        return 200, {"events": self.builder.events(after_id, wait_seconds)}

    def post_message(self):
        """POST /v1/messages"""
        reached = self.builder.tell(read_text(self.read_json()))
        return 200, {"sent_to": reached}

    def post_question(self):
        """POST /v1/questions"""
        body = self.read_json()
        text = read_text(body)
        valid_seconds = read_whole_number(
            body.get("valid_seconds"), "valid_seconds", 60, MAX_VALID_SECONDS)
        question_id, reached = self.builder.ask(text, valid_seconds)
        return 200, {"id": question_id, "sent_to": reached}

    def post_status(self):
        """POST /v1/status"""
        status = self.read_json().get("status")
        if status not in STATUSES:
            raise BadRequest("status must be one of: " + ", ".join(STATUSES))
        self.builder.relay.say_status(status)
        return 200, {}

    def post_events_done(self):
        """POST /v1/events/done"""
        up_to_id = read_whole_number(self.read_json().get("up_to"), "up_to", 0, 2**62)
        self.builder.drop_events(up_to_id)
        return 200, {}


def make_server(address, builder, agent_secret):
    """The HTTP server for one builder."""
    handler = type("Handler", (BridgeHandler,), {"builder": builder, "agent_secret": agent_secret})
    server = http.server.ThreadingHTTPServer(address, handler)
    server.daemon_threads = True
    return server


def secret_from(name):
    """A secret from the environment. Stops the bridge when it is short enough to guess."""
    secret = os.environ.get(name, "").strip()
    if len(secret) < MIN_SECRET_LENGTH:
        raise SystemExit("%s must have at least %d characters" % (name, MIN_SECRET_LENGTH))
    return secret


def people_from(text):
    """The accounts in a comma-separated list, lowercased."""
    people = set()
    for account in text.split(","):
        account = account.strip().lower()
        if account:
            people.add(account)
    return frozenset(people)


def make_builder():
    """The builder's chats, from the environment."""
    relay_url = os.environ.get("RELAY_URL", "")
    people = people_from(os.environ.get("BUILDER_PEOPLE", ""))
    if not relay_url or not people:
        raise SystemExit("RELAY_URL and BUILDER_PEOPLE must be set")
    secret = secret_from("RELAY_BUILDER_SECRET")
    return chats.BuilderChats(Store(DB_PATH), RelayClient(relay_url), secret, people)


def confirm(account, digits):
    """The owner compared this safety number with the person's phone."""
    builder = make_builder()
    builder.open()
    if not builder.confirm_phone(account.lower(), digits):
        raise SystemExit("No chat with %s has that safety number. Nothing changed." % account)
    print("Confirmed. %s can now answer questions on that phone." % account)


def listen_or_stop(builder):
    """Listen until something breaks for good, then end the process.

    A restart picks up the last saved state, which is safer than going on
    with an engine that may be ahead of the file."""
    try:
        builder.listen_forever()
    except Exception:
        logging.exception("the bridge stopped")
        os._exit(1)


def main():
    """Start the bridge."""
    logging.basicConfig(level=logging.INFO, format="%(message)s")
    agent_secret = secret_from("BRIDGE_AGENT_SECRET")
    builder = make_builder()
    builder.open()
    threading.Thread(target=listen_or_stop, args=(builder,), daemon=True).start()
    make_server((HOST, PORT), builder, agent_secret).serve_forever()


if __name__ == "__main__":
    if len(sys.argv) == 4 and sys.argv[1] == "confirm":
        confirm(sys.argv[2], sys.argv[3])
    else:
        main()
