package io.github.kevin_the_llm.kevintexts

import android.content.Context
import android.provider.Telephony
import android.util.Log

/** Chats to the trash and back, and deleting for good. Use it on Work.thread only. */
class ChatRemoval(context: Context) {
    private val app = context.applicationContext
    private val trash = Trash(app)

    /**
     * Put a chat in the trash. One that came back after an earlier delete
     * joins its older texts there, and the 30 days start again for all.
     */
    fun moveToTrash(threadId: Long) {
        val chat = TextStore(app).asTrashed(threadId, System.currentTimeMillis())
        // First: a scheduled text that goes out would start the chat again.
        ScheduledTexts(app).removeThread(threadId)
        ScheduledSender(app).setAlarm()
        trash.put(chat)
        // An archived chat comes back to the list with its next new text.
        val archive = Archive(app)
        val archiveKey = Logic.textKey(threadId)
        if (archive.all().containsKey(archiveKey) && !archive.isSpam(threadId)) {
            archive.set(archiveKey, 0)
        }
        leaveList(threadId)
    }

    fun restore(threadId: Long) {
        trash.remove(threadId)
        ChatShortcuts(app).showRecent()
    }

    /** Delete what the trash holds of a chat. Texts that came later stay. */
    fun deleteForGood(threadId: Long) {
        val chat = trash.of(threadId) ?: return
        // Android ignores a delete from any other app.
        if (!isTextingApp()) throw IllegalStateException("not the texting app")
        val store = TextStore(app)
        val textKeys = store.textKeysIn(chat)
        val isWholeChat = store.messages(threadId, 1).isEmpty()
        if (isWholeChat) forgetLook(threadId)
        store.deleteTextsIn(chat)
        if (store.textKeysIn(chat).isNotEmpty()) throw IllegalStateException("texts left")
        forgetTexts(threadId, textKeys)
        if (isWholeChat) forgetChat(threadId)
        trash.remove(threadId)
    }

    /** Delete for good what was in the trash for 30 days. */
    fun deleteOld(now: Long = System.currentTimeMillis()) {
        if (!isTextingApp()) return
        for (chat in trash.all().values) {
            if (chat.goneAt > now) continue
            try {
                deleteForGood(chat.threadId)
            } catch (e: RuntimeException) {
                // It stays in the trash, and the next time tries again.
                Log.w(Sender.TAG, "trash not emptied: " + e.javaClass.simpleName)
                ErrorLog(app).add("trash not emptied", e)
            }
        }
    }

    /**
     * Delete some texts of a chat for good. True if they were its last ones:
     * Android drops a chat with no texts, so what the app keeps about it
     * goes too. On Work.thread, so no new text can come in between.
     */
    fun deleteTexts(threadId: Long, smsIds: List<Long>, mmsIds: List<Long>): Boolean {
        val store = TextStore(app)
        val count = smsIds.size + mmsIds.size
        val isWholeChat = store.messages(threadId, count + 1).size <= count
        if (isWholeChat && trash.of(threadId) == null) {
            forgetLook(threadId)
            store.deleteThread(threadId)
            forgetChat(threadId)
            return true
        }
        val allGone = store.deleteTexts(smsIds, mmsIds)
        val textKeys = smsIds.map { "s$it" } + mmsIds.map { "m$it" }
        forgetTexts(threadId, textKeys)
        // After that, so a text that is gone leaves no star or link behind.
        if (!allGone) throw IllegalStateException("texts left")
        // Its older texts are still in the trash, with the chat's name and color.
        if (isWholeChat) leaveList(threadId)
        return isWholeChat
    }

    /** The chat has no texts to show: take it out of every list, and off the screen. */
    private fun leaveList(threadId: Long) {
        Pins(app).setPinned(Logic.textKey(threadId), false)
        ChatShortcuts(app).remove(threadId)
        Drafts(app).forget(Logic.textKey(threadId))
        Snoozes(app).set(Logic.textKey(threadId), null)
        AppSettings(app).forgetMemory(threadId)
        Notifier(app).cancel(threadId)
        ChatShortcuts(app).showRecent()
    }

    private fun isTextingApp() = Telephony.Sms.getDefaultSmsPackage(app) == app.packageName

    /** Before the texts go: the widget's title then comes from the chat's people. */
    private fun forgetLook(threadId: Long) {
        ChatColors(app).set(Logic.textKey(threadId), null)
        GroupNames(app).rename(threadId, null)
    }

    /** All else the app keeps about a chat: Android may give its number to a new chat. */
    private fun forgetChat(threadId: Long) {
        ReactionLinks(app).clear(threadId)
        Stars(app).clear(threadId)
        Sims(app).choose(threadId, Sims.PHONE_CHOICE)
        leaveList(threadId)
    }

    private fun forgetTexts(threadId: Long, textKeys: List<String>) {
        ReactionLinks(app).forgetTexts(threadId, textKeys.toSet())
        for (textKey in textKeys) Stars(app).set(threadId, textKey, null)
    }

    companion object {
        /** [deleteOld], after the work that waits. At an app start and with each new text. */
        fun deleteOldSoon(app: Context) {
            Work.thread.execute { ChatRemoval(app).deleteOld() }
        }
    }
}
