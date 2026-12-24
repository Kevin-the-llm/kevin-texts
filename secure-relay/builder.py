"""builder.py -- the server's repair agent, as a member of secure chat.

A server can run an agent that looks after it: the builder. The builder has
no Kevin login, so it signs in with a secret of its own. Only the people
listed in RELAY_BUILDER_PEOPLE can see it or start a chat with it.
"""
import hmac
import os
import re
import time

# No Kevin login can give this account: it is not an email address, and the
# short accounts from before 0.2.0 have no colon.
ACCOUNT = "builder:agent"
MIN_SECRET_LENGTH = 32

# How the builder is doing: answering on the graphics card, answering more
# slowly on the processor, or not running.
STATUSES = ("gpu", "cpu", "off")
# The builder says it again every few seconds. Silence means it stopped.
STATUS_SECONDS = 45

SECRET = os.environ.get("RELAY_BUILDER_SECRET", "").strip()
NAME = os.environ.get("RELAY_BUILDER_NAME", "").strip() or "Builder"


def emails_from(text):
    """The emails in a list split by commas or spaces, lowercased."""
    return frozenset(re.split(r"[,\s]+", (text or "").lower())) - {""}


PEOPLE = emails_from(os.environ.get("RELAY_BUILDER_PEOPLE", ""))


# The last status and when it came, replaced as one value so readers never see a mix.
_last_status = ("off", 0.0)


def set_status(status):
    """Note what the builder says about itself."""
    global _last_status
    _last_status = (status, time.monotonic())


def status_now():
    """One of STATUSES. "off" when the builder has been silent too long."""
    status, said_at = _last_status
    if time.monotonic() - said_at > STATUS_SECONDS:
        return "off"
    return status


def is_on():
    """True when this server has a builder."""
    return bool(SECRET)


def check_settings():
    """Stop the relay when the secret is short enough to guess."""
    if SECRET and len(SECRET) < MIN_SECRET_LENGTH:
        raise SystemExit("RELAY_BUILDER_SECRET must have at least %d characters" % MIN_SECRET_LENGTH)


def is_secret(token):
    """True when `token` is the builder's own secret."""
    if not is_on():
        return False
    return hmac.compare_digest(token.encode(), SECRET.encode())


def may_chat(email):
    """True when the person with this email may chat with the builder."""
    return is_on() and email in PEOPLE
