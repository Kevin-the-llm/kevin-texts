"""mailbox.py -- what the secure chat relay keeps, in one SQLite file.

The relay only ever holds sealed MLS messages. It cannot read them: the keys
live on the phones. What it keeps:

  people        who has used secure chat, their email and the name Kevin's login gives
  devices       each person's phone: a relay token, kept only as its SHA-256
  key_packages  one-time MLS key packages, so others can add a person to a chat
  groups        each chat's current MLS epoch, so two changes cannot race
  chat_members  who may change each chat: its starter and everyone welcomed
  claims        who took whose key package in the last hour, to cap it
  inbox         sealed messages waiting for one person's phone
  files         sealed pictures, and who still has to fetch each (sealed_files.py)
"""
import contextlib
import hashlib
import os
import secrets
import sqlite3
import threading
import time

DB_PATH = os.environ.get("RELAY_DB", "/data/relay.db")

# A phone that was away for a month starts over; nothing waits forever.
KEEP_SECONDS = 30 * 24 * 3600
# "Someone is typing" is useless a minute later, so it is not delivered then.
EPHEMERAL_SECONDS = 60
MAX_KEY_PACKAGES = 100
# A relay token works for 30 days from sign-in, however often it is used. The
# phone renews it with a fresh Kevin login, so an account removed from Kevin
# loses secure chat within 30 days at most.
DEVICE_LIFETIME_SECONDS = 30 * 24 * 3600
DEVICE_TOKEN_PREFIX = "srd_"
# Starting a chat takes one key package per person, so 50 people is one big
# chat. Nobody needs the same person's key package more than a few times.
CLAIM_WINDOW_SECONDS = 3600
MAX_CLAIMS_IN_WINDOW = 120
MAX_CLAIMS_OF_ONE_PERSON_IN_WINDOW = 5
# One answer to a phone stays small enough to hold in memory: a phone that
# cannot read its inbox would ask for the same messages forever.
MAX_FETCH_BYTES = 2 * 1024 * 1024

_lock = threading.Lock()


class NotInChat(Exception):
    """The sender, or someone they send to, is not a member of the chat."""


class MembersLeftOut(Exception):
    """A chat change was not sent to every member of the chat."""


class TooManyClaims(Exception):
    """The caller took too many key packages in the last hour."""

SCHEMA = """
CREATE TABLE IF NOT EXISTS people (
    account TEXT PRIMARY KEY,
    name TEXT NOT NULL,
    seen_at REAL NOT NULL
);
CREATE TABLE IF NOT EXISTS devices (
    token_hash TEXT PRIMARY KEY,
    account TEXT NOT NULL,
    added_at REAL NOT NULL
);
CREATE TABLE IF NOT EXISTS key_packages (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    account TEXT NOT NULL,
    package BLOB NOT NULL,
    added_at REAL NOT NULL
);
CREATE TABLE IF NOT EXISTS groups (
    group_id TEXT PRIMARY KEY,
    epoch INTEGER NOT NULL
);
CREATE TABLE IF NOT EXISTS inbox (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    account TEXT NOT NULL,
    sender TEXT NOT NULL,
    group_id TEXT NOT NULL,
    kind TEXT NOT NULL,
    body BLOB NOT NULL,
    ephemeral INTEGER NOT NULL,
    added_at REAL NOT NULL
);
CREATE TABLE IF NOT EXISTS chat_members (
    group_id TEXT NOT NULL,
    account TEXT NOT NULL,
    PRIMARY KEY (group_id, account)
);
CREATE TABLE IF NOT EXISTS claims (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    claimer TEXT NOT NULL,
    account TEXT NOT NULL,
    claimed_at REAL NOT NULL
);
CREATE TABLE IF NOT EXISTS files (
    id TEXT PRIMARY KEY,
    sender TEXT NOT NULL,
    body BLOB NOT NULL,
    added_at REAL NOT NULL
);
CREATE TABLE IF NOT EXISTS file_recipients (
    file_id TEXT NOT NULL,
    account TEXT NOT NULL,
    PRIMARY KEY (file_id, account)
);
CREATE INDEX IF NOT EXISTS files_by_sender ON files (sender);
CREATE INDEX IF NOT EXISTS claims_by_claimer ON claims (claimer, claimed_at);
CREATE INDEX IF NOT EXISTS inbox_by_account ON inbox (account, id);
CREATE INDEX IF NOT EXISTS key_packages_by_account ON key_packages (account, id);
"""


@contextlib.contextmanager
def connect():
    """A fresh connection, committed and closed at the end. Threads never share one."""
    connection = sqlite3.connect(DB_PATH, timeout=10)
    connection.row_factory = sqlite3.Row
    try:
        with connection:
            yield connection
    finally:
        connection.close()


@contextlib.contextmanager
def locked_connection():
    """A connection for another module, with the same one-at-a-time lock."""
    with _lock, connect() as connection:
        yield connection


def init():
    """Make the tables if this is a new file, and add what older files lack."""
    with _lock, connect() as connection:
        connection.executescript(SCHEMA)
        _add_email_column(connection)


def _add_email_column(connection):
    """Relays from before 0.2.0 kept no email with a person."""
    columns = []
    for row in connection.execute("PRAGMA table_info(people)"):
        columns.append(row["name"])
    if "email" not in columns:
        connection.execute("ALTER TABLE people ADD COLUMN email TEXT")
    connection.execute("CREATE UNIQUE INDEX IF NOT EXISTS people_by_email ON people (email)")


def sign_in_person(email, name, old_account):
    """The account for this email, noting its current name.

    A new person's account is their whole email. Someone who joined before
    0.2.0 keeps their short account, because their chats are sealed to it;
    the first sign-in ties that account to their email for good."""
    with _lock, connect() as connection:
        account = _account_of(connection, email, old_account)
        connection.execute(
            "INSERT INTO people (account, name, seen_at, email) VALUES (?, ?, ?, ?) "
            "ON CONFLICT (account) DO UPDATE SET name = excluded.name, "
            "seen_at = excluded.seen_at, email = excluded.email",
            (account, name, time.time(), email),
        )
    return account


def _account_of(connection, email, old_account):
    """The account this email already has, an unclaimed old one, or the email itself."""
    row = connection.execute("SELECT account FROM people WHERE email = ?", (email,)).fetchone()
    if row is not None:
        return row["account"]
    row = connection.execute(
        "SELECT account FROM people WHERE account = ? AND email IS NULL", (old_account,)
    ).fetchone()
    if row is not None:
        return row["account"]
    return email


def is_person(account):
    """True when this account has used secure chat."""
    with _lock, connect() as connection:
        row = connection.execute("SELECT 1 FROM people WHERE account = ?", (account,)).fetchone()
    return row is not None


def email_of(account):
    """The email this account belongs to, or "" if it is not known."""
    with _lock, connect() as connection:
        row = connection.execute("SELECT email FROM people WHERE account = ?", (account,)).fetchone()
    if row is None or row["email"] is None:
        return ""
    return row["email"]


def has_device(account):
    """True when this account is signed in with a token that still works."""
    oldest_allowed = time.time() - DEVICE_LIFETIME_SECONDS
    with _lock, connect() as connection:
        row = connection.execute(
            "SELECT 1 FROM devices WHERE account = ? AND added_at >= ?", (account, oldest_allowed)
        ).fetchone()
    return row is not None


def _hash_token(token):
    """The token as stored: a leaked database gives no usable token."""
    return hashlib.sha256(token.encode()).hexdigest()


def add_device(account):
    """A new relay token for this person's phone. One phone per person, so
    their older phone's token and its unused key packages go."""
    token = DEVICE_TOKEN_PREFIX + secrets.token_urlsafe(32)
    with _lock, connect() as connection:
        connection.execute("DELETE FROM devices WHERE account = ?", (account,))
        connection.execute("DELETE FROM key_packages WHERE account = ?", (account,))
        connection.execute(
            "INSERT INTO devices (token_hash, account, added_at) VALUES (?, ?, ?)",
            (_hash_token(token), account, time.time()),
        )
    return token


def device_owner(token):
    """(account, name, added_at) behind a relay token, or None if it is unknown or too old."""
    oldest_allowed = time.time() - DEVICE_LIFETIME_SECONDS
    with _lock, connect() as connection:
        row = connection.execute(
            "SELECT devices.account, people.name, devices.added_at FROM devices "
            "JOIN people ON people.account = devices.account "
            "WHERE devices.token_hash = ? AND devices.added_at >= ?",
            (_hash_token(token), oldest_allowed),
        ).fetchone()
    if row is None:
        return None
    return row["account"], row["name"], row["added_at"]


def drop_device(token):
    """The phone signed out: its token stops working."""
    with _lock, connect() as connection:
        connection.execute("DELETE FROM devices WHERE token_hash = ?", (_hash_token(token),))


def drop_account_devices(account):
    """Cut a person off now, for a parent at the server. Returns how many tokens went."""
    with _lock, connect() as connection:
        cursor = connection.execute("DELETE FROM devices WHERE account = ?", (account,))
        connection.execute("DELETE FROM key_packages WHERE account = ?", (account,))
    return cursor.rowcount


def escape_like(term):
    """`term` with the LIKE wildcards made plain, so "%" finds only a percent sign."""
    escaped = term.replace("\\", "\\\\")
    escaped = escaped.replace("%", "\\%")
    return escaped.replace("_", "\\_")


def find_people(term, asking_account):
    """People whose account or name holds `term`, leaving out the one asking."""
    pattern = "%" + escape_like(term.strip().lower()) + "%"
    with _lock, connect() as connection:
        rows = connection.execute(
            "SELECT account, name FROM people "
            "WHERE account != ? AND (lower(account) LIKE ? ESCAPE '\\' "
            "OR lower(name) LIKE ? ESCAPE '\\') "
            "ORDER BY name LIMIT 20",
            (asking_account, pattern, pattern),
        ).fetchall()
    people = []
    for row in rows:
        people.append({"account": row["account"], "name": row["name"]})
    return people


def add_key_packages(account, packages):
    """Store new key packages for this account. Gives how many it has now."""
    with _lock, connect() as connection:
        now = time.time()
        for package in packages:
            connection.execute(
                "INSERT INTO key_packages (account, package, added_at) VALUES (?, ?, ?)",
                (account, package, now),
            )
        _drop_extra_key_packages(connection, account)
        return _count_key_packages(connection, account)


def _drop_extra_key_packages(connection, account):
    """Keep only the newest MAX_KEY_PACKAGES, so one phone cannot fill the disk."""
    connection.execute(
        "DELETE FROM key_packages WHERE account = ? AND id NOT IN "
        "(SELECT id FROM key_packages WHERE account = ? ORDER BY id DESC LIMIT ?)",
        (account, account, MAX_KEY_PACKAGES),
    )


def _count_key_packages(connection, account):
    """How many unused key packages this account has."""
    row = connection.execute(
        "SELECT count(*) AS waiting FROM key_packages WHERE account = ?", (account,)
    ).fetchone()
    return row["waiting"]


def count_key_packages(account):
    """How many unused key packages this account has."""
    with _lock, connect() as connection:
        return _count_key_packages(connection, account)


def take_key_package(claimer, account):
    """Hand `claimer` the oldest key package of this account, once.

    None if the account has none. Raises TooManyClaims when the claimer has
    taken too many lately, so one account cannot use up everyone's."""
    with _lock, connect() as connection:
        if not _may_claim(connection, claimer, account):
            raise TooManyClaims()
        row = connection.execute(
            "SELECT id, package FROM key_packages WHERE account = ? ORDER BY id LIMIT 1",
            (account,),
        ).fetchone()
        if row is None:
            return None
        connection.execute("DELETE FROM key_packages WHERE id = ?", (row["id"],))
        connection.execute(
            "INSERT INTO claims (claimer, account, claimed_at) VALUES (?, ?, ?)",
            (claimer, account, time.time()),
        )
        return bytes(row["package"])


def _may_claim(connection, claimer, account):
    """True while the claimer is under both hourly limits."""
    window_start = time.time() - CLAIM_WINDOW_SECONDS
    claims_of_anyone = connection.execute(
        "SELECT count(*) AS claims FROM claims WHERE claimer = ? AND claimed_at >= ?",
        (claimer, window_start),
    ).fetchone()["claims"]
    if claims_of_anyone >= MAX_CLAIMS_IN_WINDOW:
        return False
    claims_of_this_person = connection.execute(
        "SELECT count(*) AS claims FROM claims "
        "WHERE claimer = ? AND account = ? AND claimed_at >= ?",
        (claimer, account, window_start),
    ).fetchone()["claims"]
    return claims_of_this_person < MAX_CLAIMS_OF_ONE_PERSON_IN_WINDOW


def waiting_bytes_from(sender):
    """How many bytes this account has waiting in other people's inboxes."""
    with _lock, connect() as connection:
        row = connection.execute(
            "SELECT COALESCE(SUM(LENGTH(body)), 0) AS waiting FROM inbox WHERE sender = ?",
            (sender,),
        ).fetchone()
        return row["waiting"]


def post_message(sender, group_id, body, recipients, ephemeral):
    """Queue one sealed chat message for each recipient. Gives the newest inbox id."""
    with _lock, connect() as connection:
        check_members(connection, group_id, [sender] + recipients)
        return _queue(connection, sender, group_id, "message", body, recipients, ephemeral)


def check_members(connection, group_id, accounts):
    """Raise NotInChat unless every one of `accounts` is in the chat."""
    known_members = _members_of(connection, group_id)
    # A chat from before 0.2.1 has no member list until its next change.
    if known_members and not _all_in(known_members, accounts):
        raise NotInChat()


def post_commit(sender, group_id, epoch, commit, recipients, welcome, welcome_recipients,
                removed=()):
    """Queue a change to a chat (people added or removed), if it is not stale.

    Gives the newest inbox id, or None when someone else changed the chat
    first: the sender must read its inbox and try again. Raises NotInChat
    when the sender is not one of the chat's members, and MembersLeftOut
    when the change does not go to every other member."""
    with _lock, connect() as connection:
        known_members = _members_of(connection, group_id)
        if known_members:
            if not _all_in(known_members, [sender] + recipients + list(removed)):
                raise NotInChat()
            if not _all_in([sender] + recipients, known_members):
                raise MembersLeftOut()
        if not _move_epoch(connection, group_id, epoch):
            return None
        if not known_members:
            # A new chat, or one from before 0.2.1: its first change names its members.
            _add_members(connection, group_id, [sender] + recipients)
        _drop_members(connection, group_id, removed)
        _add_members(connection, group_id, welcome_recipients)
        newest = _queue(connection, sender, group_id, "commit", commit, recipients, False)
        if welcome is not None:
            newest = _queue(connection, sender, group_id, "welcome", welcome, welcome_recipients, False)
        return newest


def _members_of(connection, group_id):
    """The accounts that may change this chat. Empty if the relay knows none."""
    rows = connection.execute(
        "SELECT account FROM chat_members WHERE group_id = ?", (group_id,)
    ).fetchall()
    members = []
    for row in rows:
        members.append(row["account"])
    return members


def _all_in(allowed_accounts, accounts):
    """True when every one of `accounts` is among `allowed_accounts`."""
    for account in accounts:
        if account not in allowed_accounts:
            return False
    return True


def _drop_members(connection, group_id, accounts):
    """These accounts left the chat: they may no longer send to it or change it."""
    for account in accounts:
        connection.execute(
            "DELETE FROM chat_members WHERE group_id = ? AND account = ?",
            (group_id, account),
        )


def current_epoch(group_id):
    """The epoch the relay has this chat at, or None for a chat it does not know."""
    with _lock, connect() as connection:
        row = connection.execute(
            "SELECT epoch FROM groups WHERE group_id = ?", (group_id,)
        ).fetchone()
    if row is None:
        return None
    return row["epoch"]


def _add_members(connection, group_id, accounts):
    """Note these accounts as members of the chat."""
    for account in accounts:
        connection.execute(
            "INSERT OR IGNORE INTO chat_members (group_id, account) VALUES (?, ?)",
            (group_id, account),
        )


def _move_epoch(connection, group_id, epoch):
    """Accept a commit made at `epoch` only if the chat is at that epoch now."""
    row = connection.execute("SELECT epoch FROM groups WHERE group_id = ?", (group_id,)).fetchone()
    if row is None:
        connection.execute("INSERT INTO groups (group_id, epoch) VALUES (?, ?)", (group_id, epoch + 1))
        return True
    if row["epoch"] != epoch:
        return False
    connection.execute("UPDATE groups SET epoch = ? WHERE group_id = ?", (epoch + 1, group_id))
    return True


def _queue(connection, sender, group_id, kind, body, recipients, ephemeral):
    """Put one copy of `body` in each recipient's inbox. Gives the last id."""
    now = time.time()
    newest = 0
    for account in recipients:
        cursor = connection.execute(
            "INSERT INTO inbox (account, sender, group_id, kind, body, ephemeral, added_at) "
            "VALUES (?, ?, ?, ?, ?, ?, ?)",
            (account, sender, group_id, kind, body, int(ephemeral), now),
        )
        newest = cursor.lastrowid
    return newest


def last_id_that_fits(sizes):
    """The id of the last message of `sizes` that one answer may hold."""
    last_id = 0
    total_bytes = 0
    for row in sizes:
        total_bytes += row["size"]
        if last_id and total_bytes > MAX_FETCH_BYTES:
            break
        last_id = row["id"]
    return last_id


def waiting_for(account, after_id):
    """Messages for this account newer than `after_id`, oldest first.

    At most 200, and at most MAX_FETCH_BYTES of them (but always one): the
    phone asks again for the rest.
    """
    too_old_to_show = time.time() - EPHEMERAL_SECONDS
    # Stale typing notes are left out in SQL, so they never use up the LIMIT.
    with _lock, connect() as connection:
        sizes = connection.execute(
            "SELECT id, length(body) AS size FROM inbox "
            "WHERE account = ? AND id > ? AND (ephemeral = 0 OR added_at >= ?) "
            "ORDER BY id LIMIT 200",
            (account, after_id, too_old_to_show),
        ).fetchall()
        last_id = last_id_that_fits(sizes)
        rows = connection.execute(
            "SELECT id, sender, group_id, kind, body FROM inbox "
            "WHERE account = ? AND id > ? AND id <= ? "
            "AND (ephemeral = 0 OR added_at >= ?) ORDER BY id",
            (account, after_id, last_id, too_old_to_show),
        ).fetchall()
    messages = []
    for row in rows:
        messages.append({
            "id": row["id"],
            "sender": row["sender"],
            "group": row["group_id"],
            "kind": row["kind"],
            "body": bytes(row["body"]),
        })
    return messages


def drop_delivered(account, up_to_id):
    """The phone has these: forget them."""
    with _lock, connect() as connection:
        connection.execute("DELETE FROM inbox WHERE account = ? AND id <= ?", (account, up_to_id))


def drop_old():
    """Forget messages no phone came for, stale typing notes, and unused key packages."""
    cutoff = time.time() - KEEP_SECONDS
    typing_cutoff = time.time() - EPHEMERAL_SECONDS
    with _lock, connect() as connection:
        connection.execute("DELETE FROM inbox WHERE added_at < ?", (cutoff,))
        connection.execute("DELETE FROM inbox WHERE ephemeral = 1 AND added_at < ?", (typing_cutoff,))
        connection.execute("DELETE FROM key_packages WHERE added_at < ?", (cutoff,))
        connection.execute("DELETE FROM claims WHERE claimed_at < ?", (time.time() - CLAIM_WINDOW_SECONDS,))
        connection.execute("DELETE FROM devices WHERE added_at < ?", (time.time() - DEVICE_LIFETIME_SECONDS,))
