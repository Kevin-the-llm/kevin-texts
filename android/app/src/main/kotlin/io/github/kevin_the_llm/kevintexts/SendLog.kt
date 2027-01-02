// The send history: each text that did not go out, why, and how the phone was
// at that moment. It is for finding bugs, and it tells the chat which
// picture texts got no answer. It stays on the phone (no
// backup) and is sent only with a debug log the person sends. It holds row ids,
// times and codes: no words, numbers, names or places.
package io.github.kevin_the_llm.kevintexts

import android.content.Context
import android.os.Build
import android.os.Process
import android.os.SystemClock
import android.provider.Telephony
import android.util.Log
import org.json.JSONObject
import java.io.File

class SendLog(context: Context) {
    private val app = context.applicationContext
    private val file = SendFile(File(app.filesDir, "send_log.txt"), MAX)

    /**
     * Write down one failed text. [id] is its row (0: it got none). A
     * problem here never stops the job that failed the text.
     *
     * [wrote]: for a text with no answer, found later at an app start, when
     * the person sent it. Such a line has "late": its time, up times and
     * state would be those of the app start, so it has no state.
     */
    fun add(mms: Boolean, id: Long, code: Int, wrote: Long? = null) {
        try {
            val at = System.currentTimeMillis()
            val phoneUpMs = SystemClock.elapsedRealtime()
            val appUpMs = phoneUpMs - Process.getStartElapsedRealtime()
            val map = HashMap<String, Any?>()
            map["at"] = at
            map["mms"] = mms
            map["id"] = id
            map["code"] = code
            map["app"] = SendState.appVersion(app)
            map["android"] = Build.VERSION.SDK_INT
            map["default"] = SendState.safe { Telephony.Sms.getDefaultSmsPackage(app) == app.packageName }
            // How long the app and the phone have been on, in seconds.
            map["appUp"] = appUpMs / 1000
            map["phoneUp"] = phoneUpMs / 1000
            if (wrote != null) {
                map["late"] = true
                map["wrote"] = wrote
            } else {
                val sim = TextStore(app).simOf(mms, id)
                val state = if (sim == null) SendState.now(app) else SendState.now(app, sim)
                map["state"] = JSONObject(state)
            }
            val kind = if (mms) "m" else "s"
            val key = "$kind:$id:$code"
            val saved = synchronized(LOCK) { file.add(key, at, JSONObject(map).toString()) }
            if (!saved) Log.w(Sender.TAG, "send history not saved")
        } catch (e: Exception) {
            Log.w(Sender.TAG, "send history not saved: " + e.javaClass.simpleName)
        }
    }

    /** All of it, oldest first, as plain maps. A damaged line is left out. */
    fun all(): List<Map<String, Any?>> {
        val lines = ArrayList<Map<String, Any?>>()
        for (entry in synchronized(LOCK) { file.read() }) {
            try {
                lines.add(plain(JSONObject(entry.json)) + ("times" to entry.times))
            } catch (problem: Exception) {
                Log.w(Sender.TAG, "send history line not read: " + problem.javaClass.simpleName)
            }
        }
        return lines
    }

    /** The rows of picture texts whose newest failure is "no answer". */
    fun mmsNoAnswer(): Set<Long> =
        SendFile.noAnswer(synchronized(LOCK) { file.read() })

    /** A JSON object as a plain map, for the method channel. */
    private fun plain(json: JSONObject): Map<String, Any?> {
        val map = HashMap<String, Any?>()
        for (name in json.keys()) {
            map[name] = plainValue(json.get(name))
        }
        return map
    }

    private fun plainValue(value: Any?): Any? {
        if (value == JSONObject.NULL) return null
        if (value is JSONObject) return plain(value)
        return value
    }

    companion object {
        private val LOCK = Any()
        private const val MAX = 200
    }
}
