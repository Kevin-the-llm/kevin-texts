package io.github.kevin_the_llm.kevintexts

import android.content.Context

/**
 * The names the person gave to text chats, groups and chats with one person
 * alike. A plain text has no name of its own that everyone sees, so a name
 * stays on this phone and only this person sees it. Kept by chat id, the
 * same as the pins. (Named for groups, which had names first.)
 */
class GroupNames(context: Context) {
    private val app = context.applicationContext
    private val prefs = context.getSharedPreferences("kevintexts", Context.MODE_PRIVATE)

    fun of(threadId: Long): String? =
        prefs.getString(key(threadId), null)?.takeIf { it.isNotBlank() }

    /** Every name, by chat id. For the chat list: one read, not one for each chat. */
    fun all(): Map<Long, String> {
        val out = HashMap<Long, String>()
        for ((k, v) in prefs.all) {
            if (!k.startsWith(PREFIX) || v !is String || v.isBlank()) continue
            out[k.removePrefix(PREFIX).toLongOrNull() ?: continue] = v
        }
        return out
    }

    /** Save a name, tidied up. Null or blank takes the name away. */
    fun set(threadId: Long, name: String?) {
        val clean = Logic.cleanGroupName(name ?: "")
        prefs.edit().apply {
            if (clean.isEmpty()) remove(key(threadId)) else putString(key(threadId), clean)
        }.apply()
    }

    /** Name a chat (null: no name), everywhere its title shows. */
    fun rename(threadId: Long, name: String?) {
        val before = of(threadId)
        set(threadId, name)
        if (of(threadId) != before) showNewLook(threadId)
    }

    /** A chat's name or color changed: show it on its widgets and shortcut. */
    fun showNewLook(threadId: Long) {
        val who = TextStore(app).who(threadId)
        ChatWidget.rename(app, threadId, who.title.ifBlank { "No number" })
        ChatShortcuts(app).rename(who)
    }

    companion object {
        private const val PREFIX = "group_name_"
        private fun key(threadId: Long) = PREFIX + threadId
    }
}
