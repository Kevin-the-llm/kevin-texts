package io.github.kevin_the_llm.kevintexts

import android.content.Context

/**
 * A chat in the trash: the texts it had when the person deleted it. A text
 * that comes later is not in the trash. It starts the chat again, alone.
 */
data class TrashedChat(
    val threadId: Long,
    /** The highest row ids it had. 0: it had no text of that kind. */
    val lastSmsId: Long,
    val lastMmsId: Long,
    /** The time (in ms) of its newest text. */
    val lastDate: Long,
    val deletedAt: Long,
) {
    /**
     * The id alone is not enough: Android can give a deleted text's id to a
     * new text, which must never be hidden or deleted.
     */
    fun holds(id: Long, date: Long, isMms: Boolean): Boolean {
        val lastId = if (isMms) lastMmsId else lastSmsId
        return id <= lastId && date <= lastDate
    }

    /** [holds], for a question to the text store. */
    fun whereHeld(isMms: Boolean): String {
        if (!isMms) return "(_id <= $lastSmsId AND date <= $lastDate)"
        // The phone keeps a picture text's time in whole seconds.
        return "(_id <= $lastMmsId AND date <= ${lastDate / 1000})"
    }

    /** When it is deleted for good, in ms. */
    val goneAt: Long get() = deletedAt + KEPT_MS

    fun toSaved(): String = "$lastSmsId $lastMmsId $lastDate $deletedAt"

    companion object {
        /** 30 days, as the words in lib/trash.dart say. */
        private const val KEPT_MS = 30L * 24 * 60 * 60 * 1000

        /** Null if [saved] is damaged: its texts then show again. */
        fun fromSaved(threadId: Long, saved: String): TrashedChat? {
            val numbers = saved.split(' ').mapNotNull { it.toLongOrNull() }
            if (numbers.size != 4) return null
            return TrashedChat(threadId, numbers[0], numbers[1], numbers[2], numbers[3])
        }
    }
}

/**
 * Which chats are in the trash. Their texts stay in the phone's text store
 * until they are deleted for good, and TextStore leaves them out.
 */
class Trash(context: Context) {
    private val prefs = context.getSharedPreferences("kevintexts-trash", Context.MODE_PRIVATE)

    fun all(): Map<Long, TrashedChat> {
        val chats = HashMap<Long, TrashedChat>()
        for ((key, saved) in prefs.all) {
            val threadId = key.toLongOrNull() ?: continue
            if (saved !is String) continue
            chats[threadId] = TrashedChat.fromSaved(threadId, saved) ?: continue
        }
        return chats
    }

    fun of(threadId: Long): TrashedChat? = all()[threadId]

    fun put(chat: TrashedChat) {
        prefs.edit().putString(chat.threadId.toString(), chat.toSaved()).apply()
    }

    fun remove(threadId: Long) {
        prefs.edit().remove(threadId.toString()).apply()
    }
}
