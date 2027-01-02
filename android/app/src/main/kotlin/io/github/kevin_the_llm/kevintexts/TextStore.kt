package io.github.kevin_the_llm.kevintexts

import android.content.ContentValues
import android.content.Context
import android.net.Uri
import android.provider.Telephony

/** One text as the app keeps it in memory. No part of it is ever logged. */
data class StoredText(
    val id: Long,
    val threadId: Long,
    /** Who sent it (a text that came in) or who it is for (a plain text out). */
    val address: String,
    val body: String,
    val date: Long,
    val type: Int,
    val read: Boolean,
    /** A picture or group text (MMS). Its [id] is from another table. */
    val mms: Boolean = false,
    val parts: List<Part> = emptyList(),
    /** The phone company holds it; the phone has not fetched it yet. */
    val waiting: Boolean = false,
    /** The delivery report's status (0: delivered), or -1 for none. */
    val status: Int = -1,
    /**
     * Why Android did not send it; 0 or -1: none. For a plain text its code,
     * for a picture or group text only "no answer" (Logic.NO_ANSWER).
     */
    val error: Int = 0,
    /** When it left the sender's phone, in ms; 0 if the phone does not know. */
    val sentDate: Long = 0,
    /** A picture text's size in bytes; 0 if the phone does not know. */
    val size: Long = 0,
) {
    /** The sign-in code in a text that came in, or null. */
    fun code(): String? =
        if (type == Telephony.Sms.MESSAGE_TYPE_INBOX) VerificationCode.find(body) else null

    /** The words for a notification or the chat list. */
    fun preview(): String = when {
        body.isNotBlank() -> body
        waiting -> "A picture text is on its way"
        parts.any { it.mime.startsWith("image/") } -> "Picture"
        parts.any { it.mime.startsWith("video/") } -> "Video"
        parts.any { it.mime.startsWith("audio/") } -> "Audio message"
        parts.any { Logic.isContactCard(it.mime, it.name) } -> "Contact card"
        parts.isNotEmpty() -> "File"
        else -> ""
    }
}

/** Who a chat is with, and the title it shows. */
data class ChatWho(
    val threadId: Long,
    /** The other people's phone numbers, and a name (or the number) for each. */
    val numbers: List<String>,
    val names: List<String>,
    /** The name the person gave the chat, if any. A chat with one person can have one too. */
    val groupName: String?,
) {
    val group: Boolean get() = numbers.size > 1
    val title: String get() = Logic.chatTitle(groupName, names)
}

/** One attached file of a picture text. */
data class Part(val id: Long, val mime: String, val name: String)

/**
 * The phone's own text store (the Telephony provider). The default texting
 * app must write every text it gets into this store; no other app does.
 */
class TextStore(private val context: Context) {
    private val cr get() = context.contentResolver

    /** The chats in the trash. Every reader here leaves their texts out. */
    private val trash: Map<Long, TrashedChat> by lazy { Trash(context).all() }

    private fun isInTrash(threadId: Long, id: Long, date: Long, isMms: Boolean): Boolean =
        trash[threadId]?.holds(id, date, isMms) ?: false

    /** Ends a question about one chat's texts, so the trash is left out. */
    private fun andNotInTrash(threadId: Long, isMms: Boolean): String {
        val trashed = trash[threadId] ?: return ""
        return " AND NOT " + trashed.whereHeld(isMms)
    }

    fun threadIdFor(address: String): Long =
        Telephony.Threads.getOrCreateThreadId(context, address)

    /** The chat for a set of people. More than one makes a group chat. */
    fun threadIdFor(addresses: Set<String>): Long =
        Telephony.Threads.getOrCreateThreadId(context, addresses)

    /** The other people's phone numbers of a chat. Never this phone's own. */
    fun recipients(threadId: Long): List<String> = others(rawRecipients(threadId))

    /** The people and the title of one chat. */
    fun who(threadId: Long): ChatWho {
        val numbers = recipients(threadId)
        val contacts = Contacts(context)
        return ChatWho(threadId, numbers, numbers.map { contacts.nameFor(it) ?: it },
            GroupNames(context).of(threadId))
    }

    /**
     * The chats Kevin may remember, in the shape the Flutter side reads. It
     * decides which of them count (lib/remember.dart).
     */
    fun memoryChats(): List<Map<String, Any?>> {
        val settings = AppSettings(context)
        val marks = settings.memoryMarks()
        val threadIds = LinkedHashSet(marks.keys)
        settings.memoryChoiceSince()?.let { threadIds.addAll(threadsSince(it)) }
        val chats = ArrayList<Map<String, Any?>>()
        for (threadId in threadIds) {
            val chat = who(threadId)
            chats.add(mapOf(
                "id" to threadId,
                "mark" to (marks[threadId] ?: ""),
                "addresses" to chat.numbers,
                "names" to chat.names,
            ))
        }
        return chats
    }

    /** The chats whose newest text is from [since] (in ms) or later. */
    private fun threadsSince(since: Long): List<Long> {
        val uri = Telephony.Threads.CONTENT_URI.buildUpon()
            .appendQueryParameter("simple", "true").build()
        // The phone keeps a picture text's time in whole seconds.
        val sinceSecond = since - since % 1000
        val threadIds = ArrayList<Long>()
        cr.query(uri, arrayOf(Telephony.Threads._ID, Telephony.Threads.DATE),
            null, null, null)?.use { c ->
            while (c.moveToNext()) {
                if (c.getLong(1) >= sinceSecond) threadIds.add(c.getLong(0))
            }
        }
        return threadIds
    }

    private fun rawRecipients(threadId: Long): List<String> {
        val uri = Telephony.Threads.CONTENT_URI.buildUpon()
            .appendQueryParameter("simple", "true").build()
        return cr.query(uri, arrayOf(Telephony.Threads.RECIPIENT_IDS),
            Telephony.Threads._ID + " = ?", arrayOf(threadId.toString()), null)
            ?.use { c -> if (c.moveToFirst()) c.getString(0) else null }
            ?.let { ids -> Logic.recipientIds(ids).mapNotNull { address(it) } }
            ?: emptyList()
    }

    private val own: Set<String> by lazy { OwnNumbers(context).all() }

    /** [numbers] without this phone's own number, unless nothing would be left. */
    private fun others(numbers: List<String>): List<String> {
        if (own.isEmpty()) return numbers
        val rest = numbers.filter { n -> own.none { Logic.sameNumber(it, n) } }
        return rest.ifEmpty { numbers }
    }

    /**
     * A group text names all its members, this phone too. The library leaves
     * this phone out only if the SIM tells its number; many do not. Then the
     * text lands in a chat of "the others and me", apart from the chat the
     * person writes in. Put such a text in the chat of the others only.
     */
    fun fixGroupThread(mms: Uri) {
        if (own.isEmpty()) return
        val thread = threadOfMms(mms) ?: return
        val raw = rawRecipients(thread)
        val rest = others(raw)
        if (rest.size == raw.size || rest.isEmpty()) return
        val right = threadIdFor(rest.toSet())
        if (right == thread) return
        val values = ContentValues().apply { put(Telephony.Mms.THREAD_ID, right) }
        cr.update(mms, values, null, null)
    }

    /** A picture text the phone company holds and the phone has not fetched. */
    data class Waiting(val uri: Uri, val location: String, val transaction: String, val subId: Int)

    /** The waiting picture texts that can still be fetched. */
    fun waitingMms(now: Long): List<Waiting> = notices(now).filter { !it.second }.map { it.first }

    /**
     * Notices whose picture is already saved. Android did not delete them
     * after the fetch, so each app start fetched
     * the same pictures again and saved another copy. They are dropped.
     */
    fun savedNotices(now: Long): List<Waiting> = notices(now).filter { it.second }.map { it.first }

    /** Each fetchable notice, and whether its picture is already saved. */
    private fun notices(now: Long): List<Pair<Waiting, Boolean>> {
        val saved = savedKeys()
        val out = ArrayList<Pair<Waiting, Boolean>>()
        cr.query(Telephony.Mms.CONTENT_URI,
            arrayOf(Telephony.Mms._ID, Telephony.Mms.CONTENT_LOCATION,
                Telephony.Mms.TRANSACTION_ID, Telephony.Mms.SUBSCRIPTION_ID,
                Telephony.Mms.EXPIRY, Telephony.Mms.DATE),
            Telephony.Mms.MESSAGE_TYPE + " = " + MMS_NOTE, null, null)?.use { c ->
            while (c.moveToNext()) {
                val location = c.getString(1) ?: continue
                // An old notice (maybe from the last texting app) can never be
                // fetched. Do not count it.
                if (!Logic.canFetchMms(c.getLong(5), c.getLong(4), now)) continue
                val transaction = c.getString(2) ?: ""
                val sub = if (c.isNull(3)) -1 else c.getInt(3)
                out.add(Waiting(
                    Uri.withAppendedPath(Telephony.Mms.CONTENT_URI, c.getLong(0).toString()),
                    location, transaction, sub,
                ) to Logic.alreadySaved(transaction, location, c.getLong(5), sub, saved))
            }
        }
        return out
    }

    /** Keys of fetched picture texts: ids, address, when saved, which SIM. */
    private fun savedKeys(): List<Logic.SavedKey> {
        val out = ArrayList<Logic.SavedKey>()
        cr.query(Telephony.Mms.CONTENT_URI,
            arrayOf(Telephony.Mms.TRANSACTION_ID, Telephony.Mms.CONTENT_LOCATION,
                Telephony.Mms.DATE, Telephony.Mms.SUBSCRIPTION_ID),
            Telephony.Mms.MESSAGE_TYPE + " = " + MMS_RETRIEVED, null, null)?.use { c ->
            while (c.moveToNext()) out.add(Logic.SavedKey(
                c.getString(0), c.getString(1), c.getLong(2),
                if (c.isNull(3)) -1 else c.getInt(3)))
        }
        return out
    }

    /**
     * Delete the "picture waiting" notice of a picture text that was just
     * fetched. The MMS library tries this itself, but looks the notice up by
     * transaction id with the download address as the value, so it never
     * matches and the notice stays (it then showed as a "waiting" bubble and
     * was fetched again at the next start). Gives how many went.
     */
    fun dropNoticeOf(fetched: Uri): Int {
        val location = cr.query(fetched, arrayOf(Telephony.Mms.CONTENT_LOCATION), null, null, null)
            ?.use { c -> if (c.moveToFirst()) c.getString(0) else null }
        if (location.isNullOrBlank()) return 0
        return try {
            cr.delete(Telephony.Mms.CONTENT_URI,
                Telephony.Mms.MESSAGE_TYPE + " = " + MMS_NOTE + " AND " +
                    Telephony.Mms.CONTENT_LOCATION + " = ?", arrayOf(location))
        } catch (e: RuntimeException) {
            0
        }
    }

    /** Delete these rows. Gives how many went (Android may refuse some). */
    fun deleteMms(uris: List<Uri>): Int = uris.sumOf { u ->
        try {
            cr.delete(u, null, null)
        } catch (e: RuntimeException) {
            0
        }
    }

    /**
     * Repeated copies of one fetched picture text (Logic.extraCopies), from
     * the days when each app start saved another one. Inbox only.
     */
    fun extraMmsCopies(): List<Uri> {
        val rows = ArrayList<Logic.SavedMms>()
        cr.query(Telephony.Mms.CONTENT_URI,
            arrayOf(Telephony.Mms._ID, Telephony.Mms.THREAD_ID, Telephony.Mms.MESSAGE_ID,
                Telephony.Mms.TRANSACTION_ID, Telephony.Mms.MESSAGE_SIZE, Telephony.Mms.DATE_SENT),
            Telephony.Mms.MESSAGE_TYPE + " = " + MMS_RETRIEVED + " AND " +
                Telephony.Mms.MESSAGE_BOX + " = " + Telephony.Mms.MESSAGE_BOX_INBOX,
            null, null)?.use { c ->
            while (c.moveToNext()) rows.add(Logic.SavedMms(
                c.getLong(0), c.getLong(1), c.getString(2), c.getString(3),
                c.getLong(4), c.getLong(5)))
        }
        return Logic.extraCopies(rows).map {
            Uri.withAppendedPath(Telephony.Mms.CONTENT_URI, it.toString())
        }
    }

    /** The SIM saved on a text. Null if the text or its SIM is not known. */
    fun simOf(mms: Boolean, id: Long): Int? {
        val table = if (mms) Telephony.Mms.CONTENT_URI else Telephony.Sms.CONTENT_URI
        val column = if (mms) Telephony.Mms.SUBSCRIPTION_ID else Telephony.Sms.SUBSCRIPTION_ID
        val uri = Uri.withAppendedPath(table, id.toString())
        cr.query(uri, arrayOf(column), null, null, null)?.use { rows ->
            if (!rows.moveToFirst() || rows.isNull(0)) return null
            return rows.getInt(0).takeIf { it >= 0 }
        }
        return null
    }

    /** Save a text that just arrived. Null if the store did not take it. */
    fun saveIncoming(address: String, body: String, sentAt: Long, subId: Int): StoredText? {
        val threadId = threadIdFor(address)
        val now = System.currentTimeMillis()
        val values = ContentValues().apply {
            put(Telephony.Sms.ADDRESS, address)
            put(Telephony.Sms.BODY, body)
            put(Telephony.Sms.DATE, now)
            put(Telephony.Sms.DATE_SENT, sentAt)
            put(Telephony.Sms.READ, 0)
            put(Telephony.Sms.SEEN, 0)
            put(Telephony.Sms.THREAD_ID, threadId)
            if (subId >= 0) put(Telephony.Sms.SUBSCRIPTION_ID, subId)
        }
        val uri = cr.insert(Telephony.Sms.Inbox.CONTENT_URI, values) ?: return null
        val id = uri.lastPathSegment?.toLongOrNull() ?: return null
        return StoredText(id, threadId, address, body, now,
            Telephony.Sms.MESSAGE_TYPE_INBOX, false)
    }

    /** Save a text the user is sending, as "going out". Null on failure. */
    fun addOutgoing(address: String, body: String, subId: Int): Uri? {
        val values = ContentValues().apply {
            put(Telephony.Sms.ADDRESS, address)
            put(Telephony.Sms.BODY, body)
            put(Telephony.Sms.DATE, System.currentTimeMillis())
            put(Telephony.Sms.READ, 1)
            put(Telephony.Sms.SEEN, 1)
            put(Telephony.Sms.TYPE, Telephony.Sms.MESSAGE_TYPE_OUTBOX)
            put(Telephony.Sms.THREAD_ID, threadIdFor(address))
            if (subId >= 0) put(Telephony.Sms.SUBSCRIPTION_ID, subId)
        }
        return cr.insert(Telephony.Sms.CONTENT_URI, values)
    }

    /** A text that was going out is now sent. A failed text stays failed. */
    /** Save a delivery report's [status] on a sent text. */
    fun markDelivered(uri: Uri, status: Int) {
        cr.update(uri, ContentValues().apply { put(Telephony.Sms.STATUS, status) }, null, null)
    }

    fun markSent(uri: Uri) {
        val values = ContentValues().apply {
            put(Telephony.Sms.TYPE, Telephony.Sms.MESSAGE_TYPE_SENT)
            put(Telephony.Sms.DATE_SENT, System.currentTimeMillis())
        }
        cr.update(uri, values, Telephony.Sms.TYPE + " = ?",
            arrayOf(Telephony.Sms.MESSAGE_TYPE_OUTBOX.toString()))
    }

    /** [wrote]: see SendLog.add. */
    fun markFailed(uri: Uri, errorCode: Int, wrote: Long? = null) {
        SendLog(context).add(false, uri.lastPathSegment?.toLongOrNull() ?: 0, errorCode, wrote)
        val values = ContentValues().apply {
            put(Telephony.Sms.TYPE, Telephony.Sms.MESSAGE_TYPE_FAILED)
            put(Telephony.Sms.ERROR_CODE, errorCode)
        }
        cr.update(uri, values, null, null)
    }

    /**
     * Texts that are still "going out" long after they were written get
     * marked as failed, so the person can send them again.
     */
    fun failStaleOutgoing(now: Long): Int {
        val old = ArrayList<Pair<Long, Long>>()
        cr.query(Telephony.Sms.CONTENT_URI,
            arrayOf(Telephony.Sms._ID, Telephony.Sms.DATE),
            Telephony.Sms.TYPE + " = " + Telephony.Sms.MESSAGE_TYPE_OUTBOX, null, null)
            ?.use { c ->
                while (c.moveToNext()) {
                    val wrote = c.getLong(1)
                    if (wrote < now - Logic.SEND_LIMIT_MS) old.add(Pair(c.getLong(0), wrote))
                }
            }
        for ((id, wrote) in old) {
            markFailed(Uri.withAppendedPath(Telephony.Sms.CONTENT_URI, id.toString()),
                Logic.NO_ANSWER, wrote)
        }
        // The same for picture texts. Their date is in seconds.
        val oldMms = ArrayList<Pair<Long, Long>>()
        cr.query(Telephony.Mms.CONTENT_URI, arrayOf(Telephony.Mms._ID, Telephony.Mms.DATE),
            Telephony.Mms.MESSAGE_BOX + " = " + Telephony.Mms.MESSAGE_BOX_OUTBOX, null, null)
            ?.use { c ->
                while (c.moveToNext()) {
                    val wrote = c.getLong(1) * 1000
                    if (wrote < now - Logic.MMS_SEND_LIMIT_MS) oldMms.add(Pair(c.getLong(0), wrote))
                }
            }
        for ((id, wrote) in oldMms) {
            markMms(Uri.withAppendedPath(Telephony.Mms.CONTENT_URI, id.toString()), false,
                Logic.NO_ANSWER, wrote)
        }
        return old.size + oldMms.size
    }

    /** The newest picture text's row id, or 0. */
    fun lastMmsId(): Long {
        val newestFirst = Telephony.Mms._ID + " DESC LIMIT 1"
        cr.query(Telephony.Mms.CONTENT_URI, arrayOf(Telephony.Mms._ID), null, null, newestFirst)?.use { rows ->
            if (rows.moveToFirst()) return rows.getLong(0)
        }
        return 0
    }

    /** Picture texts still "going out" with a row id after [id]. */
    fun outgoingMmsAfter(id: Long): List<Uri> {
        val found = ArrayList<Uri>()
        val goingOut = Telephony.Mms.MESSAGE_BOX + " = " + Telephony.Mms.MESSAGE_BOX_OUTBOX
        val after = goingOut + " AND " + Telephony.Mms._ID + " > ?"
        cr.query(Telephony.Mms.CONTENT_URI, arrayOf(Telephony.Mms._ID), after, arrayOf(id.toString()), null)?.use { rows ->
            while (rows.moveToNext()) {
                val rowId = rows.getLong(0).toString()
                found.add(Uri.withAppendedPath(Telephony.Mms.CONTENT_URI, rowId))
            }
        }
        return found
    }

    /** A picture text that was going out is now sent, or failed with [code]. */
    fun markMms(uri: Uri, sent: Boolean, code: Int, wrote: Long? = null) {
        if (!sent) SendLog(context).add(true, uri.lastPathSegment?.toLongOrNull() ?: 0, code, wrote)
        val values = ContentValues().apply {
            put(Telephony.Mms.MESSAGE_BOX,
                if (sent) Telephony.Mms.MESSAGE_BOX_SENT else Telephony.Mms.MESSAGE_BOX_FAILED)
        }
        cr.update(uri, values, null, null)
    }

    /** The chat of one stored picture text. */
    fun threadOfMms(uri: Uri): Long? =
        cr.query(uri, arrayOf(Telephony.Mms.THREAD_ID), null, null, null)
            ?.use { c -> if (c.moveToFirst()) c.getLong(0) else null }

    /** The thread and the number of one stored text. */
    fun threadAndAddress(uri: Uri): Pair<Long, String>? =
        cr.query(uri, arrayOf(Telephony.Sms.THREAD_ID, Telephony.Sms.ADDRESS), null, null, null)
            ?.use { c -> if (c.moveToFirst()) Pair(c.getLong(0), c.getString(1) ?: "") else null }

    fun markThreadRead(threadId: Long) {
        val values = ContentValues().apply {
            put(Telephony.Sms.READ, 1)
            put(Telephony.Sms.SEEN, 1)
        }
        cr.update(Telephony.Sms.CONTENT_URI, values,
            Telephony.Sms.THREAD_ID + " = ? AND " + Telephony.Sms.READ + " = 0",
            arrayOf(threadId.toString()))
        val mms = ContentValues().apply {
            put(Telephony.Mms.READ, 1)
            put(Telephony.Mms.SEEN, 1)
        }
        cr.update(Telephony.Mms.CONTENT_URI, mms,
            Telephony.Mms.THREAD_ID + " = ? AND " + Telephony.Mms.READ + " = 0",
            arrayOf(threadId.toString()))
    }

    /**
     * Mark the newest text that came in on a thread as not read, so the chat
     * shows as unread. False if no text ever came in on it.
     */
    fun markThreadUnread(threadId: Long): Boolean {
        val id = arrayOf(threadId.toString())
        val newestSms = query(
            Telephony.Sms.THREAD_ID + " = ? AND " +
                Telephony.Sms.TYPE + " = " + Telephony.Sms.MESSAGE_TYPE_INBOX +
                andNotInTrash(threadId, isMms = false), id, 1)
        val newestMms = queryMms(
            Telephony.Mms.THREAD_ID + " = ? AND " +
                Telephony.Mms.MESSAGE_BOX + " = " + Telephony.Mms.MESSAGE_BOX_INBOX +
                andNotInTrash(threadId, isMms = true), id, 1)
        val newest = (newestSms + newestMms).maxByOrNull { it.date } ?: return false
        val table = if (newest.mms) Telephony.Mms.CONTENT_URI else Telephony.Sms.CONTENT_URI
        val readColumn = if (newest.mms) Telephony.Mms.READ else Telephony.Sms.READ
        val values = ContentValues().apply { put(readColumn, 0) }
        return cr.update(Uri.withAppendedPath(table, newest.id.toString()), values, null, null) > 0
    }

    /** Take one text out of the store, for example a failed one. */
    fun deleteMessage(id: Long, mms: Boolean) {
        val table = if (mms) Telephony.Mms.CONTENT_URI else Telephony.Sms.CONTENT_URI
        cr.delete(Uri.withAppendedPath(table, id.toString()), null, null)
    }

    /** Take texts out of the store. False if Android left some of them there. */
    fun deleteTexts(smsIds: List<Long>, mmsIds: List<Long>): Boolean {
        for (id in smsIds) deleteMessage(id, mms = false)
        for (id in mmsIds) deleteMessage(id, mms = true)
        return textsWithIds(smsIds, mmsIds).isEmpty()
    }

    /** The texts with these ids, from any chat. */
    fun textsWithIds(smsIds: List<Long>, mmsIds: List<Long>): List<StoredText> {
        val found = ArrayList<StoredText>()
        for (chunk in smsIds.chunked(500)) {
            val ids = chunk.joinToString(",")
            found.addAll(query(Telephony.Sms._ID + " IN (" + ids + ")", emptyArray(), chunk.size))
        }
        for (chunk in mmsIds.chunked(500)) {
            val ids = chunk.joinToString(",")
            found.addAll(queryMms(Telephony.Mms._ID + " IN (" + ids + ")", emptyArray(), chunk.size))
        }
        return found
    }

    /** Every text with a star and its chat, in the shape the Flutter side reads. */
    fun starred(): List<Map<String, Any?>> {
        val stars = Stars(context).all()
        val smsIds = stars.mapNotNull { Logic.idInKey(it.textKey, "s") }
        val mmsIds = stars.mapNotNull { Logic.idInKey(it.textKey, "m") }
        val dates = stars.associate { it.textKey to it.date }
        val chats = HashMap<Long, Map<String, Any?>>()
        val found = ArrayList<Map<String, Any?>>()
        for (text in textsWithIds(smsIds, mmsIds)) {
            val key = (if (text.mms) "m" else "s") + text.id
            if (dates[key] != text.date) continue
            if (isInTrash(text.threadId, text.id, text.date, text.mms)) continue
            val chat = chats.getOrPut(text.threadId) { chatOf(who(text.threadId)) }
            found.add(mapOf("text" to toMap(text), "chat" to chat))
        }
        return found
    }

    private fun chatOf(who: ChatWho): Map<String, Any?> = mapOf(
        "id" to who.threadId,
        "addresses" to who.numbers,
        "names" to who.names,
        "groupName" to who.groupName,
    )

    fun deleteThread(threadId: Long) {
        cr.delete(Uri.withAppendedPath(Telephony.Threads.CONTENT_URI, threadId.toString()),
            null, null)
    }

    /** A chat as it goes to the trash now: with every text it has. */
    fun asTrashed(threadId: Long, now: Long): TrashedChat {
        val sms = idsAndDates(Telephony.Sms.CONTENT_URI, threadId)
        val mms = idsAndDates(Telephony.Mms.CONTENT_URI, threadId)
        val newestSms = sms.maxOfOrNull { (_, date) -> date } ?: 0
        val newestMmsSecond = mms.maxOfOrNull { (_, date) -> date } ?: 0
        return TrashedChat(
            threadId,
            lastSmsId = sms.maxOfOrNull { (id, _) -> id } ?: 0,
            lastMmsId = mms.maxOfOrNull { (id, _) -> id } ?: 0,
            lastDate = maxOf(newestSms, newestMmsSecond * 1000),
            deletedAt = now,
        )
    }

    /** Row ids and times of a chat's texts ([where]: only some). A picture text's time is in seconds. */
    private fun idsAndDates(table: Uri, threadId: Long, where: String = ""): List<Pair<Long, Long>> {
        val found = ArrayList<Pair<Long, Long>>()
        // Both tables have the same names for these columns.
        cr.query(table, arrayOf(Telephony.Sms._ID, Telephony.Sms.DATE),
            Telephony.Sms.THREAD_ID + " = ?" + where, arrayOf(threadId.toString()), null)?.use { c ->
            while (c.moveToNext()) found.add(c.getLong(0) to c.getLong(1))
        }
        return found
    }

    /** True: the chat was deleted, and no text came since. */
    private fun isAllInTrash(threadId: Long): Boolean =
        trash.containsKey(threadId) && messages(threadId, 1).isEmpty()

    /** True if the stored text [text] of a chat is in the trash. */
    fun isInTrash(text: Uri, threadId: Long): Boolean {
        val isMms = text.authority == "mms"
        val id = text.lastPathSegment?.toLongOrNull() ?: return false
        val trashed = trash[threadId] ?: return false
        val table = if (isMms) Telephony.Mms.CONTENT_URI else Telephony.Sms.CONTENT_URI
        val held = idsAndDates(table, threadId, " AND " + trashed.whereHeld(isMms))
        return held.any { (heldId, _) -> heldId == id }
    }

    /** The keys ("s12", "m12") of the texts that [trashed] holds. */
    fun textKeysIn(trashed: TrashedChat): List<String> {
        val sms = idsAndDates(Telephony.Sms.CONTENT_URI, trashed.threadId,
            " AND " + trashed.whereHeld(isMms = false))
        val mms = idsAndDates(Telephony.Mms.CONTENT_URI, trashed.threadId,
            " AND " + trashed.whereHeld(isMms = true))
        return sms.map { (id, _) -> "s$id" } + mms.map { (id, _) -> "m$id" }
    }

    /** Delete the texts that [trashed] holds, for good. */
    fun deleteTextsIn(trashed: TrashedChat) {
        val thread = arrayOf(trashed.threadId.toString())
        cr.delete(Telephony.Sms.CONTENT_URI,
            Telephony.Sms.THREAD_ID + " = ? AND " + trashed.whereHeld(isMms = false), thread)
        cr.delete(Telephony.Mms.CONTENT_URI,
            Telephony.Mms.THREAD_ID + " = ? AND " + trashed.whereHeld(isMms = true), thread)
    }

    /** What is in the trash, in the shape the Flutter side reads. */
    fun trashedChats(): List<Map<String, Any?>> {
        val chats = ArrayList<Map<String, Any?>>()
        for (trashed in trash.values) {
            val count = textKeysIn(trashed).size
            // Another app deleted them. The entry goes when its 30 days end.
            if (count == 0) continue
            chats.add(mapOf(
                "chat" to chatOf(who(trashed.threadId)),
                "count" to count,
                "snippet" to (newestIn(trashed)?.preview() ?: ""),
                "goneAt" to trashed.goneAt,
            ))
        }
        return chats
    }

    private fun newestIn(trashed: TrashedChat): StoredText? {
        val thread = arrayOf(trashed.threadId.toString())
        val sms = query(Telephony.Sms.THREAD_ID + " = ? AND " +
            trashed.whereHeld(isMms = false), thread, 1)
        val mms = queryMms(Telephony.Mms.THREAD_ID + " = ? AND " +
            trashed.whereHeld(isMms = true), thread, 1)
        return (sms + mms).maxByOrNull { it.date }
    }

    /** The newest [limit] texts of a thread, plain and picture, oldest first. */
    fun messages(threadId: Long, limit: Int): List<StoredText> {
        val id = arrayOf(threadId.toString())
        val all = query(
            Telephony.Sms.THREAD_ID + " = ?" + andNotInTrash(threadId, isMms = false), id, limit) +
            queryMms(
                Telephony.Mms.THREAD_ID + " = ?" + andNotInTrash(threadId, isMms = true), id, limit)
        return all.sortedWith(compareBy({ it.date }, { it.id })).takeLast(limit.coerceIn(1, MAX_TEXTS))
    }

    /** The FIRST [limit] plain texts that came in on a thread, oldest first. */
    fun firstIncoming(threadId: Long, limit: Int): List<StoredText> {
        val out = ArrayList<StoredText>()
        cr.query(
            Telephony.Sms.CONTENT_URI,
            arrayOf(
                Telephony.Sms._ID, Telephony.Sms.THREAD_ID, Telephony.Sms.ADDRESS,
                Telephony.Sms.BODY, Telephony.Sms.DATE, Telephony.Sms.TYPE,
                Telephony.Sms.READ,
            ),
            Telephony.Sms.THREAD_ID + " = ? AND " + Telephony.Sms.TYPE + " = " +
                Telephony.Sms.MESSAGE_TYPE_INBOX + andNotInTrash(threadId, isMms = false),
            arrayOf(threadId.toString()),
            Telephony.Sms.DATE + " ASC, " + Telephony.Sms._ID + " ASC LIMIT " +
                limit.coerceIn(1, 50),
        )?.use { c ->
            while (c.moveToNext()) {
                out.add(StoredText(
                    c.getLong(0), c.getLong(1), c.getString(2) ?: "", c.getString(3) ?: "",
                    c.getLong(4), c.getInt(5), c.getInt(6) != 0))
            }
        }
        return out
    }

    /** The chats with [words] in any of their texts, also old ones. */
    fun threadsWithWords(words: String): Set<Long> {
        val pattern = arrayOf(Logic.likePattern(words))
        val threads = HashSet<Long>()
        cr.query(Telephony.Sms.CONTENT_URI,
            arrayOf(Telephony.Sms.THREAD_ID, Telephony.Sms.BODY, Telephony.Sms._ID,
                Telephony.Sms.DATE),
            Telephony.Sms.BODY + " LIKE ? ESCAPE '\\'", pattern, null)?.use { c ->
            while (c.moveToNext()) {
                val body = c.getString(1) ?: continue
                if (isInTrash(c.getLong(0), c.getLong(2), c.getLong(3), isMms = false)) continue
                if (body.contains(words, ignoreCase = true)) threads.add(c.getLong(0))
            }
        }
        threads.addAll(threadsOfMms(mmsWithWords(words, pattern)))
        return threads
    }

    /** The texts of one chat with [words] in them, also old ones, oldest first. */
    fun textsWithWords(threadId: Long, words: String): List<StoredText> {
        val pattern = Logic.likePattern(words)
        val thread = threadId.toString()
        val found = ArrayList<StoredText>()
        found.addAll(query(
            Telephony.Sms.THREAD_ID + " = ? AND " + Telephony.Sms.BODY + " LIKE ? ESCAPE '\\'" +
                andNotInTrash(threadId, isMms = false),
            arrayOf(thread, pattern), MAX_TEXTS))
        for (ids in mmsWithWords(words, arrayOf(pattern)).chunked(500)) {
            found.addAll(queryMms(
                Telephony.Mms.THREAD_ID + " = ? AND " + Telephony.Mms._ID +
                    " IN (" + ids.joinToString(",") + ")" + andNotInTrash(threadId, isMms = true),
                arrayOf(thread), MAX_TEXTS))
        }
        return found.filter { it.body.contains(words, ignoreCase = true) }
            .sortedWith(compareBy({ it.date }, { it.id }))
    }

    /** The picture and group texts with [words] in them. */
    private fun mmsWithWords(words: String, pattern: Array<String>): Set<Long> {
        val found = HashSet<Long>()
        cr.query(Uri.parse("content://mms/part"),
            arrayOf(Telephony.Mms.Part.MSG_ID, Telephony.Mms.Part.TEXT),
            Telephony.Mms.Part.CONTENT_TYPE + " = 'text/plain' AND " +
                Telephony.Mms.Part.TEXT + " LIKE ? ESCAPE '\\'", pattern, null)?.use { c ->
            while (c.moveToNext()) {
                val text = c.getString(1) ?: continue
                if (text.contains(words, ignoreCase = true)) found.add(c.getLong(0))
            }
        }
        return found
    }

    /** The chats that the picture and group texts [ids] are in. Not those in the trash. */
    private fun threadsOfMms(ids: Set<Long>): Set<Long> {
        val threads = HashSet<Long>()
        for (chunk in ids.chunked(500)) {
            cr.query(Telephony.Mms.CONTENT_URI,
                arrayOf(Telephony.Mms.THREAD_ID, Telephony.Mms._ID, Telephony.Mms.DATE),
                Telephony.Mms._ID + " IN (" + chunk.joinToString(",") + ")", null, null)?.use { c ->
                while (c.moveToNext()) {
                    val threadId = c.getLong(0)
                    if (isInTrash(threadId, c.getLong(1), c.getLong(2) * 1000, isMms = true)) continue
                    threads.add(threadId)
                }
            }
        }
        return threads
    }

    /** The newest unread texts that came in on a thread, oldest first. */
    fun unread(threadId: Long, limit: Int): List<StoredText> {
        val id = arrayOf(threadId.toString())
        val all = query(
            Telephony.Sms.THREAD_ID + " = ? AND " + Telephony.Sms.READ + " = 0 AND " +
                Telephony.Sms.TYPE + " = " + Telephony.Sms.MESSAGE_TYPE_INBOX +
                andNotInTrash(threadId, isMms = false), id, limit) +
            queryMms(
                Telephony.Mms.THREAD_ID + " = ? AND " + Telephony.Mms.READ + " = 0 AND " +
                    Telephony.Mms.MESSAGE_BOX + " = " + Telephony.Mms.MESSAGE_BOX_INBOX +
                    andNotInTrash(threadId, isMms = true), id, limit)
        return all.sortedWith(compareBy({ it.date }, { it.id })).takeLast(limit.coerceIn(1, MAX_TEXTS))
    }

    private fun queryMms(where: String, args: Array<String>, limit: Int): List<StoredText> {
        val rows = ArrayList<StoredText>()
        cr.query(
            Telephony.Mms.CONTENT_URI,
            arrayOf(
                Telephony.Mms._ID, Telephony.Mms.THREAD_ID, Telephony.Mms.DATE,
                Telephony.Mms.MESSAGE_BOX, Telephony.Mms.READ, Telephony.Mms.MESSAGE_TYPE,
                Telephony.Mms.DATE_SENT, Telephony.Mms.MESSAGE_SIZE,
            ),
            where, args,
            Telephony.Mms.DATE + " DESC, " + Telephony.Mms._ID + " DESC LIMIT " +
                limit.coerceIn(1, MAX_TEXTS),
        )?.use { c ->
            while (c.moveToNext()) {
                rows.add(StoredText(
                    id = c.getLong(0), threadId = c.getLong(1), address = "", body = "",
                    date = c.getLong(2) * 1000, type = Logic.smsTypeOfMmsBox(c.getInt(3)),
                    read = c.getInt(4) != 0, mms = true,
                    waiting = c.getInt(5) == MMS_NOTE,
                    // Like DATE, in seconds. An empty column reads as 0.
                    sentDate = c.getLong(6) * 1000, size = c.getLong(7)))
            }
        }
        // A picture text has no code in the store: only "no answer" is known,
        // from the send history. The other codes are not a plain text's.
        if (rows.any { it.type == Telephony.Sms.MESSAGE_TYPE_FAILED }) {
            val quiet = try {
                SendLog(context).mmsNoAnswer()
            } catch (e: Exception) {
                emptySet()
            }
            for (i in rows.indices) {
                if (rows[i].type == Telephony.Sms.MESSAGE_TYPE_FAILED && rows[i].id in quiet) {
                    rows[i] = rows[i].copy(error = Logic.NO_ANSWER)
                }
            }
        }
        // The parts of ALL these texts in one question, not one each.
        val words = HashMap<Long, StringBuilder>()
        val files = HashMap<Long, ArrayList<Part>>()
        val ids = rows.filter { !it.waiting }.map { it.id }
        for (chunk in ids.chunked(500)) {
            cr.query(Uri.parse("content://mms/part"),
                arrayOf(Telephony.Mms.Part._ID, Telephony.Mms.Part.CONTENT_TYPE,
                    Telephony.Mms.Part.TEXT, Telephony.Mms.Part.NAME,
                    Telephony.Mms.Part.CONTENT_LOCATION, Telephony.Mms.Part.MSG_ID),
                Telephony.Mms.Part.MSG_ID + " IN (" + chunk.joinToString(",") + ")", null,
                Telephony.Mms.Part.SEQ + " ASC, " + Telephony.Mms.Part._ID + " ASC")?.use { p ->
                while (p.moveToNext()) {
                    val mid = p.getLong(5)
                    val mime = (p.getString(1) ?: "").lowercase()
                    when {
                        mime == "text/plain" -> {
                            val t = p.getString(2) ?: ""
                            if (t.isNotEmpty()) {
                                val w = words.getOrPut(mid) { StringBuilder() }
                                if (w.isNotEmpty()) w.append('\n')
                                w.append(t)
                            }
                        }
                        // The layout sheet of the text. It is not content.
                        mime == "application/smil" -> {}
                        else -> files.getOrPut(mid) { ArrayList() }.add(Part(p.getLong(0), mime,
                            p.getString(3) ?: p.getString(4) ?: ""))
                    }
                }
            }
        }
        return rows.map { row ->
            // Only a text that came in has a sender to look up.
            val from = if (row.type == Telephony.Sms.MESSAGE_TYPE_INBOX || row.waiting)
                mmsSender(row.id) else ""
            if (row.waiting) return@map row.copy(address = from)
            row.copy(address = from, body = words[row.id]?.toString() ?: "",
                parts = files[row.id] ?: emptyList())
        }
    }

    /** Who sent a picture text. Empty for one that the user sent. */
    private fun mmsSender(id: Long): String = synchronized(senders) { senders.get(id) }
        ?: readMmsSender(id).also { synchronized(senders) { senders.put(id, it) } }

    private fun readMmsSender(id: Long): String =
        cr.query(Uri.parse("content://mms/$id/addr"),
            arrayOf(Telephony.Mms.Addr.ADDRESS),
            Telephony.Mms.Addr.TYPE + " = " + MMS_FROM, null, null)
            ?.use { c -> if (c.moveToFirst()) c.getString(0) else null }
            ?.takeIf { it.isNotBlank() && it != "insert-address-token" }
            ?: ""

    private fun query(where: String, args: Array<String>, limit: Int): List<StoredText> {
        val out = ArrayList<StoredText>()
        val n = limit.coerceIn(1, MAX_TEXTS)
        cr.query(
            Telephony.Sms.CONTENT_URI,
            arrayOf(
                Telephony.Sms._ID, Telephony.Sms.THREAD_ID, Telephony.Sms.ADDRESS,
                Telephony.Sms.BODY, Telephony.Sms.DATE, Telephony.Sms.TYPE,
                Telephony.Sms.READ, Telephony.Sms.STATUS, Telephony.Sms.ERROR_CODE,
                Telephony.Sms.DATE_SENT,
            ),
            where, args,
            Telephony.Sms.DATE + " DESC, " + Telephony.Sms._ID + " DESC LIMIT " + n,
        )?.use { c ->
            while (c.moveToNext()) {
                out.add(StoredText(
                    c.getLong(0), c.getLong(1), c.getString(2) ?: "", c.getString(3) ?: "",
                    c.getLong(4), c.getInt(5), c.getInt(6) != 0, status = c.getInt(7),
                    error = c.getInt(8), sentDate = c.getLong(9)))
            }
        }
        out.reverse()
        return out
    }

    /**
     * The chats, newest first, in the shape the Flutter side reads. [limit]:
     * only the newest that many, plus every pinned chat (so the first,
     * quick list already has the pins). Null: all of them.
     */
    fun threads(limit: Int? = null): List<Map<String, Any?>> {
        val unread = unreadCounts()
        val pinOrder = Pins(context).order()
        val contacts = Contacts(context)
        contacts.load()
        // One question for every number, not one for each person in each chat.
        val numbers = allAddresses()
        val groupNames = GroupNames(context).all()
        val out = ArrayList<Map<String, Any?>>()
        val uri = Telephony.Threads.CONTENT_URI.buildUpon()
            .appendQueryParameter("simple", "true").build()
        cr.query(
            uri,
            arrayOf(
                Telephony.Threads._ID, Telephony.Threads.DATE,
                Telephony.Threads.MESSAGE_COUNT, Telephony.Threads.RECIPIENT_IDS,
                Telephony.Threads.SNIPPET, Telephony.Threads.READ,
            ),
            null, null, Telephony.Threads.DATE + " DESC",
        )?.use { c ->
            var newest = 0
            while (c.moveToNext()) {
                if (c.getInt(2) <= 0) continue
                val id = c.getLong(0)
                val pinRank = pinOrder.indexOf(Logic.textKey(id))
                val pinned = pinRank >= 0
                // Walking the rows is cheap; the work for each row is not.
                if (limit != null && newest >= limit && !pinned) continue
                // The phone's own row of this chat can show a text in the trash.
                val isPartInTrash = trash.containsKey(id)
                val newestText = if (isPartInTrash) messages(id, 1).lastOrNull() else null
                if (isPartInTrash && newestText == null) continue
                newest++
                val date = newestText?.date ?: c.getLong(1)
                val addresses = others(Logic.recipientIds(c.getString(3)).mapNotNull { numbers[it] })
                // A picture text has no words in the thread table. Its words
                // are kept until the chat changes, so the list does not read
                // every picture chat again after each new text.
                val snippet = newestText?.preview()
                    ?: c.getString(4)?.takeIf { it.isNotBlank() }
                    ?: synchronized(snippets) { snippets[id]?.takeIf { it.first == date }?.second }
                    ?: (messages(id, 1).lastOrNull()?.preview() ?: "").also {
                        synchronized(snippets) { snippets[id] = date to it }
                    }
                out.add(mapOf(
                    "id" to id,
                    "date" to date,
                    "count" to c.getInt(2),
                    "addresses" to addresses,
                    "names" to addresses.map { contacts.nameFor(it) ?: it },
                    "groupName" to groupNames[id],
                    "snippet" to snippet,
                    "unread" to (unread[id] ?: 0),
                    "pinned" to pinned,
                    "pinRank" to pinRank,
                ))
            }
        }
        return out
    }

    /** Every chat with texts, newest first: its id and its unread count. */
    fun newestThreads(): List<Pair<Long, Int>> {
        val unread = unreadCounts()
        val out = ArrayList<Pair<Long, Int>>()
        val uri = Telephony.Threads.CONTENT_URI.buildUpon()
            .appendQueryParameter("simple", "true").build()
        val dates = HashMap<Long, Long>()
        cr.query(uri, arrayOf(Telephony.Threads._ID, Telephony.Threads.MESSAGE_COUNT,
            Telephony.Threads.DATE), null, null, null)?.use { c ->
            while (c.moveToNext()) {
                if (c.getInt(1) <= 0) continue
                val id = c.getLong(0)
                if (isAllInTrash(id)) continue
                dates[id] = c.getLong(2)
                out.add(id to (unread[id] ?: 0))
            }
        }
        // Here, not in the query: the phone ignores the sort order of a
        // "simple" thread query.
        return out.sortedWith(Logic.newestThreadFirst(dates))
    }

    private fun unreadCounts(): Map<Long, Int> {
        val counts = HashMap<Long, Int>()
        cr.query(Telephony.Sms.Inbox.CONTENT_URI,
            arrayOf(Telephony.Sms.THREAD_ID, Telephony.Sms._ID, Telephony.Sms.DATE),
            Telephony.Sms.READ + " = 0", null, null)?.use { c ->
            while (c.moveToNext()) {
                val id = c.getLong(0)
                if (isInTrash(id, c.getLong(1), c.getLong(2), isMms = false)) continue
                counts[id] = (counts[id] ?: 0) + 1
            }
        }
        cr.query(Telephony.Mms.Inbox.CONTENT_URI,
            arrayOf(Telephony.Mms.THREAD_ID, Telephony.Mms._ID, Telephony.Mms.DATE),
            Telephony.Mms.READ + " = 0", null, null)?.use { c ->
            while (c.moveToNext()) {
                val id = c.getLong(0)
                if (isInTrash(id, c.getLong(1), c.getLong(2) * 1000, isMms = true)) continue
                counts[id] = (counts[id] ?: 0) + 1
            }
        }
        return counts
    }

    /** The phone number behind one id of the thread table's recipient list. */
    private fun address(recipientId: Long): String? =
        cr.query(Uri.parse("content://mms-sms/canonical-address/$recipientId"),
            null, null, null, null)
            ?.use { c -> if (c.moveToFirst()) c.getString(0) else null }
            ?.takeIf { it.isNotBlank() }

    /** Every phone number the thread table's recipient lists point to, by id. */
    private fun allAddresses(): Map<Long, String> {
        val out = HashMap<Long, String>()
        cr.query(Uri.parse("content://mms-sms/canonical-addresses"),
            arrayOf("_id", "address"), null, null, null)?.use { c ->
            while (c.moveToNext()) {
                val a = c.getString(1)
                if (!a.isNullOrBlank()) out[c.getLong(0)] = a
            }
        }
        return out
    }

    companion object {
        /** A picture chat's last words, with the chat date they are for. */
        private val snippets = HashMap<Long, Pair<Long, String>>()

        /** The most texts one read gives. The same as _mostTexts in lib/chat_screen.dart. */
        private const val MAX_TEXTS = 20000

        /** Who sent each picture text. It never changes, so it is kept. */
        private val senders = android.util.LruCache<Long, String>(2000)

        /** A change anywhere in the text store is announced on this address. */
        val ALL: Uri = Uri.parse("content://mms-sms/")

        /** In the address table of a picture text: the sender. */
        private const val MMS_FROM = 137

        /** A note that a picture text is waiting, not the text itself. */
        private const val MMS_NOTE = 130
        /** A fetched picture text (m-retrieve-conf). */
        private const val MMS_RETRIEVED = 132

        fun toMap(t: StoredText): Map<String, Any?> = mapOf(
            "id" to t.id,
            "thread" to t.threadId,
            "address" to t.address,
            "body" to t.body,
            "code" to t.code(),
            "date" to t.date,
            "sentDate" to t.sentDate,
            "size" to t.size,
            "mine" to (t.type != Telephony.Sms.MESSAGE_TYPE_INBOX),
            "state" to when (t.type) {
                Telephony.Sms.MESSAGE_TYPE_FAILED -> "failed"
                Telephony.Sms.MESSAGE_TYPE_OUTBOX, Telephony.Sms.MESSAGE_TYPE_QUEUED -> "sending"
                else -> "done"
            },
            // Only a failed text has a reason.
            "error" to (if (t.type == Telephony.Sms.MESSAGE_TYPE_FAILED) t.error else 0),
            "read" to t.read,
            "mms" to t.mms,
            "waiting" to t.waiting,
            // 0 is "complete" in a delivery report; 32 and up is pending or failed.
            "delivered" to (t.status == Telephony.Sms.STATUS_COMPLETE &&
                t.type == Telephony.Sms.MESSAGE_TYPE_SENT),
            "parts" to t.parts.map { mapOf("id" to it.id, "mime" to it.mime, "name" to it.name) },
        )
    }
}
