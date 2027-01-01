package io.github.kevin_the_llm.kevintexts

import android.content.Context

/** One star: the chat, the text's key ("s12" or "m12", as in lib/texts.dart) and its time. */
data class Star(val threadId: Long, val textKey: String, val date: Long)

/**
 * The texts the person gave a star. Only on this phone. The time is kept
 * too, because Android can give a deleted text's id to a new text.
 */
class Stars(context: Context) {
    private val prefs = context.getSharedPreferences("kevintexts-stars", Context.MODE_PRIVATE)

    fun all(): List<Star> {
        val stars = ArrayList<Star>()
        for ((name, date) in prefs.all) {
            val threadId = name.substringBefore('\n').toLongOrNull() ?: continue
            if (date is Long) stars.add(Star(threadId, name.substringAfter('\n'), date))
        }
        return stars
    }

    /** The stars of one chat: text key to time. */
    fun of(threadId: Long): Map<String, Long> =
        all().filter { it.threadId == threadId }.associate { it.textKey to it.date }

    /** [date] null: take the star away. */
    fun set(threadId: Long, textKey: String, date: Long?) {
        val name = "$threadId\n$textKey"
        val edit = prefs.edit()
        if (date == null) edit.remove(name) else edit.putLong(name, date)
        edit.apply()
    }

    /** The chat was deleted. */
    fun clear(threadId: Long) {
        for (textKey in of(threadId).keys) set(threadId, textKey, null)
    }
}
