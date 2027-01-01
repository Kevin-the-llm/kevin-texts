package io.github.kevin_the_llm.kevintexts

import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Matrix
import android.net.Uri
import androidx.exifinterface.media.ExifInterface
import java.io.ByteArrayInputStream
import java.io.ByteArrayOutputStream
import java.io.InputStream

/**
 * Pictures: read one small enough for the screen, and make one small enough
 * to send. A picture is never written to a log or sent to a server here.
 */
class Pictures(private val context: Context) {
    private val cr get() = context.contentResolver

    /**
     * The picture at [uri] with its long side near [side]: a PNG if it has
     * see-through places, as a sticker does, or else a JPEG.
     */
    fun small(uri: Uri, side: Int, quality: Int = 85): ByteArray? {
        val bitmap = read(side) { cr.openInputStream(uri) } ?: return null
        return try {
            if (hasClearPlaces(bitmap)) png(bitmap) else jpeg(bitmap, quality)
        } finally {
            bitmap.recycle()
        }
    }

    /** A received picture, for the screen. A GIF stays whole, so it moves. */
    fun forScreen(uri: Uri, side: Int): ByteArray? = gif(uri) ?: small(uri, side)

    /** The file at [uri] as it is, if it is a GIF of a sane size. Null if not. */
    fun gif(uri: Uri): ByteArray? {
        val start = cr.openInputStream(uri)?.use { readAtMost(it, 16) } ?: return null
        if (!Logic.isGif(start)) return null
        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        cr.openInputStream(uri)?.use { BitmapFactory.decodeStream(it, null, bounds) }
        val longSide = maxOf(bounds.outWidth, bounds.outHeight)
        if (longSide <= 0 || longSide > Logic.GIF_MAX_SIDE) return null
        // One byte more than the limit tells that the file is too big.
        val bytes = cr.openInputStream(uri)?.use { readAtMost(it, Logic.GIF_MAX_BYTES + 1) }
            ?: return null
        return if (bytes.size > Logic.GIF_MAX_BYTES) null else bytes
    }

    /** The picture at [uri] as a JPEG for a secure chat. */
    fun forSecureChat(uri: Uri): ByteArray? {
        val bitmap = read(Logic.SECURE_MAX_SIDE) { cr.openInputStream(uri) } ?: return null
        return squeeze(bitmap, Logic.SECURE_PICTURE_BYTES)
    }

    /** The first bytes of [stream], [limit] at most. */
    private fun readAtMost(stream: InputStream, limit: Int): ByteArray {
        val found = ByteArrayOutputStream()
        val buffer = ByteArray(64 * 1024)
        while (found.size() < limit) {
            val count = stream.read(buffer, 0, minOf(buffer.size, limit - found.size()))
            if (count < 0) break
            found.write(buffer, 0, count)
        }
        return found.toByteArray()
    }

    /** The picture at [uri], made to fit in [maxBytes], for a picture text. */
    fun forSending(uri: Uri, maxBytes: Int): Attachment? =
        fit(read(Logic.MMS_MAX_SIDE) { cr.openInputStream(uri) }, maxBytes)

    /** The same, for a picture that is already in memory. */
    fun forSending(picture: ByteArray, maxBytes: Int): Attachment? =
        fit(read(Logic.MMS_MAX_SIDE) { ByteArrayInputStream(picture) }, maxBytes)

    /**
     * A picture that is ready to send, made smaller: at most [maxBytes]. A
     * GIF stays as it is, because Flutter already made it fit.
     */
    fun shrink(picture: Attachment, maxBytes: Int): Attachment? {
        if (picture.mimeType == Attachment.GIF || picture.bytes.size <= maxBytes) return picture
        return fit(BitmapFactory.decodeByteArray(picture.bytes, 0, picture.bytes.size), maxBytes)
    }

    /**
     * A sticker stays a PNG if that fits, so that its see-through places stay.
     * All else is a JPEG. Frees [bitmap].
     */
    private fun fit(bitmap: Bitmap?, maxBytes: Int): Attachment? {
        if (bitmap == null) return null
        if (hasClearPlaces(bitmap)) {
            val bytes = png(bitmap)
            if (bytes.size <= maxBytes) {
                bitmap.recycle()
                return Attachment(bytes, Attachment.PNG)
            }
        }
        val bytes = squeeze(bitmap, maxBytes) ?: return null
        return Attachment(bytes, Attachment.PICTURE)
    }

    /** Many opaque files only say that they can be see-through, so look. */
    private fun hasClearPlaces(bitmap: Bitmap): Boolean {
        if (!bitmap.hasAlpha()) return false
        val row = IntArray(bitmap.width)
        for (y in 0 until bitmap.height) {
            bitmap.getPixels(row, 0, bitmap.width, 0, y, bitmap.width, 1)
            if (row.any { color -> Color.alpha(color) < 255 }) return true
        }
        return false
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

    /** A JPEG can't be see-through: those places would turn black, so make them white. */
    private fun jpeg(bitmap: Bitmap, quality: Int): ByteArray {
        if (!bitmap.hasAlpha()) return compress(bitmap, Bitmap.CompressFormat.JPEG, quality)
        val onWhite = Bitmap.createBitmap(bitmap.width, bitmap.height, Bitmap.Config.ARGB_8888)
        try {
            val canvas = Canvas(onWhite)
            canvas.drawColor(Color.WHITE)
            canvas.drawBitmap(bitmap, 0f, 0f, null)
            return compress(onWhite, Bitmap.CompressFormat.JPEG, quality)
        } finally {
            onWhite.recycle()
        }
    }

    private fun png(bitmap: Bitmap): ByteArray = compress(bitmap, Bitmap.CompressFormat.PNG, 100)

    private fun compress(bitmap: Bitmap, format: Bitmap.CompressFormat, quality: Int): ByteArray {
        val out = ByteArrayOutputStream()
        bitmap.compress(format, quality, out)
        return out.toByteArray()
    }

    /**
     * Read the picture, the right way up, with its long side at most [side].
     * [open] opens its file again for each look at it.
     */
    private fun read(side: Int, open: () -> InputStream?): Bitmap? {
        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        // A "size only" read gives no picture back, by design. Only a file
        // that can't be opened ends here.
        val stream = open() ?: return null
        stream.use { BitmapFactory.decodeStream(it, null, bounds) }
        if (bounds.outWidth <= 0 || bounds.outHeight <= 0) return null
        val options = BitmapFactory.Options().apply {
            inSampleSize = Logic.sampleFor(bounds.outWidth, bounds.outHeight, side)
        }
        var bitmap = open()?.use { BitmapFactory.decodeStream(it, null, options) }
            ?: return null
        val (w, h) = Logic.fitInside(bitmap.width, bitmap.height, side)
        val turn = turnOf(open)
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
    private fun turnOf(open: () -> InputStream?): Int = try {
        open()?.use { ExifInterface(it).rotationDegrees } ?: 0
    } catch (e: Exception) {
        0
    }
}
