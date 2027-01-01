package io.github.kevin_the_llm.kevintexts

import android.content.Context

/**
 * Snoozed chats: they make no notification for new messages until their
 * snooze ends. Each one is kept with the time it ends, in milliseconds, or
 * [ALWAYS]. The keys are the archive's: "t:<thread id>" for a text chat,
 * "s:<room id>" for a secure chat.
 */
class Snoozes(context: Context) {
    private val prefs = context.getSharedPreferences("kevintexts-snoozes", Context.MODE_PRIVATE)

    fun isSnoozed(key: String): Boolean =
        Logic.isSnoozed(prefs.all[key] as? Long, System.currentTimeMillis())

    /** The chats that are snoozed now. Forgets the ones that ended. */
    fun all(): Map<String, Long> {
        val snoozes = HashMap<String, Long>()
        val edit = prefs.edit()
        for ((key, value) in prefs.all) {
            val until = value as? Long
            if (until != null && Logic.isSnoozed(until, System.currentTimeMillis())) {
                snoozes[key] = until
            } else {
                edit.remove(key)
            }
        }
        edit.apply()
        return snoozes
    }

    /** Snooze a chat until [until], or end its snooze (null). */
    fun set(key: String, until: Long?) {
        if (Logic.pinKey(key) != key) return
        val edit = prefs.edit()
        if (until == null) edit.remove(key) else edit.putLong(key, until)
        edit.apply()
    }

    /** The person signed out of secure chat: nothing of it stays here. */
    fun dropSecure() {
        val edit = prefs.edit()
        for (key in prefs.all.keys) {
            if (Logic.archivedThread(key) == null) edit.remove(key)
        }
        edit.apply()
    }

    companion object {
        /** Snoozed until the person turns it off (snoozedAlways in lib/snooze.dart). */
        const val ALWAYS = -1L
    }
}
