package io.github.kevin_the_llm.kevintexts

import android.content.Context
import android.util.Log
import org.json.JSONObject

/**
 * The words typed in a chat and not sent yet, by chat: "t:<thread id>" for a
 * text chat, "s:<chat id>" for a secure chat. One sealed file (see
 * [SealedFile]), because the words can be from a private chat.
 */
class Drafts(context: Context) {
    private val file = SealedFile(context, "drafts")

    fun of(chatKey: String): String? = synchronized(lock) {
        read().optString(chatKey).ifEmpty { null }
    }

    /** Keep [words] for a chat; null forgets them. */
    fun set(chatKey: String, words: String?) {
        synchronized(lock) {
            val drafts = read()
            if (words == null) drafts.remove(chatKey) else drafts.put(chatKey, words)
            write(drafts)
        }
    }

    /** The chat is gone, so its words go too. */
    fun forget(chatKey: String) = cleanUp { set(chatKey, null) }

    /** The person signed out of secure chat: nothing of it stays here. */
    fun forgetSecure() = cleanUp {
        synchronized(lock) {
            val drafts = read()
            for (chatKey in drafts.keys().asSequence().toList()) {
                if (chatKey.startsWith("s:")) drafts.remove(chatKey)
            }
            write(drafts)
        }
    }

    /**
     * The callers save messages or delete a chat. A full disk or a key store
     * problem here must not stop them halfway.
     */
    private fun cleanUp(job: () -> Unit) {
        try {
            job()
        } catch (e: Exception) {
            Log.w(Sender.TAG, "unsent words not cleared: " + e.javaClass.simpleName)
        }
    }

    private fun read(): JSONObject {
        val bytes = file.read() ?: return JSONObject()
        return try { JSONObject(String(bytes, Charsets.UTF_8)) } catch (e: Exception) { JSONObject() }
    }

    private fun write(drafts: JSONObject) {
        val empty = drafts.length() == 0
        file.write(if (empty) null else drafts.toString().toByteArray(Charsets.UTF_8))
    }

    companion object {
        /** The chat screens and secure chat's sign-out can change the file at once. */
        private val lock = Any()
    }
}
