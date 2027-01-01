// Records a voice message with the phone's microphone.
package io.github.kevin_the_llm.kevintexts

import android.content.Context
import android.media.AudioAttributes
import android.media.AudioFocusRequest
import android.media.AudioManager
import android.media.MediaRecorder
import android.os.Build
import android.os.SystemClock
import android.util.Log
import java.io.File

/** A recording that is ready to send. */
class Recording(val bytes: ByteArray, val lengthMs: Long)

/** One recording at a time. Call it only on Work.read, so its steps never mix. */
class VoiceRecorder(private val context: Context) {
    private val audio = context.getSystemService(AudioManager::class.java)

    /** Other sound, such as music, waits: it would be in the recording. */
    private val focus = AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN_TRANSIENT_EXCLUSIVE)
        .setAudioAttributes(AudioAttributes.Builder()
            .setUsage(AudioAttributes.USAGE_MEDIA)
            .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH)
            .build())
        .build()

    private val file = File(context.cacheDir, "voice_recording.amr")
    private var recorder: MediaRecorder? = null
    private var startedAt = 0L

    /** False if the microphone can't be used now, for example during a call. */
    fun start(maxBytes: Int): Boolean {
        cancel()
        if (audio.requestAudioFocus(focus) != AudioManager.AUDIOFOCUS_REQUEST_GRANTED) return false
        val next = newRecorder()
        recorder = next
        try {
            next.setAudioSource(MediaRecorder.AudioSource.MIC)
            next.setOutputFormat(MediaRecorder.OutputFormat.AMR_NB)
            next.setAudioEncoder(MediaRecorder.AudioEncoder.AMR_NB)
            next.setAudioEncodingBitRate(Logic.VOICE_BITRATE)
            next.setMaxFileSize(maxBytes.toLong())
            next.setOutputFile(file.path)
            next.prepare()
            next.start()
        } catch (e: Exception) {
            Log.w(Sender.TAG, "no recording: " + e.javaClass.simpleName)
            ErrorLog(context).add("a voice message was not recorded", e)
            cancel()
            return false
        }
        startedAt = SystemClock.elapsedRealtime()
        return true
    }

    /** Stop, and give the recording. Null if nothing was recorded. */
    fun finish(): Recording? {
        val current = recorder ?: return null
        val lengthMs = SystemClock.elapsedRealtime() - startedAt
        try {
            current.stop()
            val bytes = file.readBytes()
            return if (bytes.isEmpty()) null else Recording(bytes, lengthMs)
        } catch (e: RuntimeException) {
            // Android throws this when it was stopped before any sound came in.
            return null
        } finally {
            cancel()
        }
    }

    /** Stop, and keep nothing. */
    fun cancel() {
        recorder?.release()
        recorder = null
        file.delete()
        audio.abandonAudioFocusRequest(focus)
    }

    @Suppress("DEPRECATION")
    private fun newRecorder(): MediaRecorder =
        if (Build.VERSION.SDK_INT >= 31) MediaRecorder(context) else MediaRecorder()
}
