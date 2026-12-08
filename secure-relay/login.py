"""login.py -- who is calling, from the Kevin login the app already has.

The phone sends the same bearer token it uses for Kevin. The relay asks
Kevin's chat backend whose it is (GET /api/user), the way the errand runner
does, so secure chat needs no passwords of its own.
"""
import json
import os
import re
import threading
import time
import urllib.request

CHAT_URL = os.environ.get("CHAT_URL", "").rstrip("/")
CACHE_SECONDS = 60
MAX_CACHED = 200

_cache = {}
_cache_lock = threading.Lock()


def account_key(email):
    """The same key memory-mcp and the errand runner use: the email's local part as a slug."""
    local_part = (email or "").split("@")[0]
    slug = re.sub(r"[^a-z0-9]+", "-", local_part.strip().lower())
    return slug.strip("-")[:64]


def who_is(token):
    """(account, name) behind a Kevin login, or None if it is not a valid login."""
    if not token or not CHAT_URL:
        return None
    cached = _cached(token)
    if cached is not None:
        return cached
    user = _ask_chat_backend(token)
    if user is None:
        return None
    account = account_key(user.get("email", ""))
    if not account:
        return None
    name = user.get("name") or account
    _remember(token, (account, name))
    return account, name


def _cached(token):
    """A recent answer for this token, or None."""
    with _cache_lock:
        hit = _cache.get(token)
    if hit is None:
        return None
    answer, checked_at = hit
    if time.time() - checked_at > CACHE_SECONDS:
        return None
    return answer


def _remember(token, answer):
    """Keep an answer for a minute, so a busy phone does not ask Kevin every time."""
    with _cache_lock:
        if len(_cache) > MAX_CACHED:
            _cache.clear()
        _cache[token] = (answer, time.time())


def _ask_chat_backend(token):
    """The user record Kevin's backend gives for this token, or None."""
    request = urllib.request.Request(
        CHAT_URL + "/api/user",
        headers={"Authorization": "Bearer " + token, "User-Agent": "secure-relay"},
    )
    try:
        # The URL is fixed config (env), not user input.
        # nosemgrep: python.lang.security.audit.dynamic-urllib-use-detected.dynamic-urllib-use-detected
        with urllib.request.urlopen(request, timeout=10) as response:
            user = json.load(response)
    except (OSError, ValueError):
        return None
    if not isinstance(user, dict):
        return None
    return user
