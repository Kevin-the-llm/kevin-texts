// The round letters of a chat or a person, the same as in the chat list
// (Avatar in lib/parts.dart): for the widget, notifications and shortcuts.
package io.github.kevin_the_llm.kevintexts

import android.content.Context
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.Typeface
import android.util.TypedValue

object Faces {
    /** The colour pairs of lib/parts.dart: background, letters. */
    private val TAGS = arrayOf(
        intArrayOf(0xFFCFEBFF.toInt(), 0xFF0B4A75.toInt()),
        intArrayOf(0xFFD7F3D0.toInt(), 0xFF22591A.toInt()),
        intArrayOf(0xFFEBDDFF.toInt(), 0xFF4D2A8A.toInt()),
        intArrayOf(0xFFFFE7A8.toInt(), 0xFF6B4A00.toInt()),
        intArrayOf(0xFFFFD9C4.toInt(), 0xFF8A3B22.toInt()),
    )

    /**
     * A circle with letters. [seed]: the chat's first number. [picked]: the
     * color the person picked for the chat, if any.
     */
    fun round(context: Context, name: String, seed: String, picked: Int? = null): Bitmap {
        val size = px(context, 44f).coerceIn(48, 256)
        return draw(size, size * 0.38f, name, colors(seed, picked)) { canvas, paint ->
            canvas.drawCircle(size / 2f, size / 2f, size / 2f, paint)
        }
    }

    /**
     * The colour to the edges. The launcher and the notification cut the
     * circle themselves, and show the middle two thirds.
     */
    fun full(context: Context, name: String, seed: String, picked: Int? = null): Bitmap {
        val size = px(context, 108f).coerceIn(108, 432)
        return draw(size, size * 0.38f * 2 / 3, name, colors(seed, picked)) { canvas, paint ->
            canvas.drawRect(0f, 0f, size.toFloat(), size.toFloat(), paint)
        }
    }

    private fun px(context: Context, dp: Float): Int =
        TypedValue.applyDimension(TypedValue.COMPLEX_UNIT_DIP, dp,
            context.resources.displayMetrics).toInt()

    /** The background and the letters. */
    private fun colors(seed: String, picked: Int?): IntArray {
        if (picked != null) return intArrayOf(picked, Color.WHITE)
        return TAGS[Logic.avatarIndex(seed, TAGS.size)]
    }

    private fun draw(
        size: Int, letterSize: Float, name: String, colors: IntArray,
        shape: (Canvas, Paint) -> Unit,
    ): Bitmap {
        val bitmap = Bitmap.createBitmap(size, size, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(bitmap)
        val paint = Paint(Paint.ANTI_ALIAS_FLAG)
        paint.color = colors[0]
        shape(canvas, paint)
        paint.color = colors[1]
        paint.typeface = Typeface.DEFAULT_BOLD
        paint.textSize = letterSize
        paint.textAlign = Paint.Align.CENTER
        canvas.drawText(Logic.initials(name), size / 2f,
            size / 2f - (paint.descent() + paint.ascent()) / 2, paint)
        return bitmap
    }
}
