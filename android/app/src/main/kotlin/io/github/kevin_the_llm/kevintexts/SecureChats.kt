package io.github.kevin_the_llm.kevintexts

import android.content.Context
import org.json.JSONArray
import org.json.JSONObject

/** One message of a secure chat, as this phone keeps it. */
class StoredMessage(
    val id: String,
    val sender: String,
    val body: String,
    val date: Long,
    val mine: Boolean,
    /** "sending" (still on this phone), "failed" or "done". */
    var state: String,
)

/** A secure chat's messages and unread count on this phone. */
class StoredChat(val id: String) {
    val messages = ArrayList<StoredMessage>()
    var unread = 0
}

/**
 * The messages of every secure chat, kept on this phone only. MLS does not
 * keep history anywhere else: the relay forgets a message once this phone
 * has it. Saved in one sealed file (see [SealedFile]), and people's names,
 * by account, in another.
 */
class SecureChats(context: Context) {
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
        chats.remove(chatId)
    }

    /** Add a message. False if a message with that id is already here. */
    @Synchronized
    fun add(chatId: String, message: StoredMessage, countUnread: Boolean): Boolean {
        val chat = chat(chatId)
        for (existing in chat.messages) {
            if (existing.id == message.id) return false
        }
        chat.messages.add(message)
        while (chat.messages.size > MAX_MESSAGES_PER_CHAT) chat.messages.removeAt(0)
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
                messages.removeAt(index)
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
                messages.put(JSONObject()
                    .put("id", message.id)
                    .put("sender", message.sender)
                    .put("body", message.body)
                    .put("date", message.date)
                    .put("mine", message.mine)
                    .put("state", message.state))
            }
            all.put(JSONObject().put("id", chat.id).put("unread", chat.unread).put("messages", messages))
        }
        file.write(all.toString().toByteArray(Charsets.UTF_8))
        saveNames()
    }

    @Synchronized
    fun wipe() {
        chats.clear()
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
                ))
            }
            chats[chat.id] = chat
        }
    }

    companion object {
        private const val MAX_MESSAGES_PER_CHAT = 2000
        private const val MAX_UNREAD = 999
    }
}
