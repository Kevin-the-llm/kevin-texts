package io.github.kevin_the_llm.kevintexts

import android.content.Context

/**
 * Archived chats. Each one is kept with its unread count at the moment it
 * was archived. A chat is archived only while it has no more unread
 * messages than that: a new message brings it back to the list by itself
 * (the Flutter side compares). An older version stored a time here; the
 * Flutter side reads a very big number as 0. Keys: "t:<thread id>" for a
 * text chat, "s:<room id>" for a secure chat.
 */
class Archive(context: Context) {
    private val app = context.applicationContext
    private val prefs = context.getSharedPreferences("kevintexts-archive", Context.MODE_PRIVATE)

    fun all(): Map<String, Long> =
        prefs.all.mapNotNull { (k, v) -> (v as? Long)?.let { k to it } }.toMap()

    /** True: a spam chat. It stays in the archive and makes no notification. */
    fun isSpam(threadId: Long): Boolean = prefs.getLong("t:$threadId", 0L) == SPAM

    /**
     * Archive a chat ([date] is its unread count, or [SPAM]), or bring it
     * back ([date] null). An archived chat is not offered on the app icon.
     */
    fun change(key: String, date: Long?) {
        set(key, date)
        if (Logic.archivedThread(key) == null) return
        Work.thread.execute { ChatShortcuts(app).showRecent() }
    }

    /** [date] null: not archived any more. */
    fun set(key: String, date: Long?) {
        if (!Regex("^[ts]:.{1,300}$").matches(key)) return
        val e = prefs.edit()
        if (date == null) e.remove(key) else e.putLong(key, date)
        e.apply()
        val thread = Logic.archivedThread(key) ?: return
        SpamLog(app).add(thread, if (date == null) "archive out" else "archive in $date")
    }

    companion object {
        /** The archive value of a spam chat (spamArchived in lib/spam.dart). */
        const val SPAM = -1L
    }
}
