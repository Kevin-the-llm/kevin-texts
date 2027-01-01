// Plays the sounds of picture texts, such as voice messages, inside the app:
// many phones have no other app that plays them. Also a voice message that is
// not sent yet.
package io.github.kevin_the_llm.kevintexts

import android.content.Context
import android.media.AudioAttributes
import android.media.AudioFocusRequest
import android.media.AudioManager
import android.media.MediaDataSource
import android.media.MediaPlayer
import android.net.Uri
import android.util.Log

/** Something to play. Two sounds with the same [key] are the same sound. */
class Sound(val key: String, val openIn: (MediaPlayer) -> Unit) {
    companion object {
        /** A sound of a picture text. */
        fun ofPart(context: Context, partId: Long) = Sound("part:$partId") { player ->
            player.setDataSource(context, Uri.parse("content://mms/part/$partId"))
        }

        /** A recording that waits in the text box. */
        fun ofUnsent(token: Int, bytes: ByteArray) = Sound("unsent:$token") { player ->
            player.setDataSource(BytesSource(bytes))
        }
    }
}

/** Lets the phone's player read a sound from memory. */
private class BytesSource(private val bytes: ByteArray) : MediaDataSource() {
    override fun getSize() = bytes.size.toLong()

    override fun readAt(position: Long, buffer: ByteArray, offset: Int, size: Int): Int {
        if (position >= bytes.size) return END
        val start = position.toInt()
        val count = minOf(size, bytes.size - start)
        bytes.copyInto(buffer, offset, start, start + count)
        return count
    }

    override fun close() {}

    private companion object {
        const val END = -1
    }
}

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
    private var loadedKey: String? = null

    /** Play the sound, or pause it when it plays. False if it can't be played. */
    fun toggle(sound: Sound): Boolean {
        if (player == null || loadedKey != sound.key) {
            stop()
            if (!load(sound)) return false
        } else if (player?.isPlaying == true) {
            pause()
            return true
        }
        if (audio.requestAudioFocus(focus) != AudioManager.AUDIOFOCUS_REQUEST_GRANTED) return false
        player?.start()
        return true
    }

    /** Where the sound is, or null when it is not loaded (never played, or ended). */
    fun state(key: String): Map<String, Any?>? {
        val current = player ?: return null
        if (loadedKey != key) return null
        return mapOf("playing" to current.isPlaying, "position" to current.currentPosition)
    }

    fun stop() {
        player?.release()
        player = null
        loadedKey = null
        audio.abandonAudioFocusRequest(focus)
    }

    private fun pause() {
        val current = player ?: return
        if (current.isPlaying) current.pause()
        audio.abandonAudioFocusRequest(focus)
    }

    private fun load(sound: Sound): Boolean {
        val next = MediaPlayer()
        try {
            next.setAudioAttributes(speech)
            sound.openIn(next)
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
        loadedKey = sound.key
        return true
    }
}
