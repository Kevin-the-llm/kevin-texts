// One "conversation" for each chat that has a notification. Android 11 and
// newer put a chat's notification in the Conversations part of the shade,
// with the chat's round face, only if the chat has a long-lived shortcut.
// The same shortcut is the chat's face in the phone's share menu, once the
// person has texted that chat.
// The newest chats are also offered when the person presses and holds the
// app icon, under "New conversation" (res/xml/shortcuts.xml).
package io.github.kevin_the_llm.kevintexts

import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.util.Log
import androidx.core.app.Person
import androidx.core.content.pm.ShortcutInfoCompat
import androidx.core.content.pm.ShortcutManagerCompat
import androidx.core.graphics.drawable.IconCompat
import java.util.concurrent.atomic.AtomicBoolean

class ChatShortcuts(private val context: Context) {
    /** The chats the person sent a text to. Only those are faces in the share menu. */
    private val texted = context.getSharedPreferences("kevintexts-share-faces", Context.MODE_PRIVATE)

    /**
     * The person texted this chat: from now on it is a face in the share
     * menu too. The same rules as the app icon decide (see [showRecent]).
     */
    fun offerToShare(chat: ChatWho) {
        val first = !texted.contains(id(chat.threadId))
        texted.edit().putBoolean(id(chat.threadId), true).apply()
        showRecent()
        if (first) addShareCategory(chat)
    }

    /**
     * The chat may be on the list already, made before it was texted:
     * freshen only its own shortcut, so the send does not wait for all.
     */
    private fun addShareCategory(chat: ChatWho) = synchronized(LOCK) {
        try {
            if (id(chat.threadId) !in offered()) return@synchronized
            ShortcutManagerCompat.updateShortcuts(context, listOf(build(chat)))
        } catch (e: RuntimeException) {
            Log.w(Sender.TAG, "no share face for a chat: " + e.javaClass.simpleName)
        }
    }

    /** Make, or freshen, the shortcut of one chat. Null: the phone said no. */
    fun push(chat: ChatWho): String? = try {
        ShortcutManagerCompat.pushDynamicShortcut(context, build(chat))
        id(chat.threadId)
    } catch (e: RuntimeException) {
        // The notification still shows, as an ordinary one.
        Log.w(Sender.TAG, "no shortcut for a chat: " + e.javaClass.simpleName)
        null
    }

    /** The chat has a new name or color. A chat with no shortcut gets none here. */
    fun rename(chat: ChatWho) {
        try {
            ShortcutManagerCompat.updateShortcuts(context, listOf(build(chat)))
        } catch (e: RuntimeException) {
            Log.w(Sender.TAG, "a shortcut kept its old look: " + e.javaClass.simpleName)
        }
    }

    /**
     * Offer the [RECENT] newest chats on the app icon, newest on top, as
     * Google Messages does. After them come up to [SHARE_FACES] more chats
     * the person texted: the launcher shows only 4 items ("New conversation"
     * and 3 chats), the share menu shows them all. Archived and spam chats
     * are left out. [always]: make them again even if the list did not
     * change (a contact may have a new name).
     */
    fun showRecent(always: Boolean = false) = synchronized(LOCK) {
        try {
            // An older version kept the archived chats' shortcuts here.
            if (always) context.deleteSharedPreferences("kevintexts-shortcuts")
            val store = TextStore(context)
            val chats = Logic.shortcutChats(store.newestThreads(), Archive(context).all(),
                AppSettings(context).spamMarks(), textedThreads(), RECENT, SHARE_FACES)
            val wanted = chats.map { id(it) }
            if (!always && offered() == wanted) return@synchronized
            if (Build.VERSION.SDK_INT >= 30) pushAll(store, chats, wanted)
            else setAll(store, chats)
        } catch (e: RuntimeException) {
            Log.w(Sender.TAG, "the app icon kept its old chats: " + e.javaClass.simpleName)
        }
    }

    /**
     * Android 11 and newer: oldest first, each push goes on top. A push has
     * no limit there for an app in the background.
     */
    private fun pushAll(store: TextStore, chats: List<Long>, wanted: List<String>) {
        for (thread in chats.reversed()) push(store.who(thread))
        // Not removeLongLived: a chat's notification and its settings
        // (Priority, Silent) keep the shortcut.
        val extra = offered().filter { it !in wanted }
        if (extra.isNotEmpty()) ShortcutManagerCompat.removeDynamicShortcuts(context, extra)
    }

    /** Older phones limit each change in the background: one call for all. */
    private fun setAll(store: TextStore, chats: List<Long>) {
        val list = chats.mapIndexed { rank, thread -> build(store.who(thread), rank) }
        ShortcutManagerCompat.setDynamicShortcuts(context, list)
    }

    /** The chats the person texted, by id. */
    private fun textedThreads(): Set<Long> {
        val threads = HashSet<Long>()
        for (key in texted.all.keys) {
            val thread = key.removePrefix("thread_").toLongOrNull()
            if (thread != null) threads.add(thread)
        }
        return threads
    }

    /** The chat shortcuts now, top first. */
    private fun offered(): List<String> =
        ShortcutManagerCompat.getDynamicShortcuts(context).sortedBy { it.rank }.map { it.id }

    /** The chat was deleted. Its notification settings go too. */
    fun remove(threadId: Long) {
        texted.edit().remove(id(threadId)).apply()
        try {
            ShortcutManagerCompat.removeLongLivedShortcuts(context, listOf(id(threadId)))
        } catch (e: RuntimeException) {
            Log.w(Sender.TAG, "a shortcut stayed: " + e.javaClass.simpleName)
        }
    }

    private fun build(chat: ChatWho, rank: Int = 0): ShortcutInfoCompat {
        // The same intent a notification uses to open its chat.
        val open = Intent(context, MainActivity::class.java)
            .setAction(Notifier.OPEN_THREAD)
            .setData(Uri.parse("kevintexts://thread/${chat.threadId}"))
            .putExtra(Notifier.THREAD, chat.threadId)
            // A shortcut pinned to the home screen outlives its chat. With
            // the numbers, a tap finds the new chat (as for a widget).
            .putExtra(Notifier.NUMBERS, chat.numbers.toTypedArray())
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP)
        val label = chat.title.ifBlank { "No number" }
        val builder = ShortcutInfoCompat.Builder(context, id(chat.threadId))
            .setShortLabel(label)
            .setLongLabel(label)
            .setLongLived(true)
            .setRank(rank)
            .setIntent(open)
            .setIcon(IconCompat.createWithAdaptiveBitmap(
                Faces.full(context, label, chat.numbers.firstOrNull() ?: "",
                    ChatColors(context).fillOf(chat.threadId))))
            .setPersons(chat.numbers.mapIndexed { i, n ->
                Person.Builder().setName(chat.names.getOrNull(i) ?: n).setKey(n).build()
            }.toTypedArray())
        // A face in the phone's share menu (res/xml/shortcuts.xml) only for a
        // chat the person texted: a text that only came in may be spam.
        if (texted.contains(id(chat.threadId))) builder.setCategories(setOf(SHARE_CATEGORY))
        return builder.build()
    }

    companion object {
        /** The "New conversation" shortcut (res/xml/shortcuts.xml). */
        const val NEW_CHAT = "io.github.kevin_the_llm.kevintexts.NEW_CHAT"

        /** How many chats the app icon offers. Google Messages: 3. */
        private const val RECENT = 3

        /** More texted chats for the share menu. Android allows about 15 in all. */
        private const val SHARE_FACES = 7
        private val LOCK = Any()

        private val queued = AtomicBoolean(false)

        fun id(threadId: Long) = "thread_$threadId"

        /** The same name as the share target in res/xml/shortcuts.xml. */
        const val SHARE_CATEGORY = "io.github.kevin_the_llm.kevintexts.category.SHARE_TARGET"

        /**
         * [showRecent] soon, on the work thread. Many asks while one waits
         * (a rescan marks many chats) make one job, so sends do not wait.
         */
        fun showRecentSoon(context: Context) {
            if (!queued.compareAndSet(false, true)) return
            val app = context.applicationContext
            Work.thread.execute {
                queued.set(false)
                ChatShortcuts(app).showRecent()
            }
        }
    }
}
