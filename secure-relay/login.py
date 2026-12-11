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


def domains_from(text):
    """The mail domains in a comma-separated list, lowercased."""
    domains = set()
    for domain in (text or "").split(","):
        domain = domain.strip().lower()
        if domain:
            domains.add(domain)
    return frozenset(domains)


# The mail domains whose people had short accounts before 0.2.0. Empty: no
# old account is handed to anyone.
OLD_ACCOUNT_DOMAINS = domains_from(os.environ.get("RELAY_OLD_ACCOUNT_DOMAINS", ""))
CACHE_SECONDS = 60
MAX_CACHED = 200

_cache = {}
_cache_lock = threading.Lock()


def email_key(email):
    """The whole address, lowercased, or "" if it is not one. The whole
    address is the key, so alex@one.example and alex@two.example stay apart."""
    address = (email or "").strip().lower()
    if len(address) > 254 or not re.fullmatch(r"[^@\s]+@[^@\s]+", address):
        return ""
    return address


def old_account_key(email):
    """The account name before 0.2.0: the email's local part as a slug.

    Empty unless the address is at one of OLD_ACCOUNT_DOMAINS, so pat@other
    cannot take the old account "pat" before pat@home signs in."""
    local_part, _, domain = (email or "").strip().lower().partition("@")
    if domain not in OLD_ACCOUNT_DOMAINS:
        return ""
    slug = re.sub(r"[^a-z0-9]+", "-", local_part.strip().lower())
    return slug.strip("-")[:64]


def who_is(token):
    """(email, name) behind a Kevin login, or None if it is not a valid login."""
    if not token or not CHAT_URL:
        return None
    cached = _cached(token)
    if cached is not None:
        return cached
    user = _ask_chat_backend(token)
    if user is None:
        return None
    email = email_key(user.get("email", ""))
    if not email:
        return None
    name = user.get("name") or email
    _remember(token, (email, name))
    return email, name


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
