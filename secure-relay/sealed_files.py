"""sealed_files.py -- pictures on their way from one phone to the others in a chat.

A picture is too big for an MLS message. The phone seals it with a key of its
own and leaves it here; the key goes to the others inside an MLS message, so
the relay can't open the picture. Each recipient says when it has the file.
After the last one, or after KEEP_SECONDS, the file is gone.
"""
import secrets
import time

import mailbox

# About 700 KB of picture. As base64 in JSON it stays under 1 MB, which is as
# much as an nginx ingress lets through unless someone raises it.
MAX_FILE_BYTES = 720 * 1024
# One account's files that somebody still has to fetch.
MAX_WAITING_BYTES = 256 * 1024 * 1024


class NoRoom(Exception):
    """The sender has too much waiting for others to fetch."""


def add(sender, group_id, body, recipients):
    """Keep one sealed file for these members of the chat. Gives its id.

    Raises mailbox.NotInChat as for a message, and NoRoom when the sender's
    files would take up too much."""
    with mailbox.locked_connection() as connection:
        mailbox.check_members(connection, group_id, [sender] + recipients)
        if _waiting_bytes_from(connection, sender) + len(body) > MAX_WAITING_BYTES:
            raise NoRoom()
        file_id = secrets.token_urlsafe(24)
        connection.execute(
            "INSERT INTO files (id, sender, body, added_at) VALUES (?, ?, ?, ?)",
            (file_id, sender, body, time.time()),
        )
        for account in recipients:
            connection.execute(
                "INSERT INTO file_recipients (file_id, account) VALUES (?, ?)", (file_id, account)
            )
    return file_id


def _waiting_bytes_from(connection, sender):
    """How many bytes of this account's files are still here."""
    row = connection.execute(
        "SELECT COALESCE(SUM(LENGTH(body)), 0) AS waiting FROM files WHERE sender = ?", (sender,)
    ).fetchone()
    return row["waiting"]


def read(account, file_id):
    """The sealed file, or None when it is gone or not for this account."""
    with mailbox.locked_connection() as connection:
        row = connection.execute(
            "SELECT files.body FROM files "
            "JOIN file_recipients ON file_recipients.file_id = files.id "
            "WHERE files.id = ? AND file_recipients.account = ?",
            (file_id, account),
        ).fetchone()
    if row is None:
        return None
    return bytes(row["body"])


def mark_fetched(account, file_id):
    """This account's phone has the file. After the last recipient, forget it."""
    with mailbox.locked_connection() as connection:
        connection.execute(
            "DELETE FROM file_recipients WHERE file_id = ? AND account = ?", (file_id, account)
        )
        connection.execute(
            "DELETE FROM files WHERE id = ? "
            "AND NOT EXISTS (SELECT 1 FROM file_recipients WHERE file_id = files.id)",
            (file_id,),
        )


def drop_old():
    """Forget the files nobody came for."""
    cutoff = time.time() - mailbox.KEEP_SECONDS
    with mailbox.locked_connection() as connection:
        connection.execute("DELETE FROM files WHERE added_at < ?", (cutoff,))
        connection.execute("DELETE FROM file_recipients WHERE file_id NOT IN (SELECT id FROM files)")
