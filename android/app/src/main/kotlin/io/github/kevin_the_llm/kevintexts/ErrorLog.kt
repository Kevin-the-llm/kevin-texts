// The error history: each error the app caught, on the screens or behind
// them. It stays on the phone (no backup) and is sent only with a debug log
// the person sends. An error's own message is never kept: it can quote a text.
package io.github.kevin_the_llm.kevintexts

import android.content.Context
import android.util.Log
import org.json.JSONArray
import org.json.JSONObject
import java.io.File

class ErrorLog(context: Context) {
    private val app = context.applicationContext
    private val file = SendFile(File(app.filesDir, "error_log.txt"), MAX)

    /** Write down [error] from the phone side. [where]: fixed words for what failed. */
    fun add(where: String, error: Throwable) =
        add(where, error.javaClass.simpleName, codePlaces(error))

    /**
     * Write down one error by its [type] and [places] in the code. A problem
     * here never stops the job that had the error.
     */
    fun add(where: String, type: String, places: List<String> = emptyList()) {
        try {
            val at = System.currentTimeMillis()
            val cleanWhere = Logic.spamLogWords(where)
            val cleanType = Logic.spamLogWords(type)
            val shortPlaces = places.take(MAX_PLACES).map { it.take(MAX_PLACE_LENGTH) }
            val json = JSONObject()
                .put("at", at)
                .put("where", cleanWhere)
                .put("type", cleanType)
                .put("places", JSONArray(shortPlaces))
            // The same error again within minutes is one line with a count.
            val key = "x:$cleanWhere:$cleanType".replace(' ', '_')
            val saved = synchronized(LOCK) { file.add(key, at, json.toString()) }
            if (!saved) Log.w(Sender.TAG, "error history not saved")
        } catch (e: Exception) {
            Log.w(Sender.TAG, "error history not saved: " + e.javaClass.simpleName)
        }
    }

    /** All of it, oldest first. A damaged line is left out. */
    fun all(): List<Map<String, Any?>> {
        val lines = ArrayList<Map<String, Any?>>()
        for (entry in synchronized(LOCK) { file.read() }) {
            try {
                val json = JSONObject(entry.json)
                val places = json.getJSONArray("places")
                lines.add(mapOf(
                    "at" to json.getLong("at"),
                    "where" to json.getString("where"),
                    "type" to json.getString("type"),
                    "places" to List(places.length()) { places.getString(it) },
                    "times" to entry.times,
                ))
            } catch (problem: Exception) {
                Log.w(Sender.TAG, "error history line not read: " + problem.javaClass.simpleName)
            }
        }
        return lines
    }

    companion object {
        private val LOCK = Any()
        private const val MAX = 50
        private const val MAX_PLACES = 8
        private const val MAX_PLACE_LENGTH = 200

        /** Where in the code [error] came from: class, method and line, no message. */
        fun codePlaces(error: Throwable): List<String> =
            error.stackTrace.take(MAX_PLACES).map { "${it.className}.${it.methodName}:${it.lineNumber}" }
    }
}
