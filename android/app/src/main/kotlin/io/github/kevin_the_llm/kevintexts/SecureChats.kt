package io.github.kevin_the_llm.kevintexts

import android.content.Context
import android.util.Base64
import org.json.JSONArray
import org.json.JSONObject
import java.util.UUID

/** Where a picture waits at the relay, and what opens it. */
class PictureOnRelay(val id: String, val key: ByteArray, val hash: ByteArray) {
    fun toJson(): JSONObject = JSONObject()
        .put("id", id)
        .put("key", Base64.encodeToString(key, Base64.NO_WRAP))
        .put("hash", Base64.encodeToString(hash, Base64.NO_WRAP))

    companion object {
        /** Null when the JSON, which another phone wrote, is not one of these. */
        fun fromJson(json: JSONObject?): PictureOnRelay? {
            if (json == null) return null
            return try {
                PictureOnRelay(
                    id = json.getString("id"),
                    key = Base64.decode(json.getString("key"), Base64.DEFAULT),
                    hash = Base64.decode(json.getString("hash"), Base64.DEFAULT),
                )
            } catch (e: Exception) {
                null
            }
        }
    }
}

/** The picture of a message. The picture itself is in a sealed file of its own, [fileName]. */
class StoredPicture(
    val fileName: String,
    /** "here" (on this phone), "waiting" (still at the relay) or "gone" (it can't be fetched). */
    var state: String,
    /** Set while this phone still has to fetch it, or has left it there but not sent the message. */
    var onRelay: PictureOnRelay? = null,
)

/** One message of a secure chat, as this phone keeps it. */
class StoredMessage(
    val id: String,
    val sender: String,
    val body: String,
    val date: Long,
    val mine: Boolean,
    /** "sending" (still on this phone), "failed" or "done". */
    var state: String,
    /** With a picture, [body] holds the words under it, and can be empty. */
    val picture: StoredPicture? = null,
)

/** A secure chat's messages and unread count on this phone. */
class StoredChat(val id: String) {
    val messages = ArrayList<StoredMessage>()
    var unread = 0
}

/**
 * The messages of every secure chat, kept on this phone only. MLS does not
 * keep history anywhere else: the relay forgets a message once this phone
 * has it. Saved in one sealed file (see [SealedFile]), people's names, by
 * account, in another, and each picture in one of its own.
 */
class SecureChats(private val context: Context) {
    private val file = SealedFile(context, "chats")
    private val namesFile = SealedFile(context, "names")
    private val chats = LinkedHashMap<String, StoredChat>()
    private val names = HashMap<String, String>()

    init {
        load()
        loadNames()
    }

    /** The name the relay gave for [account], or null if this phone never learned it. */
    @Synchronized
    fun nameOf(account: String): String? = names[account]

    @Synchronized
    fun rememberName(account: String, name: String) {
        names[account] = name
    }

    /** A chat's record, made if this phone has none yet. */
    @Synchronized
    fun chat(chatId: String): StoredChat = chats.getOrPut(chatId) { StoredChat(chatId) }

    @Synchronized
    fun forget(chatId: String) {
        val forgotten = chats.remove(chatId) ?: return
        for (message in forgotten.messages) deletePicture(message)
    }

    fun newPictureName(): String = PICTURE_PREFIX + UUID.randomUUID()

    fun writePicture(fileName: String, picture: ByteArray) {
        SealedFile(context, fileName).write(picture)
    }

    /** The picture of a message, or null when it is not on this phone. */
    fun readPicture(chatId: String, messageId: String): ByteArray? {
        val picture = messages(chatId).firstOrNull { it.id == messageId }?.picture ?: return null
        return SealedFile(context, picture.fileName).read()
    }

    /** Every (chat id, message) whose picture is still at the relay, oldest first. */
    @Synchronized
    fun picturesToFetch(): List<Pair<String, StoredMessage>> {
        val waiting = ArrayList<Pair<String, StoredMessage>>()
        for (chat in chats.values) {
            for (message in chat.messages) {
                if (message.picture?.state == "waiting") waiting.add(Pair(chat.id, message))
            }
        }
        return waiting
    }

    @Synchronized
    fun has(chatId: String, messageId: String): Boolean =
        chats[chatId]?.messages?.any { it.id == messageId } ?: false

    @Synchronized
    fun setPicture(picture: StoredPicture, state: String, onRelay: PictureOnRelay?) {
        picture.state = state
        picture.onRelay = onRelay
    }

    private fun deletePicture(message: StoredMessage) {
        val picture = message.picture ?: return
        SealedFile(context, picture.fileName).write(null)
    }

    /** Delete picture files that no message has, such as after a stop in the middle of a save. */
    private fun deleteStrayPictures() {
        val used = HashSet<String>()
        for (chat in chats.values) {
            for (message in chat.messages) {
                if (message.picture != null) used.add(message.picture.fileName)
            }
        }
        for (fileName in SealedFile.names(context, PICTURE_PREFIX)) {
            if (fileName !in used) SealedFile(context, fileName).write(null)
        }
    }

    /** Add a message. False if a message with that id is already here. */
    @Synchronized
    fun add(chatId: String, message: StoredMessage, countUnread: Boolean): Boolean {
        val chat = chat(chatId)
        for (existing in chat.messages) {
            if (existing.id == message.id) return false
        }
        chat.messages.add(message)
        while (chat.messages.size > MAX_MESSAGES_PER_CHAT) deletePicture(chat.messages.removeAt(0))
        if (countUnread) chat.unread = (chat.unread + 1).coerceAtMost(MAX_UNREAD)
        return true
    }

    /** Copies of a chat's messages, oldest first. */
    @Synchronized
    fun messages(chatId: String): List<StoredMessage> = ArrayList(chat(chatId).messages)

    @Synchronized
    fun unread(chatId: String): Int = chat(chatId).unread

    @Synchronized
    fun markRead(chatId: String) {
        chat(chatId).unread = 0
    }

    /** Show the chat as unread again. One that is unread keeps its count. */
    @Synchronized
    fun markUnread(chatId: String) {
        val chat = chat(chatId)
        if (chat.unread == 0) chat.unread = 1
    }

    @Synchronized
    fun setState(chatId: String, messageId: String, state: String) {
        for (message in chat(chatId).messages) {
            if (message.id == messageId) message.state = state
        }
    }

    /** Take back a message that has not gone out. False if it already went. */
    @Synchronized
    fun cancel(chatId: String, messageId: String): Boolean {
        val messages = chat(chatId).messages
        for (index in messages.indices) {
            val message = messages[index]
            if (message.id == messageId && message.state != "done") {
                deletePicture(messages.removeAt(index))
                return true
            }
        }
        return false
    }

    /** Every (chat id, message) still waiting to go out, oldest first. */
    @Synchronized
    fun waitingToSend(): List<Pair<String, StoredMessage>> {
        val waiting = ArrayList<Pair<String, StoredMessage>>()
        for (chat in chats.values) {
            for (message in chat.messages) {
                if (message.mine && message.state == "sending") waiting.add(Pair(chat.id, message))
            }
        }
        return waiting
    }

    @Synchronized
    fun save() {
        val all = JSONArray()
        for (chat in chats.values) {
            val messages = JSONArray()
            for (message in chat.messages) {
                val saved = JSONObject()
                    .put("id", message.id)
                    .put("sender", message.sender)
                    .put("body", message.body)
                    .put("date", message.date)
                    .put("mine", message.mine)
                    .put("state", message.state)
                if (message.picture != null) saved.put("picture", pictureToJson(message.picture))
                messages.put(saved)
            }
            all.put(JSONObject().put("id", chat.id).put("unread", chat.unread).put("messages", messages))
        }
        file.write(all.toString().toByteArray(Charsets.UTF_8))
        saveNames()
    }

    private fun pictureToJson(picture: StoredPicture): JSONObject {
        val saved = JSONObject().put("file", picture.fileName).put("state", picture.state)
        picture.onRelay?.let { saved.put("onRelay", it.toJson()) }
        return saved
    }

    private fun pictureFromJson(saved: JSONObject?): StoredPicture? {
        if (saved == null) return null
        return StoredPicture(
            fileName = saved.getString("file"),
            state = saved.getString("state"),
            onRelay = PictureOnRelay.fromJson(saved.optJSONObject("onRelay")),
        )
    }

    @Synchronized
    fun wipe() {
        chats.clear()
        deleteStrayPictures()
        names.clear()
        file.write(null)
        namesFile.write(null)
    }

    private fun saveNames() {
        val saved = JSONObject()
        for ((account, name) in names) saved.put(account, name)
        namesFile.write(saved.toString().toByteArray(Charsets.UTF_8))
    }

    private fun loadNames() {
        val bytes = namesFile.read() ?: return
        val saved = try { JSONObject(String(bytes, Charsets.UTF_8)) } catch (e: Exception) { return }
        for (account in saved.keys()) {
            names[account] = saved.getString(account)
        }
    }

    private fun load() {
        val bytes = file.read() ?: return
        val all = try { JSONArray(String(bytes, Charsets.UTF_8)) } catch (e: Exception) { return }
        for (chatIndex in 0 until all.length()) {
            val saved = all.getJSONObject(chatIndex)
            val chat = StoredChat(saved.getString("id"))
            chat.unread = saved.optInt("unread")
            val messages = saved.getJSONArray("messages")
            for (messageIndex in 0 until messages.length()) {
                val message = messages.getJSONObject(messageIndex)
                chat.messages.add(StoredMessage(
                    id = message.getString("id"),
                    sender = message.getString("sender"),
                    body = message.getString("body"),
                    date = message.getLong("date"),
                    mine = message.getBoolean("mine"),
                    state = message.getString("state"),
                    picture = pictureFromJson(message.optJSONObject("picture")),
                ))
            }
            chats[chat.id] = chat
        }
        deleteStrayPictures()
    }

    companion object {
        private const val MAX_MESSAGES_PER_CHAT = 2000
        private const val MAX_UNREAD = 999
        private const val PICTURE_PREFIX = "picture-"
    }
}
