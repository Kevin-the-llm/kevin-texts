package io.github.kevin_the_llm.kevintexts

import com.google.zxing.BarcodeFormat
import com.google.zxing.BinaryBitmap
import com.google.zxing.PlanarYUVLuminanceSource
import com.google.zxing.ReaderException
import com.google.zxing.common.HybridBinarizer
import com.google.zxing.qrcode.QRCodeReader
import com.google.zxing.qrcode.QRCodeWriter

/** A safety number as a QR code: drawn on one phone, read by the other's camera. */
object SafetyCode {
    /**
     * The QR code for [text], one string per row: '1' is a dark square. The
     * white edge a camera needs is part of it.
     */
    fun rows(text: String): List<String> {
        // Size 0 asks for the smallest code: one cell per square.
        val squares = QRCodeWriter().encode(text, BarcodeFormat.QR_CODE, 0, 0)
        val rows = ArrayList<String>(squares.height)
        for (y in 0 until squares.height) {
            val row = StringBuilder(squares.width)
            for (x in 0 until squares.width) {
                row.append(if (squares.get(x, y)) '1' else '0')
            }
            rows.add(row.toString())
        }
        return rows
    }

    /**
     * The text of the QR code in a grey picture, or null if none is seen.
     * [brightness] holds one byte per pixel, [rowLength] bytes per row.
     */
    fun read(brightness: ByteArray, rowLength: Int, width: Int, height: Int): String? {
        val source = PlanarYUVLuminanceSource(
            brightness, rowLength, height, 0, 0, width, height, false)
        return try {
            QRCodeReader().decode(BinaryBitmap(HybridBinarizer(source))).text
        } catch (e: ReaderException) {
            null
        }
    }
}
