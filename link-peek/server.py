"""link-peek -- finds what is behind a link in a text, for Kevin Texts.

A text can hold a short link like https://maps.app.goo.gl/AbC. The short link
hides the place. The app asks here, and this service asks Google where the
link goes. It reads ONLY the "go to" address (the Location header) and never
the page. The place name and address are in that address.

Any other web link gets a website preview: website.py reads the page's title,
a few words and its picture, so the phone never asks the website.

  POST /api/link/peek   the app. Body {"url": "<link>"}. Its Kevin
                        login (Bearer) is checked with the chat server
                        (GET /api/user).
                        A short Maps link gives {"found": true, "name",
                        "address", "lat", "lng"}. Another web link gives
                        {"found": true, "title", "description", "picture"}
                        (base64, or ""). Or {"found": false}.
  GET  /health          the liveness probe.

For a short Maps link (maps.app.goo.gl, or goo.gl with a /maps/ path), each
"go to" step must stay on those hosts or Google's own Maps pages. What a
website may and may not do is in website.py.

Nothing is written to disk and no link is logged. Answers are kept in memory
for a day, so a link that is shown many times is asked about once. A failed
ask (no network, a timeout, a 5xx) is not kept, so it is asked again.
Limits: 300 places and 300 websites a person a day.
"""
import hashlib
import http.client
import http.server
import json
import os
import re
import threading
import time
import urllib.error
import urllib.parse
import urllib.request

import website
from website import AskFailed

CHAT_URL = os.environ.get("CHAT_URL", "").rstrip("/")
PORT = int(os.environ.get("PORT", "9910"))

MAX_BODY = 4096
MAX_STEPS = 3
MAX_PER_DAY = 300
KEEP_ANSWER = 86400
# Previews hold pictures, and the container has 128 MB.
MAX_KEPT_PREVIEW_BYTES = 24 * 1024 * 1024
SHORT_HOSTS = ("maps.app.goo.gl", "goo.gl")
PLACE_HOSTS = ("www.google.com", "google.com", "maps.google.com")

# The chat server refuses clients that are not a browser (as errand-runner).
UA = ("Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 (KHTML, like Gecko) "
      "Chrome/130.0.0.0 Safari/537.36")

_lock = threading.Lock()
_logins = {}
_answers = {}
_previews = {}
_counts = {}


def who_is(token, ask=None):
    """The email behind a Kevin login, or None. Cached for a minute."""
    if not token or not CHAT_URL:
        return None
    hit = _logins.get(token)
    if hit and time.time() - hit[1] < 60:
        return hit[0]
    ask = ask or _ask_chat
    email = ask(token)
    if len(_logins) > 200:
        _logins.clear()
    if email:
        _logins[token] = (email, time.time())
    return email


def _ask_chat(token):
    req = urllib.request.Request(CHAT_URL + "/api/user", headers={
        "Authorization": "Bearer " + token, "User-Agent": UA})
    try:
        # CHAT_URL is fixed config, not user input.
        # nosemgrep: python.lang.security.audit.dynamic-urllib-use-detected.dynamic-urllib-use-detected
        with urllib.request.urlopen(req, timeout=10) as r:
            email = json.load(r).get("email", "")
    except (OSError, ValueError, AttributeError):
        return None
    return email if isinstance(email, str) and "@" in email else None


def is_short_link(url):
    """True for a short Google Maps link we may ask about."""
    try:
        parts = urllib.parse.urlsplit(url)
    except ValueError:
        return False
    # "https://x@maps.app.goo.gl" is refused: no user part in a link.
    if parts.scheme != "https" or "@" in parts.netloc:
        return False
    # Reading the port raises for one that is not a number.
    try:
        port = parts.port
    except ValueError:
        return False
    if port not in (None, 443):
        return False
    host = (parts.hostname or "").lower()
    if host == "maps.app.goo.gl":
        return len(parts.path) > 1
    if host == "goo.gl":
        return parts.path.startswith("/maps/")
    return False


def is_place_page(url):
    """True for a Google Maps page address (where a short link ends)."""
    try:
        parts = urllib.parse.urlsplit(url)
    except ValueError:
        return False
    host = (parts.hostname or "").lower()
    return parts.scheme == "https" and host in PLACE_HOSTS and (
        parts.path.startswith("/maps") or host == "maps.google.com")


def place_from(url):
    """The name, address and spot in a Google Maps page address, or None."""
    parts = urllib.parse.urlsplit(url)
    path = parts.path
    words = ""
    match = re.match(r"/maps/(?:place|search)/([^/]+)", path)
    if match:
        words = urllib.parse.unquote_plus(match.group(1))
    else:
        query = urllib.parse.parse_qs(parts.query)
        words = (query.get("q") or query.get("query") or [""])[0]
    lat, lng = spot_from(path)
    words = words.strip()
    if not words and lat is None:
        return None
    return split_place(words, lat, lng)


def spot_from(path):
    """The map spot in a Maps path ("!3d<lat>!4d<lng>" or "@lat,lng"), or Nones."""
    match = re.search(r"!3d(-?\d+(?:\.\d+)?)!4d(-?\d+(?:\.\d+)?)", path)
    if not match:
        match = re.search(r"/@(-?\d+(?:\.\d+)?),(-?\d+(?:\.\d+)?)", path)
    if not match:
        return None, None
    lat, lng = float(match.group(1)), float(match.group(2))
    if abs(lat) > 90 or abs(lng) > 180:
        return None, None
    return lat, lng


def split_place(words, lat, lng):
    """Split "Name, 1 Main St, Town" into a name and an address."""
    name, address = words, ""
    if ", " in words:
        first, rest = words.split(", ", 1)
        # "613 S Main St, Springfield" is an address with no place name;
        # "7-Eleven, 1 Main St" is a name (no space after the number).
        if not re.match(r"\d+[A-Za-z]?\s", first):
            name, address = first, rest
    return {
        "found": True,
        "name": name[:120],
        "address": address[:200],
        "lat": lat,
        "lng": lng,
    }


class _NoFollow(urllib.request.HTTPRedirectHandler):
    """Hands a "go to" answer back to us instead of following it."""

    def redirect_request(self, *args, **kwargs):
        return None


_opener = urllib.request.build_opener(_NoFollow)


def next_step(url):
    """Ask once and give the "go to" address, or None. The page is not read.
    Raises AskFailed when there was no real answer, so it is not kept."""
    req = urllib.request.Request(url, method="HEAD", headers={"User-Agent": UA})
    try:
        with _opener.open(req, timeout=8):
            return None
    except urllib.error.HTTPError as answer:
        if answer.code >= 500:
            raise AskFailed() from None
        if answer.code not in (301, 302, 303, 307, 308):
            return None
        target = answer.headers.get("Location", "")
        return urllib.parse.urljoin(url, target) if target else None
    except (OSError, http.client.HTTPException):
        raise AskFailed() from None
    except ValueError:
        return None


def peek(url, step=None):
    """Follow a short link step by step, staying on Google's Maps hosts."""
    step = step or next_step
    if not is_short_link(url):
        return {"found": False}
    for _ in range(MAX_STEPS):
        url = step(url)
        if not url:
            return {"found": False}
        if is_place_page(url):
            return place_from(url) or {"found": False}
        if not is_short_link(url):
            return {"found": False}
    return {"found": False}


def over_limit(email, kind="place", now=None):
    """Count one look-up of this kind for this person; True if past today's
    limit. Websites count apart, so they can't use up the places."""
    now = now or time.time()
    day = time.strftime("%Y%m%d", time.gmtime(now))
    tag = hashlib.sha256(email.strip().lower().encode()).hexdigest()[:12]
    count_key = kind + ":" + tag
    with _lock:
        # A new day starts every count again.
        if _counts.get("day") != day:
            _counts.clear()
            _counts["day"] = day
        _counts[count_key] = _counts.get(count_key, 0) + 1
        return _counts[count_key] > MAX_PER_DAY


def answer_for(url, step=None, now=None):
    """The kept answer for a link, or a fresh one. Keyed by a hash only."""
    now = now or time.time()
    key = hashlib.sha256(url.encode()).hexdigest()
    with _lock:
        hit = _answers.get(key)
        if hit and now - hit[1] < KEEP_ANSWER:
            return hit[0]
    try:
        result = peek(url, step)
    except AskFailed:
        return {"found": False}
    with _lock:
        if len(_answers) > 2000:
            _answers.clear()
        _answers[key] = (result, now)
    return result


def preview_for(url, now=None):
    """The kept website preview for a link, or a fresh one. Keyed by a hash."""
    now = now or time.time()
    key = hashlib.sha256(url.encode()).hexdigest()
    with _lock:
        hit = _previews.get(key)
        if hit and now - hit[1] < KEEP_ANSWER:
            return hit[0]
    try:
        preview = website.website_preview(url)
    except AskFailed:
        return website.NO_PREVIEW
    with _lock:
        _previews.pop(key, None)
        _previews[key] = (preview, now)
        drop_old_previews()
    return preview


def drop_old_previews():
    """Drop the oldest previews until the rest fit. Call it with the lock."""
    kept_bytes = 0
    for preview, _ in _previews.values():
        kept_bytes += preview_bytes(preview)
    while kept_bytes > MAX_KEPT_PREVIEW_BYTES:
        oldest_key = next(iter(_previews))
        oldest_preview, _ = _previews.pop(oldest_key)
        kept_bytes -= preview_bytes(oldest_preview)


def preview_bytes(preview):
    """About how much memory a kept preview takes."""
    return 2048 + len(preview.get("picture", ""))


class Api(http.server.BaseHTTPRequestHandler):
    server_version = "link-peek"
    # Seconds a connection may sit silent, so idle ones cannot use up threads.
    timeout = 60

    def log_message(self, *a):
        pass

    def _send(self, code, obj):
        data = json.dumps(obj).encode()
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data)))
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
        self.wfile.write(data)

    def do_GET(self):
        if self.path.split("?", 1)[0] == "/health":
            return self._send(200, {"ok": True})
        return self._send(404, {"error": "not found"})

    def do_POST(self):
        if self.path.split("?", 1)[0] != "/api/link/peek":
            return self._send(404, {"error": "not found"})
        auth = self.headers.get("Authorization", "")
        email = who_is(auth[7:] if auth.startswith("Bearer ") else "")
        if not email:
            return self._send(401, {"error": "sign in to Kevin first"})
        try:
            size = int(self.headers.get("Content-Length", "0"))
        except ValueError:
            size = -1
        if size < 0 or size > MAX_BODY:
            return self._send(400, {"error": "bad length"})
        try:
            url = json.loads(self.rfile.read(size)).get("url", "")
        except (ValueError, AttributeError, RecursionError):
            return self._send(400, {"error": "body is not usable JSON"})
        if not isinstance(url, str):
            return self._send(400, {"error": "not a link"})
        if is_short_link(url):
            return self._answer(email, url, "place", answer_for)
        if website.is_web_link(url):
            return self._answer(email, url, "website", preview_for)
        return self._send(400, {"error": "not a link to look up"})

    def _answer(self, email, url, kind, look_up):
        """Look the link up, unless the person is past today's limit."""
        if over_limit(email, kind):
            return self._send(429, {"error": "too many look-ups today"})
        return self._send(200, look_up(url))


def main():
    server = http.server.ThreadingHTTPServer(("0.0.0.0", PORT), Api)
    server.serve_forever()


if __name__ == "__main__":
    main()
