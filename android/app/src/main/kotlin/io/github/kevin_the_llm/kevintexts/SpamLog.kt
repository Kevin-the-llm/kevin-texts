// The spam history: each change of a chat's spam mark or archive place, who
// made it, and any error a spam check swallowed. It is for finding bugs,
// to find why a spam chat left the archive. It stays on the phone (no
// backup), is sent only with a debug log the person sends, and holds chat ids, times and short fixed words: no texts or numbers.
package io.github.kevin_the_llm.kevintexts

import android.content.Context
import android.util.Log
import org.json.JSONObject
import java.io.File

class SpamLog(context: Context) {
    private val app = context.applicationContext
    private val file = SendFile(File(app.filesDir, "spam_log.txt"), MAX)

    /**
     * Write down one event of chat [threadId]. A problem here never stops
     * the change that is written down.
     */
    fun add(threadId: Long, event: String) {
        try {
            val at = System.currentTimeMillis()
            val clean = Logic.spamLogWords(event)
            val map = mapOf("at" to at, "thread" to threadId, "event" to clean)
            // The same event again within minutes is one line with a count.
            val key = "e:$threadId:" + clean.replace(' ', '_')
            val saved = synchronized(LOCK) { file.add(key, at, JSONObject(map).toString()) }
            if (!saved) Log.w(Sender.TAG, "spam history not saved")
        } catch (e: Exception) {
            Log.w(Sender.TAG, "spam history not saved: " + e.javaClass.simpleName)
        }
    }

    /** All of it, oldest first. A damaged line is left out. */
    fun all(): List<Map<String, Any?>> {
        val lines = ArrayList<Map<String, Any?>>()
        for (entry in synchronized(LOCK) { file.read() }) {
            try {
                val json = JSONObject(entry.json)
                lines.add(mapOf(
                    "at" to json.optLong("at"),
                    "thread" to json.optLong("thread"),
                    "event" to json.optString("event"),
                    "times" to entry.times,
                ))
            } catch (problem: Exception) {
                Log.w(Sender.TAG, "spam history line not read: " + problem.javaClass.simpleName)
            }
        }
        return lines
    }

    companion object {
        private val LOCK = Any()
        private const val MAX = 200
    }
}
