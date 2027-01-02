package io.github.kevin_the_llm.kevintexts

import android.content.Context
import org.json.JSONArray
import org.json.JSONObject
import java.util.concurrent.CopyOnWriteArrayList

/** A text that waits on the phone until [sendAt] (in ms). */
data class ScheduledText(
    val id: Long,
    val threadId: Long,
    val addresses: List<String>,
    val body: String,
    val sendAt: Long,
    /** The type of each attachment. Its bytes are in a file of their own. */
    val attachmentTypes: List<String>,
    /**
     * A send was started and did not end well, or the app was stopped in the
     * middle of it. It never goes out again by itself: it could go out twice.
     */
    val mayHaveFailed: Boolean = false,
    /** The SIM the chat used when the text was scheduled (see [Sims.ofChat]). */
    val simId: Int = Sims.PHONE_CHOICE,
)

/**
 * The texts that wait for their time, sealed on this phone (see [SealedFile]).
 * Change them on Work.thread only, so two changes never mix.
 */
class ScheduledTexts(context: Context) {
    private val app = context.applicationContext
    private val file = SealedFile(app, "scheduled")

    /** All of them, the next one first. */
    fun all(): List<ScheduledText> {
        val bytes = file.read() ?: return emptyList()
        val saved = JSONArray(String(bytes, Charsets.UTF_8))
        val texts = ArrayList<ScheduledText>()
        for (i in 0 until saved.length()) texts.add(fromJson(saved.getJSONObject(i)))
        return texts.sortedBy { it.sendAt }
    }

    fun find(id: Long): ScheduledText? = all().firstOrNull { it.id == id }

    fun add(
        threadId: Long,
        addresses: List<String>,
        body: String,
        attachments: List<Attachment>,
        sendAt: Long,
        simId: Int,
    ) {
        // Saving now would write over the texts that are in it.
        if (file.isUnreadable()) throw IllegalStateException("scheduled texts can't be read")
        val before = all()
        // Never an old number again: a screen could still show the old text.
        val newestId = before.maxOfOrNull { it.id } ?: 0
        val id = maxOf(System.currentTimeMillis(), newestId + 1)
        attachments.forEachIndexed { i, attachment -> attachmentFile(id, i).write(attachment.bytes) }
        val types = attachments.map { it.mimeType }
        save(before + ScheduledText(id, threadId, addresses, body, sendAt, types, simId = simId))
    }

    /** Put [changed] in the place of the text with the same id. */
    fun replace(changed: ScheduledText) {
        save(all().map { if (it.id == changed.id) changed else it })
    }

    /** False: it was not there any more. */
    fun remove(id: Long): Boolean {
        val before = all()
        val text = before.firstOrNull { it.id == id } ?: return false
        save(before - text)
        for (i in text.attachmentTypes.indices) attachmentFile(id, i).write(null)
        return true
    }

    /** The chat is deleted: nothing may go out to it later. */
    fun removeThread(threadId: Long) {
        for (text in all()) {
            if (threadOf(text) == threadId) remove(text.id)
        }
    }

    /**
     * The chat of [text] now. Android can drop a chat that has no texts yet,
     * and the next chat with the same people then gets another id.
     */
    fun threadOf(text: ScheduledText): Long {
        val store = TextStore(app)
        val people = text.addresses.toSet()
        val isSameChat = store.recipients(text.threadId).toSet() == people
        return if (isSameChat) text.threadId else store.threadIdFor(people)
    }

    /** The pictures, the video or the voice message of [text]. Null if one of them can't be read. */
    fun attachments(text: ScheduledText): List<Attachment>? {
        val attachments = ArrayList<Attachment>()
        text.attachmentTypes.forEachIndexed { i, type ->
            val bytes = attachmentFile(text.id, i).read() ?: return null
            attachments.add(Attachment(bytes, type))
        }
        return attachments
    }

    private fun attachmentFile(id: Long, index: Int) = SealedFile(app, "scheduled-$id-$index")

    private fun save(texts: List<ScheduledText>) {
        val saved = JSONArray()
        for (text in texts) saved.put(toJson(text))
        file.write(if (texts.isEmpty()) null else saved.toString().toByteArray(Charsets.UTF_8))
        for (watcher in watchers) watcher.run()
    }

    private fun toJson(text: ScheduledText) = JSONObject()
        .put("id", text.id)
        .put("thread", text.threadId)
        .put("addresses", JSONArray(text.addresses))
        .put("body", text.body)
        .put("sendAt", text.sendAt)
        .put("types", JSONArray(text.attachmentTypes))
        .put("mayHaveFailed", text.mayHaveFailed)
        .put("sim", text.simId)

    private fun fromJson(json: JSONObject): ScheduledText {
        val addresses = json.getJSONArray("addresses")
        return ScheduledText(
            id = json.getLong("id"),
            threadId = json.getLong("thread"),
            addresses = List(addresses.length()) { addresses.getString(it) },
            body = json.getString("body"),
            sendAt = json.getLong("sendAt"),
            attachmentTypes = typesFrom(json),
            mayHaveFailed = json.getBoolean("mayHaveFailed"),
            // Not there in a text that an older version saved.
            simId = json.optInt("sim", Sims.PHONE_CHOICE),
        )
    }

    private fun typesFrom(json: JSONObject): List<String> {
        val types = json.optJSONArray("types")
        if (types != null) return List(types.length()) { types.getString(it) }
        // Saved by version 0.14.0, which only knew pictures and videos.
        val videos = json.getJSONArray("videos")
        return List(videos.length()) { i ->
            if (videos.getBoolean(i)) Attachment.VIDEO else Attachment.PICTURE
        }
    }

    companion object {
        /** Run after each change, so the open screens read the texts again. */
        val watchers = CopyOnWriteArrayList<Runnable>()
    }
}
