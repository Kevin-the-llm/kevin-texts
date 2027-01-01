// Videos for picture texts: make one small enough to send (media3
// Transformer, on the phone), a little picture of it for the screen, and a
// copy that the phone's video player may open. Nothing goes to a server here.
package io.github.kevin_the_llm.kevintexts

import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.media.MediaCodecInfo
import android.media.MediaMetadataRetriever
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.util.Log
import androidx.core.content.FileProvider
import androidx.media3.common.MediaItem
import androidx.media3.common.MimeTypes
import androidx.media3.effect.Presentation
import androidx.media3.transformer.AudioEncoderSettings
import androidx.media3.transformer.Composition
import androidx.media3.transformer.DefaultEncoderFactory
import androidx.media3.transformer.EditedMediaItem
import androidx.media3.transformer.Effects
import androidx.media3.transformer.ExportException
import androidx.media3.transformer.ExportResult
import androidx.media3.transformer.Transformer
import androidx.media3.transformer.VideoEncoderSettings
import java.io.ByteArrayOutputStream
import java.io.File
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit

/**
 * A video made ready to send, or why not. [tooLong]: it can't fit; then
 * [longestSeconds] is about the longest that fits, or 0 when its length
 * fits but the encoder could not get it small enough.
 */
class ShrunkVideo(val bytes: ByteArray?, val tooLong: Boolean, val longestSeconds: Int)

/** One encode: the file, or none; [timedOut] when it ran out of time. */
class Encoded(val bytes: ByteArray?, val timedOut: Boolean)

/** A video kept under [token] with its [small] picture, or why it can't go. */
class PreparedVideo(val token: Int?, val small: ByteArray?, val tooLong: Boolean, val longestSeconds: Int)

class Videos(private val context: Context) {
    private val main = Handler(Looper.getMainLooper())

    /** How long the video at [uri] is, in milliseconds. Null if it can't be read. */
    fun durationMs(uri: Uri): Long? = withRetriever(uri) {
        it.extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION)?.toLongOrNull()
    }

    /** A JPEG of the video's first frame, its long side near [side]. */
    fun thumbnail(uri: Uri, side: Int): ByteArray? = withRetriever(uri) { retriever ->
        val frame = retriever.getFrameAtTime(0) ?: return@withRetriever null
        try {
            val (w, h) = Logic.fitInside(frame.width, frame.height, side)
            val small = Bitmap.createScaledBitmap(frame, w, h, true)
            val out = ByteArrayOutputStream()
            small.compress(Bitmap.CompressFormat.JPEG, 80, out)
            if (small !== frame) small.recycle()
            out.toByteArray()
        } finally {
            frame.recycle()
        }
    }

    /**
     * Make the video at [uri] fit in [budgetBytes]. Slow (it encodes the
     * whole video): call it on a background thread, never the main one.
     */
    fun shrink(uri: Uri, budgetBytes: Int): ShrunkVideo {
        val duration = durationMs(uri) ?: return ShrunkVideo(null, false, 0)
        val longest = Logic.longestVideoSeconds(budgetBytes)
        val first = Logic.videoPlan(duration, budgetBytes) ?: return ShrunkVideo(null, true, longest)
        // Never bigger than the video itself: a small video stays small.
        var plan = first.copy(height = minOf(first.height, sourceShortSide(uri) ?: first.height))
        var previousBytes = 0
        // One limit for all the tries together: the person waits for them all.
        val deadline = System.currentTimeMillis() + TOTAL_LIMIT_MS
        repeat(MAX_TRIES) {
            val left = deadline - System.currentTimeMillis()
            if (left < MIN_TRY_MS) return ShrunkVideo(null, true, 0)
            val tried = encode(uri, plan, left)
            // Out of time: the same as too big, not "can't be read".
            if (tried.timedOut) return ShrunkVideo(null, true, 0)
            val bytes = tried.bytes ?: return ShrunkVideo(null, false, longest)
            // Sizes and rates only: enough to see how far an encoder misses.
            Log.i(Sender.TAG, "video try: ${bytes.size} of $budgetBytes bytes at ${plan.videoBitrate} bit/s, ${plan.height}p")
            if (bytes.size <= budgetBytes) return ShrunkVideo(bytes, false, longest)
            // The encoder missed the asked rate: ask less, by as much as it missed.
            // 0 seconds: its length fits, but it could not be made small enough.
            plan = Logic.nextVideoTry(plan, budgetBytes, bytes.size, previousBytes)
                ?: return ShrunkVideo(null, true, 0)
            previousBytes = bytes.size
        }
        return ShrunkVideo(null, true, 0)
    }

    /** The short side of the video's picture, in dots. Null if it can't be read. */
    private fun sourceShortSide(uri: Uri): Int? = withRetriever(uri) {
        val width = it.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_WIDTH)?.toIntOrNull()
        val height = it.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_HEIGHT)?.toIntOrNull()
        if (width == null || height == null) null else minOf(width, height)
    }

    /**
     * Shrink the video at [uri] and give it to [keep] (which gives its
     * token). Null token and not [PreparedVideo.tooLong]: it can't be read.
     */
    fun prepare(uri: Uri, budgetBytes: Int, keep: (Attachment) -> Int): PreparedVideo {
        val shrunk = shrink(uri, budgetBytes)
        val bytes = shrunk.bytes ?: return PreparedVideo(null, null, shrunk.tooLong, shrunk.longestSeconds)
        val small = thumbnail(uri, 320) ?: return PreparedVideo(null, null, false, 0)
        return PreparedVideo(keep(Attachment(bytes, Attachment.VIDEO)), small, false, 0)
    }

    /**
     * A copy of a picture text's video that the phone's video player may
     * open, and the intent that opens it. Only the newest copy is kept.
     */
    fun viewIntent(partId: Long): Intent? {
        forgetViewCopies()
        val folder = File(context.cacheDir, VIEW_FOLDER)
        folder.mkdirs()
        val copy = File(folder, "video_$partId.mp4")
        val source = Uri.parse("content://mms/part/$partId")
        val stream = context.contentResolver.openInputStream(source) ?: return null
        stream.use { input -> copy.outputStream().use { input.copyTo(it) } }
        val uri = FileProvider.getUriForFile(context, context.packageName + ".videos", copy)
        return Intent(Intent.ACTION_VIEW)
            .setDataAndType(uri, partType(source))
            .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
    }

    /** Delete the copies made for the phone's video player. */
    fun forgetViewCopies() {
        File(context.cacheDir, VIEW_FOLDER).listFiles()?.forEach { it.delete() }
    }

    /** Delete encodes a stopped app left behind (each one is deleted when it ends). */
    fun forgetLeftoverEncodes() {
        File(context.cacheDir, SEND_FOLDER).listFiles()?.forEach { it.delete() }
    }

    /** The part's own video type (a phone may send 3GPP), or any video. */
    private fun partType(part: Uri): String {
        val type = try {
            context.contentResolver.query(part, arrayOf("ct"), null, null, null)?.use {
                if (it.moveToFirst()) it.getString(0) else null
            }
        } catch (e: RuntimeException) {
            null
        }
        return if (type != null && type.lowercase().startsWith("video/")) type.lowercase() else "video/*"
    }

    /** One encode with [plan]. The Transformer runs on the main thread's looper. */
    private fun encode(uri: Uri, plan: VideoPlan, limitMs: Long): Encoded {
        val folder = File(context.cacheDir, SEND_FOLDER)
        folder.mkdirs()
        val out = File.createTempFile("video_", ".mp4", folder)
        val done = CountDownLatch(1)
        var ok = false
        var running: Transformer? = null
        main.post {
            try {
                running = transformer(plan) { success ->
                    ok = success
                    done.countDown()
                }
                running?.start(edited(uri, plan), out.absolutePath)
            } catch (e: RuntimeException) {
                Log.w(Sender.TAG, "a video did not start: " + e.javaClass.simpleName)
                done.countDown()
            }
        }
        return try {
            val finished = done.await(limitMs, TimeUnit.MILLISECONDS)
            if (!finished) {
                main.post { running?.cancel() }
                Encoded(null, timedOut = true)
            } else {
                Encoded(if (ok) out.readBytes() else null, timedOut = false)
            }
        } finally {
            out.delete()
        }
    }

    private fun transformer(plan: VideoPlan, finished: (Boolean) -> Unit): Transformer {
        val encoders = DefaultEncoderFactory.Builder(context)
            .setRequestedVideoEncoderSettings(
                VideoEncoderSettings.Builder()
                    .setBitrate(plan.videoBitrate)
                    // A steady rate: some encoders treat a rate as a loose hint otherwise.
                    .setBitrateMode(MediaCodecInfo.EncoderCapabilities.BITRATE_MODE_CBR)
                    .build())
            .setRequestedAudioEncoderSettings(AudioEncoderSettings.Builder().setBitrate(plan.audioBitrate).build())
            .build()
        return Transformer.Builder(context)
            .setVideoMimeType(MimeTypes.VIDEO_H264)
            .setAudioMimeType(MimeTypes.AUDIO_AAC)
            .setEncoderFactory(encoders)
            .addListener(object : Transformer.Listener {
                override fun onCompleted(composition: Composition, exportResult: ExportResult) {
                    finished(true)
                }

                override fun onError(
                    composition: Composition, exportResult: ExportResult, exportException: ExportException,
                ) {
                    Log.w(Sender.TAG, "a video did not shrink: " + exportException.errorCodeName)
                    finished(false)
                }
            })
            .build()
    }

    /** The video's short side made [plan]'s, so the encoder has fewer dots to keep. */
    private fun edited(uri: Uri, plan: VideoPlan): EditedMediaItem {
        val effects = Effects(emptyList(), listOf(Presentation.createForShortSide(plan.height)))
        return EditedMediaItem.Builder(MediaItem.fromUri(uri)).setEffects(effects).build()
    }

    private fun <T> withRetriever(uri: Uri, job: (MediaMetadataRetriever) -> T?): T? {
        val retriever = MediaMetadataRetriever()
        return try {
            retriever.setDataSource(context, uri)
            job(retriever)
        } catch (e: Exception) {
            Log.w(Sender.TAG, "a video can't be read: " + e.javaClass.simpleName)
            null
        } finally {
            retriever.release()
        }
    }

    companion object {
        /** Copies for the video player: res/xml/video_paths.xml shares only this folder. */
        const val VIEW_FOLDER = "open_videos"
        private const val SEND_FOLDER = "send_videos"

        /** Encodes for one video, each one smaller than the one before. */
        private const val MAX_TRIES = 5

        /** All the tries for one video, together, are given up after this. */
        private const val TOTAL_LIMIT_MS = 4 * 60 * 1000L

        /** Less time than this left: another try would not finish. */
        private const val MIN_TRY_MS = 10 * 1000L
    }
}
