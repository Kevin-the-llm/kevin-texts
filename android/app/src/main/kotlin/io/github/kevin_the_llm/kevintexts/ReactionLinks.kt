package io.github.kevin_the_llm.kevintexts

import android.content.Context

/**
 * Reactions this phone knows for sure, per chat: my own (by the words I
 * sent) and ones the person fixed by hand (by the text's key). Each points
 * to the text it is for and holds the emoji. Only on this phone.
 */
class ReactionLinks(context: Context) {
    private val prefs = context.getSharedPreferences("kevintexts-reactions", Context.MODE_PRIVATE)

    /** The links of one chat: link key ("b:words" or "k:text key") to "target|emoji". */
    fun of(threadId: Long): Map<String, String> {
        val head = "$threadId\n"
        return prefs.all.mapNotNull { (k, v) ->
            if (k.startsWith(head) && v is String) k.removePrefix(head) to v else null
        }.toMap()
    }

    /** Remove every link of a chat (the chat was deleted). Android may give
     *  its number to a new chat later. */
    fun clear(threadId: Long) {
        val head = "$threadId\n"
        val e = prefs.edit()
        for (k in prefs.all.keys) if (k.startsWith(head)) e.remove(k)
        e.apply()
    }

    /** Remove the links from and to deleted texts: Android may give their ids to new texts. */
    fun forgetTexts(threadId: Long, textKeys: Set<String>) {
        for ((link, value) in of(threadId)) {
            val isFromText = link.startsWith("k:") && link.removePrefix("k:") in textKeys
            val isToText = value.substringBefore('|') in textKeys
            if (isFromText || isToText) set(threadId, link, null)
        }
    }

    /** [value] null: remove the link. */
    fun set(threadId: Long, link: String, value: String?) {
        if (link.length !in 3..2000 || !(link.startsWith("b:") || link.startsWith("k:"))) return
        val key = "$threadId\n$link"
        val e = prefs.edit()
        if (value == null) e.remove(key) else e.putString(key, value.take(200))
        e.apply()
    }
}
