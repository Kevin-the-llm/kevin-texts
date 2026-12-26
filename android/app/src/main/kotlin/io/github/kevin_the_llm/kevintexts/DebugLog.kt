// What goes into a debug log (lib/debug_log.dart writes it out): the app's
// histories, versions and the phone's state. No words, numbers or names.
package io.github.kevin_the_llm.kevintexts

import android.app.ActivityManager
import android.app.ApplicationExitInfo
import android.content.Context
import android.os.Build
import android.provider.Telephony
import androidx.annotation.RequiresApi

object DebugLog {
    private const val MAX_LINES = 50
    private const val MAX_STOPS = 10

    fun collect(app: Context): Map<String, Any?> = mapOf(
        "app" to SendState.appVersion(app),
        "android" to Build.VERSION.SDK_INT,
        "phone" to "${Build.MANUFACTURER} ${Build.MODEL}",
        "default" to SendState.safe { Telephony.Sms.getDefaultSmsPackage(app) == app.packageName },
        "state" to SendState.now(app),
        "errors" to ErrorLog(app).all().takeLast(MAX_LINES),
        "stops" to stops(app),
        "sends" to SendLog(app).all().takeLast(MAX_LINES),
        "spam" to SpamLog(app).all().takeLast(MAX_LINES),
    )

    /** The times Android ended the app because something went wrong, oldest first. */
    private fun stops(app: Context): List<Map<String, Any?>> {
        if (Build.VERSION.SDK_INT < 30) return emptyList()
        return try {
            recentStops(app)
        } catch (e: RuntimeException) {
            emptyList()
        }
    }

    @RequiresApi(30)
    private fun recentStops(app: Context): List<Map<String, Any?>> {
        val manager = app.getSystemService(ActivityManager::class.java)
        val stops = ArrayList<Map<String, Any?>>()
        for (exit in manager.getHistoricalProcessExitReasons(app.packageName, 0, 0)) {
            // Only the reason: Android's own description can quote an error.
            val why = stopWords(exit.reason) ?: continue
            stops.add(mapOf("at" to exit.timestamp, "why" to why))
        }
        // Android gives the newest first.
        return stops.take(MAX_STOPS).reversed()
    }

    /** Null for a normal end, such as the person closing the app. */
    @RequiresApi(30)
    private fun stopWords(reason: Int): String? = when (reason) {
        ApplicationExitInfo.REASON_CRASH -> "crash"
        ApplicationExitInfo.REASON_CRASH_NATIVE -> "crash in native code"
        ApplicationExitInfo.REASON_ANR -> "did not answer"
        ApplicationExitInfo.REASON_LOW_MEMORY -> "low memory"
        ApplicationExitInfo.REASON_INITIALIZATION_FAILURE -> "did not start"
        ApplicationExitInfo.REASON_EXCESSIVE_RESOURCE_USAGE -> "used too much"
        else -> null
    }
}
