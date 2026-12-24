"""relay_client.py -- the secure chat relay's doors, as the builder uses them."""
import base64
import json
import urllib.error
import urllib.request

REQUEST_SECONDS = 20


class RelayRefused(Exception):
    """The relay said no."""

    def __init__(self, status):
        super().__init__("the relay answered %d" % status)
        self.status = status


class RelayClient:
    """Talks to one relay. `token` is the relay token, once there is one."""

    def __init__(self, server, token=None):
        self.server = server.rstrip("/")
        self.token = token

    def sign_in(self, secret):
        """Swap the builder's secret for a relay token. Gives (token, account)."""
        answer = self._call("POST", "/api/devices", {}, bearer=secret)
        self.token = answer["token"]
        return answer["token"], answer["account"]

    def say_status(self, status):
        """Tell the relay how the builder is doing, for the app's status light."""
        self._call("POST", "/api/builder/status", {"status": status})

    def key_packages_left(self):
        """How many of the builder's key packages wait at the relay."""
        return self._call("GET", "/api/me")["key_packages"]

    def upload_key_packages(self, packages):
        """Hand over fresh key packages, so people can start a chat."""
        encoded = [base64.b64encode(package).decode() for package in packages]
        self._call("POST", "/api/key-packages", {"packages": encoded})

    def send(self, chat_id, account, sealed, ephemeral=False):
        """Pass a sealed message to one person. The relay drops an ephemeral one
        that is not read within a minute."""
        self._call("POST", "/api/messages", {
            "kind": "message", "group": chat_id, "to": [account],
            "body": base64.b64encode(sealed).decode(), "ephemeral": ephemeral,
        })

    def fetch(self, after_id, wait_seconds):
        """Messages newer than `after_id`. With none, the relay waits for some."""
        path = "/api/messages?after=%d&wait=%d" % (after_id, wait_seconds)
        messages = self._call("GET", path, extra_seconds=wait_seconds)["messages"]
        for message in messages:
            message["body"] = base64.b64decode(message["body"])
        return messages

    def done(self, up_to_id):
        """These are saved here, so the relay can forget them."""
        self._call("POST", "/api/messages/done", {"up_to": up_to_id})

    def _call(self, method, path, body=None, bearer=None, extra_seconds=0):
        """One request. Raises RelayRefused for a "no", OSError when out of reach."""
        raw = None
        if body is not None:
            raw = json.dumps(body).encode()
        request = urllib.request.Request(self.server + path, data=raw, method=method, headers={
            "Authorization": "Bearer " + (bearer or self.token or ""),
            "Content-Type": "application/json",
        })
        try:
            # The URL is fixed config (env), not user input.
            # nosemgrep: python.lang.security.audit.dynamic-urllib-use-detected.dynamic-urllib-use-detected
            with urllib.request.urlopen(request, timeout=REQUEST_SECONDS + extra_seconds) as response:
                return json.load(response)
        except urllib.error.HTTPError as problem:
            raise RelayRefused(problem.code) from None
