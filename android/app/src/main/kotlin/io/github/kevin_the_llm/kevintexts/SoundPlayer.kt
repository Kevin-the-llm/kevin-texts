// Plays the sounds of picture texts, such as voice messages, inside the app:
// many phones have no other app that plays them.
package io.github.kevin_the_llm.kevintexts

import android.content.Context
import android.media.AudioAttributes
import android.media.AudioFocusRequest
import android.media.AudioManager
import android.media.MediaPlayer
import android.net.Uri
import android.util.Log

/** One sound at a time. Call it only on Work.read, so its steps never mix. */
class SoundPlayer(private val context: Context) {
    private val audio = context.getSystemService(AudioManager::class.java)
    private val speech = AudioAttributes.Builder()
        .setUsage(AudioAttributes.USAGE_MEDIA)
        .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH)
        .build()

    /** Other sound, such as music, waits while ours plays. */
    private val focus = AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN_TRANSIENT)
        .setAudioAttributes(speech)
        .setOnAudioFocusChangeListener { change ->
            val lost = change == AudioManager.AUDIOFOCUS_LOSS ||
                change == AudioManager.AUDIOFOCUS_LOSS_TRANSIENT
            if (lost) Work.read.execute { pause() }
        }
        .build()

    private var player: MediaPlayer? = null
    private var loadedPart = -1L

    /** Play the sound, or pause it when it plays. False if it can't be played. */
    fun toggle(partId: Long): Boolean {
        if (player == null || loadedPart != partId) {
            stop()
            if (!load(partId)) return false
        } else if (player?.isPlaying == true) {
            pause()
            return true
        }
        if (audio.requestAudioFocus(focus) != AudioManager.AUDIOFOCUS_REQUEST_GRANTED) return false
        player?.start()
        return true
    }

    /** Where the sound is, or null when it is not loaded (never played, or ended). */
    fun state(partId: Long): Map<String, Any?>? {
        val current = player ?: return null
        if (loadedPart != partId) return null
        return mapOf("playing" to current.isPlaying, "position" to current.currentPosition)
    }

    fun stop() {
        player?.release()
        player = null
        loadedPart = -1L
        audio.abandonAudioFocusRequest(focus)
    }

    private fun pause() {
        val current = player ?: return
        if (current.isPlaying) current.pause()
        audio.abandonAudioFocusRequest(focus)
    }

    private fun load(partId: Long): Boolean {
        val next = MediaPlayer()
        try {
            next.setAudioAttributes(speech)
            next.setDataSource(context, Uri.parse("content://mms/part/$partId"))
            next.prepare()
        } catch (e: Exception) {
            Log.w(Sender.TAG, "a sound can't be played: " + e.javaClass.simpleName)
            next.release()
            return false
        }
        // Android also calls this after an error in the middle of a sound.
        next.setOnCompletionListener { ended ->
            Work.read.execute { if (ended === player) stop() }
        }
        player = next
        loadedPart = partId
        return true
    }
}
