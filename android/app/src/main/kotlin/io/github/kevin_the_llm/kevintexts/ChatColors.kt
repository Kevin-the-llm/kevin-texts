package io.github.kevin_the_llm.kevintexts

import android.content.Context

/**
 * The color the person picked for a chat. Only on this phone. Kept by the
 * archive's keys: "t:<thread id>" for a text chat, "s:<room id>" for a
 * secure chat.
 */
class ChatColors(context: Context) {
    private val prefs = context.getSharedPreferences("kevintexts-colors", Context.MODE_PRIVATE)

    /** Every picked color's name, by chat key. */
    fun all(): Map<String, String> {
        val names = HashMap<String, String>()
        for ((key, name) in prefs.all) {
            if (name is String) names[key] = name
        }
        return names
    }

    /** The fill of a text chat's round face, or null: the app's own colors. */
    fun fillOf(threadId: Long): Int? =
        FILLS[prefs.getString(Logic.textKey(threadId), null)]?.toInt()

    /** [name] null: the app's own color again. */
    fun set(key: String, name: String?) {
        if (Logic.pinKey(key) != key) return
        val edit = prefs.edit()
        if (name in FILLS) edit.putString(key, name) else edit.remove(key)
        edit.apply()
    }

    /** Forget every secure chat's color: they are gone from this phone. */
    fun dropSecure() {
        for (key in all().keys) {
            if (Logic.archivedThread(key) == null) set(key, null)
        }
    }

    private companion object {
        /** The names and deep colors of ChatColor in lib/chat_colors.dart. */
        val FILLS = mapOf(
            "blue" to 0xFF1F5FA8,
            "teal" to 0xFF0B6B69,
            "green" to 0xFF2F6B28,
            "gold" to 0xFF7A5600,
            "pink" to 0xFFA32B62,
            "purple" to 0xFF6241A5,
            "gray" to 0xFF56514E,
        )
    }
}
