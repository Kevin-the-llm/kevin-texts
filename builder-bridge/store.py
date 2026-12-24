"""store.py -- what the builder bridge keeps, in one SQLite file.

  state      the encryption engine's keys and chats, the relay token, and the
             last relay message that was read
  chats      which person each chat is with, newest last
  confirmed  the safety number the owner confirmed for each person
  questions  what the agent asked, and the answer
  events     what people wrote or answered, until the agent has read it

The engine's keys are in this file, so whoever can read it can read the
builder's chats. The bridge makes it readable for its own user only.
"""
import os
import sqlite3
import time

SCHEMA = """
CREATE TABLE IF NOT EXISTS state (
    name TEXT PRIMARY KEY,
    value BLOB NOT NULL
);
CREATE TABLE IF NOT EXISTS chats (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    chat_id TEXT NOT NULL UNIQUE,
    account TEXT NOT NULL
);
CREATE TABLE IF NOT EXISTS confirmed (
    account TEXT PRIMARY KEY,
    safety_number TEXT NOT NULL
);
CREATE TABLE IF NOT EXISTS questions (
    id TEXT PRIMARY KEY,
    text TEXT NOT NULL,
    expires_at REAL NOT NULL,
    answered_by TEXT,
    said_yes INTEGER
);
CREATE TABLE IF NOT EXISTS events (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    kind TEXT NOT NULL,
    account TEXT NOT NULL,
    text TEXT,
    question_id TEXT,
    said_yes INTEGER,
    added_at REAL NOT NULL
);
"""


class Store:
    """The bridge's file. Nothing is kept until save(), so the engine and what
    it read are always written together. One caller at a time."""

    def __init__(self, path):
        # Made first with tight permissions: SQLite would leave it world-readable.
        os.close(os.open(path, os.O_CREAT | os.O_RDWR, 0o600))
        self.connection = sqlite3.connect(path, timeout=10, check_same_thread=False)
        self.connection.row_factory = sqlite3.Row
        self.connection.executescript(SCHEMA)

    def save(self):
        """Keep every change since the last save."""
        self.connection.commit()

    def get(self, name):
        """One value from `state`, or None."""
        row = self.connection.execute("SELECT value FROM state WHERE name = ?", (name,)).fetchone()
        if row is None:
            return None
        return row["value"]

    def set(self, name, value):
        """Change one value in `state`."""
        self.connection.execute(
            "INSERT INTO state (name, value) VALUES (?, ?) "
            "ON CONFLICT (name) DO UPDATE SET value = excluded.value",
            (name, value),
        )

    def add_chat(self, chat_id, account):
        """Note a chat with this person."""
        self.connection.execute(
            "INSERT OR IGNORE INTO chats (chat_id, account) VALUES (?, ?)", (chat_id, account)
        )

    def drop_chat(self, chat_id):
        """Forget a chat."""
        self.connection.execute("DELETE FROM chats WHERE chat_id = ?", (chat_id,))

    def chats_with(self, account):
        """This person's chat ids, newest first."""
        rows = self.connection.execute(
            "SELECT chat_id FROM chats WHERE account = ? ORDER BY id DESC", (account,)
        ).fetchall()
        return [row["chat_id"] for row in rows]

    def confirm(self, account, safety_number):
        """Note the safety number that the owner compared with this person's phone."""
        self.connection.execute(
            "INSERT INTO confirmed (account, safety_number) VALUES (?, ?) "
            "ON CONFLICT (account) DO UPDATE SET safety_number = excluded.safety_number",
            (account, safety_number),
        )

    def confirmed_number(self, account):
        """The confirmed safety number for this person, or None."""
        row = self.connection.execute(
            "SELECT safety_number FROM confirmed WHERE account = ?", (account,)
        ).fetchone()
        if row is None:
            return None
        return row["safety_number"]

    def add_question(self, question_id, text, expires_at):
        """Note a question that is about to be asked."""
        self.connection.execute(
            "INSERT INTO questions (id, text, expires_at) VALUES (?, ?, ?)",
            (question_id, text, expires_at),
        )

    def drop_question(self, question_id):
        """Forget a question that reached nobody."""
        self.connection.execute("DELETE FROM questions WHERE id = ?", (question_id,))

    def answer_question(self, question_id, account, said_yes):
        """Take the answer to an open question. False if it is unknown, expired
        or answered already, so one tap can never count twice."""
        cursor = self.connection.execute(
            "UPDATE questions SET answered_by = ?, said_yes = ? "
            "WHERE id = ? AND answered_by IS NULL AND expires_at > ?",
            (account, int(said_yes), question_id, time.time()),
        )
        return cursor.rowcount == 1

    def add_text_event(self, account, text):
        """Queue something a person wrote."""
        self.connection.execute(
            "INSERT INTO events (kind, account, text, added_at) VALUES ('text', ?, ?, ?)",
            (account, text, time.time()),
        )

    def add_answer_event(self, account, question_id, said_yes):
        """Queue a person's answer to a question."""
        self.connection.execute(
            "INSERT INTO events (kind, account, question_id, said_yes, added_at) "
            "VALUES ('answer', ?, ?, ?, ?)",
            (account, question_id, int(said_yes), time.time()),
        )

    def events_after(self, after_id):
        """Up to 100 events newer than `after_id`, oldest first, as the agent reads them."""
        rows = self.connection.execute(
            "SELECT * FROM events WHERE id > ? ORDER BY id LIMIT 100", (after_id,)
        ).fetchall()
        events = []
        for row in rows:
            event = {"id": row["id"], "kind": row["kind"], "account": row["account"],
                     "at": row["added_at"]}
            if row["kind"] == "text":
                event["text"] = row["text"]
            else:
                event["question"] = row["question_id"]
                event["yes"] = bool(row["said_yes"])
            events.append(event)
        return events

    def drop_events(self, up_to_id):
        """The agent has read these."""
        self.connection.execute("DELETE FROM events WHERE id <= ?", (up_to_id,))
