package io.github.kevin_the_llm.kevintexts

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class SafetyCodeTest {
    private val number = "123456789012345678901234567890" + "098765432109876543210987654321"

    /** A grey picture of the code, each square [scale] pixels wide. */
    private fun pictureOf(rows: List<String>, scale: Int): ByteArray {
        val width = rows[0].length * scale
        val picture = ByteArray(width * rows.size * scale)
        for (y in 0 until rows.size * scale) {
            for (x in 0 until width) {
                val dark = rows[y / scale][x / scale] == '1'
                picture[y * width + x] = if (dark) 0 else 255.toByte()
            }
        }
        return picture
    }

    @Test fun aCodeIsSquareWithAWhiteEdge() {
        val rows = SafetyCode.rows(number)
        assertEquals(rows.size, rows[0].length)
        assertEquals("0".repeat(rows.size), rows[0])
    }

    @Test fun aDrawnCodeReadsBackAsTheSameNumber() {
        val rows = SafetyCode.rows(number)
        val scale = 6
        val side = rows.size * scale
        assertEquals(number, SafetyCode.read(pictureOf(rows, scale), side, side, side))
    }

    @Test fun aPictureWithNoCodeReadsAsNothing() {
        val side = 200
        assertNull(SafetyCode.read(ByteArray(side * side), side, side, side))
    }
}
