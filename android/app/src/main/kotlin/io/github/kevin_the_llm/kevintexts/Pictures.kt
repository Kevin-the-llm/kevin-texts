package io.github.kevin_the_llm.kevintexts

import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Matrix
import android.net.Uri
import androidx.exifinterface.media.ExifInterface
import java.io.ByteArrayOutputStream

/**
 * Pictures: read one small enough for the screen, and make one small enough
 * to send. A picture is never written to a log or sent to a server here.
 */
class Pictures(private val context: Context) {
    private val cr get() = context.contentResolver

    /** The picture at [uri] as a JPEG with its long side near [side]. */
    fun small(uri: Uri, side: Int, quality: Int = 85): ByteArray? {
        val bitmap = read(uri, side) ?: return null
        return try {
            jpeg(bitmap, quality)
        } finally {
            bitmap.recycle()
        }
    }

    /** The picture at [uri] as a JPEG of at most [maxBytes], for a picture text. */
    fun forSending(uri: Uri, maxBytes: Int): ByteArray? {
        val bitmap = read(uri, Logic.MMS_MAX_SIDE) ?: return null
        return squeeze(bitmap, maxBytes)
    }

    /** The picture at [uri] as a JPEG for a secure chat. */
    fun forSecureChat(uri: Uri): ByteArray? {
        val bitmap = read(uri, Logic.SECURE_MAX_SIDE) ?: return null
        return squeeze(bitmap, Logic.SECURE_PICTURE_BYTES)
    }

    /** A JPEG that is already small, made smaller: at most [maxBytes]. */
    fun shrink(jpeg: ByteArray, maxBytes: Int): ByteArray? {
        if (jpeg.size <= maxBytes) return jpeg
        val bitmap = BitmapFactory.decodeByteArray(jpeg, 0, jpeg.size) ?: return null
        return squeeze(bitmap, maxBytes)
    }

    /** Lower the quality, then the size, until it fits. Frees [first]. */
    private fun squeeze(first: Bitmap, maxBytes: Int): ByteArray? {
        var bitmap = first
        try {
            for (quality in intArrayOf(82, 70, 58)) {
                val bytes = jpeg(bitmap, quality)
                if (bytes.size <= maxBytes) return bytes
            }
            // Still too big: make it smaller, a few times at most.
            repeat(8) {
                val next = Bitmap.createScaledBitmap(
                    bitmap, maxOf(1, bitmap.width * 3 / 4), maxOf(1, bitmap.height * 3 / 4), true)
                if (next !== bitmap) bitmap.recycle()
                bitmap = next
                val bytes = jpeg(bitmap, 70)
                if (bytes.size <= maxBytes) return bytes
            }
            return null
        } finally {
            bitmap.recycle()
        }
    }

    private fun jpeg(bitmap: Bitmap, quality: Int): ByteArray =
        ByteArrayOutputStream().also { bitmap.compress(Bitmap.CompressFormat.JPEG, quality, it) }
            .toByteArray()

    /** Read the picture, the right way up, with its long side at most [side]. */
    private fun read(uri: Uri, side: Int): Bitmap? {
        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        // A "size only" read gives no picture back, by design. Only a file
        // that can't be opened ends here.
        val stream = cr.openInputStream(uri) ?: return null
        stream.use { BitmapFactory.decodeStream(it, null, bounds) }
        if (bounds.outWidth <= 0 || bounds.outHeight <= 0) return null
        val options = BitmapFactory.Options().apply {
            inSampleSize = Logic.sampleFor(bounds.outWidth, bounds.outHeight, side)
        }
        var bitmap = cr.openInputStream(uri)?.use { BitmapFactory.decodeStream(it, null, options) }
            ?: return null
        val (w, h) = Logic.fitInside(bitmap.width, bitmap.height, side)
        val turn = turnOf(uri)
        if (w != bitmap.width || h != bitmap.height || turn != 0) {
            val m = Matrix().apply {
                postScale(w.toFloat() / bitmap.width, h.toFloat() / bitmap.height)
                if (turn != 0) postRotate(turn.toFloat())
            }
            val next = Bitmap.createBitmap(bitmap, 0, 0, bitmap.width, bitmap.height, m, true)
            if (next !== bitmap) bitmap.recycle()
            bitmap = next
        }
        return bitmap
    }

    /** A camera writes "turn me 90 degrees" in the file. Read that mark. */
    private fun turnOf(uri: Uri): Int = try {
        cr.openInputStream(uri)?.use { ExifInterface(it).rotationDegrees } ?: 0
    } catch (e: Exception) {
        0
    }
}
