package io.github.kevin_the_llm.kevintexts

import android.content.ContentValues
import android.content.Context
import android.provider.BlockedNumberContract
import android.provider.BlockedNumberContract.BlockedNumbers
import android.util.Log

/**
 * The phone's own block list (the same one Google Messages and the Phone
 * app use). A number on it can't text or call in any app: Android drops
 * its texts before they reach this app. Only the default texting app (or
 * the phone app) may read or change it.
 */
class Blocked(private val context: Context) {
    private fun allowed() = try {
        BlockedNumberContract.canCurrentUserBlockNumbers(context)
    } catch (e: RuntimeException) {
        false
    }

    fun all(): List<String> {
        if (!allowed()) return emptyList()
        val out = ArrayList<String>()
        try {
            context.contentResolver.query(BlockedNumbers.CONTENT_URI,
                arrayOf(BlockedNumbers.COLUMN_ORIGINAL_NUMBER), null, null,
                BlockedNumbers.COLUMN_ORIGINAL_NUMBER + " ASC")?.use { c ->
                while (c.moveToNext()) c.getString(0)?.let { out.add(it) }
            }
        } catch (e: RuntimeException) {
            Log.w(Sender.TAG, "block list not read: " + e.javaClass.simpleName)
        }
        return out
    }

    /** False if the phone did not take it. */
    fun block(number: String): Boolean {
        val n = number.trim()
        if (n.isEmpty() || !allowed()) return false
        return try {
            context.contentResolver.insert(BlockedNumbers.CONTENT_URI,
                ContentValues().apply { put(BlockedNumbers.COLUMN_ORIGINAL_NUMBER, n) }) != null
        } catch (e: RuntimeException) {
            Log.w(Sender.TAG, "number not blocked: " + e.javaClass.simpleName)
            false
        }
    }

    fun unblock(number: String) {
        if (!allowed()) return
        try {
            BlockedNumberContract.unblock(context, number)
            forgetBlockedMarks(number)
        } catch (e: RuntimeException) {
            Log.w(Sender.TAG, "number not unblocked: " + e.javaClass.simpleName)
        }
    }

    /**
     * The number was unblocked: its chats lose the "blocked" spam mark, so
     * the chat list, Kevin's next check and the app icon treat them as not
     * checked yet. Clearing a mark also refreshes the app icon.
     */
    private fun forgetBlockedMarks(number: String) {
        val settings = AppSettings(context)
        val store = TextStore(context)
        val chats = Logic.chatsBlockedFor(settings.spamMarks(), number) { store.recipients(it) }
        for (thread in chats) settings.set("spam.$thread", null)
    }
}

/** The app's own small settings (for example spam protection on or off). */
class AppSettings(context: Context) {
    private val app = context.applicationContext
    private val prefs = context.getSharedPreferences("kevintexts-settings", Context.MODE_PRIVATE)
    private val name = Regex("^[a-z0-9_:.-]{1,80}$")

    fun get(key: String): String? = if (name.matches(key)) prefs.getString(key, null) else null

    fun set(key: String, value: String?) {
        if (!name.matches(key)) return
        val e = prefs.edit()
        if (value == null) e.remove(key) else e.putString(key, value.take(Logic.settingLimit(key)))
        e.apply()
        val thread = key.removePrefix("spam.").toLongOrNull()
        if (key.startsWith("spam.") && thread != null) {
            SpamLog(app).add(thread, "mark set " + (value ?: "none"))
            ChatShortcuts.showRecentSoon(app)
        }
    }

    /**
     * True if Kevin may check this chat now: it has no mark, or its last try
     * was killed before it ended (Logic.spamOpen), and it had fewer than
     * [Logic.SPAM_TRIES] tries.
     */
    fun spamOpen(threadId: Long, now: Long = System.currentTimeMillis()): Boolean =
        synchronized(spamLock) { openLocked(threadId, now) }

    private fun openLocked(threadId: Long, now: Long): Boolean = Logic.spamOpen(
        prefs.getString(spamKey(threadId), null), tries(threadId),
        prefs.getString(claimKey(threadId), null)?.toLongOrNull() ?: 0L, now)

    /**
     * Mark a chat as sent to Kevin for a spam check ("asked"), as one more
     * try, with the time it started. Two checks can start at once (the open
     * app and a new text): only one gets a ticket (the start time), and only
     * that one sends the texts. 0: no ticket.
     */
    fun claimSpam(threadId: Long, now: Long = System.currentTimeMillis()): Long =
        synchronized(spamLock) {
            if (!openLocked(threadId, now)) return 0L
            prefs.edit()
                .putString(spamKey(threadId), "asked")
                .putString(triesKey(threadId), (tries(threadId) + 1).toString())
                .putString(claimKey(threadId), now.toString())
                .apply()
            now
        }

    /**
     * The try with [ticket] got Kevin's [mark]. Saved only if the chat is
     * still "asked" by this same try: a mark the person set meanwhile, or a
     * newer try, stays. Gives back the chat's mark after it.
     */
    fun answerSpam(threadId: Long, ticket: Long, mark: String): String? =
        synchronized(spamLock) {
            if (!ownsLocked(threadId, ticket)) {
                val kept = prefs.getString(spamKey(threadId), null)
                SpamLog(app).add(threadId, "answer $mark not saved, kept ${kept ?: "none"}")
                return kept
            }
            prefs.edit().putString(spamKey(threadId), mark).remove(claimKey(threadId)).apply()
            SpamLog(app).add(threadId, "answer $mark")
            // A chat Kevin thinks is spam leaves the app icon.
            ChatShortcuts.showRecentSoon(app)
            mark
        }

    /**
     * The try with [ticket] ended with no answer from Kevin. Only if it
     * still owns the chat: the chat may be checked again, or, after its last
     * try, stays "asked" for good.
     */
    fun releaseSpam(threadId: Long, ticket: Long): Boolean = synchronized(spamLock) {
        if (!ownsLocked(threadId, ticket)) return false
        val e = prefs.edit().remove(claimKey(threadId))
        if (tries(threadId) < Logic.SPAM_TRIES) e.remove(spamKey(threadId))
        e.apply()
        SpamLog(app).add(threadId, "no answer, try ${tries(threadId)}")
        ChatShortcuts.showRecentSoon(app)
        true
    }

    /**
     * Forget a chat's spam check, for a rescan: its mark, tries and start
     * time. False: a check of it runs now, so nothing changes.
     */
    fun resetSpam(threadId: Long, now: Long = System.currentTimeMillis()): Boolean =
        synchronized(spamLock) {
            val mark = prefs.getString(spamKey(threadId), null)
            val claimedAt = prefs.getString(claimKey(threadId), null)?.toLongOrNull() ?: 0L
            if (Logic.spamCheckRunning(mark, claimedAt, now)) return false
            SpamLog(app).add(threadId, "reset, was ${mark ?: "none"}")
            prefs.edit()
                .remove(spamKey(threadId))
                .remove(triesKey(threadId))
                .remove(claimKey(threadId))
                .apply()
            ChatShortcuts.showRecentSoon(app)
            true
        }

    /** Every chat's number of tries, by chat id, for finding bugs. */
    fun spamTries(): Map<String, String> {
        val tries = HashMap<String, String>()
        for ((key, value) in prefs.all) {
            if (!key.startsWith("spam_tries.") || value !is String) continue
            val id = key.removePrefix("spam_tries.")
            if (id.toLongOrNull() != null) tries[id] = value
        }
        return tries
    }

    /** The chat is still "asked" by the try with [ticket]. */
    private fun ownsLocked(threadId: Long, ticket: Long): Boolean =
        ticket > 0L && prefs.getString(spamKey(threadId), null) == "asked" &&
            prefs.getString(claimKey(threadId), null)?.toLongOrNull() == ticket

    private fun tries(threadId: Long): Int =
        prefs.getString(triesKey(threadId), null)?.toIntOrNull() ?: 0

    /** The spam mark of one chat (lib/spam.dart), or null. */
    fun spamMark(threadId: Long): String? = prefs.getString(spamKey(threadId), null)

    /** Every chat's spam mark, by chat id (as text, for Flutter). */
    fun spamMarks(): Map<String, String> {
        val marks = HashMap<String, String>()
        for ((key, value) in prefs.all) {
            if (!key.startsWith("spam.") || value !is String) continue
            val id = key.removePrefix("spam.")
            if (id.toLongOrNull() != null) marks[id] = value
        }
        return marks
    }

    /**
     * True if Kevin may remember things from a chat: Kevin is on, his memory
     * is on, and the person chose a kind of chats or picked one.
     */
    fun memoryIsOn(): Boolean {
        if (get(KEVIN_OFF) == "on" || get(MEMORY_SINCE) == null) return false
        return memoryChoiceSince() != null || memoryMarks().isNotEmpty()
    }

    /**
     * Since when chats count without being picked, in ms. Null while only
     * picked chats count. The setting is like "contacts.1767225600000"
     * (lib/memory_choice.dart).
     */
    fun memoryChoiceSince(): Long? {
        val rule = get(MEMORY_RULE) ?: return null
        if (rule.substringBefore('.') == "picked") return null
        return rule.substringAfter('.').toLongOrNull()
    }

    /** The chats Kevin may remember, each with its mark (lib/remember.dart). */
    fun memoryMarks(): Map<Long, String> {
        val marks = HashMap<Long, String>()
        for ((key, value) in prefs.all) {
            if (!key.startsWith(MEMORY_CHAT) || value !is String) continue
            val threadId = key.removePrefix(MEMORY_CHAT).toLongOrNull() ?: continue
            marks[threadId] = value
        }
        return marks
    }

    /** Chat [threadId] was deleted. Android may give its number to a new chat
     *  later, which Kevin must not read. */
    fun forgetMemory(threadId: Long) = set(MEMORY_CHAT + threadId, null)

    companion object {
        private val spamLock = Any()

        private fun spamKey(threadId: Long) = "spam.$threadId"
        private fun triesKey(threadId: Long) = "spam_tries.$threadId"

        /** When the chat's last try started, in ms. */
        private fun claimKey(threadId: Long) = "spam_claim.$threadId"

        /** Spam protection: "ahead" checks texts as they come (lib/kevin.dart). */
        const val SPAM_CHECK = "spam_check"
        const val SPAM_AHEAD = "ahead"

        /** "on": Kevin is off. Nothing goes to him. */
        const val KEVIN_OFF = "kevin_off"

        /** When the person turned Kevin's memory on, in ms (lib/remember.dart). */
        const val MEMORY_SINCE = "memory_since"
        private const val MEMORY_CHAT = "memory."
        private const val MEMORY_RULE = "memory_rule"

        /** "hide": a text notification shows who wrote, never the words. */
        const val LOCK_WORDS = "lock_words"

        /** "on": ask the phone company for delivery reports. */
        const val DELIVERY = "delivery"

        /** "off": secure chats send no read marks and no typing dots. */
        const val SECURE_RECEIPTS = "secure_receipts"
    }
}
