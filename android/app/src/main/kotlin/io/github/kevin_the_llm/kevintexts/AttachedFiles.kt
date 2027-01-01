// Files of picture texts that are no picture, video or sound, such as
// contact cards and PDFs: read a card's name, and let the phone's own app for
// that kind of file open a copy. Nothing goes to a server here.
package io.github.kevin_the_llm.kevintexts

import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.provider.Telephony
import android.webkit.MimeTypeMap
import androidx.core.content.FileProvider
import java.io.ByteArrayOutputStream
import java.io.File

class AttachedFiles(private val context: Context) {
    private val extensions get() = MimeTypeMap.getSingleton()

    /** The bytes of a small file, or null when it is bigger than [MAX_READ_BYTES]. */
    fun smallFile(partId: Long): ByteArray? {
        val stream = context.contentResolver.openInputStream(partUri(partId)) ?: return null
        val bytes = ByteArrayOutputStream()
        val buffer = ByteArray(16 * 1024)
        stream.use { input ->
            while (true) {
                val count = input.read(buffer)
                if (count < 0) return bytes.toByteArray()
                bytes.write(buffer, 0, count)
                if (bytes.size() > MAX_READ_BYTES) return null
            }
        }
    }

    /**
     * Open the file in the phone's app for it. Gives how that went, in the
     * words that FileOpened in lib/texts.dart knows.
     */
    fun open(partId: Long): String {
        val (mime, name) = typeAndName(partId) ?: return "failed"
        val type = Logic.fileType(mime, name, extensions::getMimeTypeFromExtension)
        if (Logic.isAndroidApp(type, name)) return "isApp"
        val copy = copyForViewing(partId, name, type) ?: return "failed"
        val uri = FileProvider.getUriForFile(context, context.packageName + ".videos", copy)
        val view = Intent(Intent.ACTION_VIEW)
            .setDataAndType(uri, type)
            .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
        return try {
            context.startActivity(view)
            "opened"
        } catch (e: ActivityNotFoundException) {
            forgetViewCopies()
            "noApp"
        }
    }

    /** Delete the copies made for other apps. */
    fun forgetViewCopies() {
        File(context.cacheDir, VIEW_FOLDER).listFiles()?.forEach { it.delete() }
    }

    /** A copy another app may read. Only the newest copy is kept. */
    private fun copyForViewing(partId: Long, name: String, type: String): File? {
        forgetViewCopies()
        val folder = File(context.cacheDir, VIEW_FOLDER)
        folder.mkdirs()
        val extension = extensions.getExtensionFromMimeType(type)
        val copy = File(folder, Logic.copyName(name, extension, partId))
        val stream = context.contentResolver.openInputStream(partUri(partId)) ?: return null
        stream.use { input -> copy.outputStream().use { input.copyTo(it) } }
        return copy
    }

    /** The file's type and name as the sender's phone wrote them. */
    private fun typeAndName(partId: Long): Pair<String, String>? {
        val columns = arrayOf(Telephony.Mms.Part.CONTENT_TYPE, Telephony.Mms.Part.NAME,
            Telephony.Mms.Part.CONTENT_LOCATION)
        context.contentResolver.query(partUri(partId), columns, null, null, null)?.use { row ->
            if (!row.moveToFirst()) return null
            val name = row.getString(1) ?: row.getString(2) ?: ""
            return Pair(row.getString(0) ?: "", name)
        }
        return null
    }

    private fun partUri(partId: Long): Uri = Uri.parse("content://mms/part/$partId")

    companion object {
        /** Copies for other apps: res/xml/video_paths.xml shares this folder. */
        private const val VIEW_FOLDER = "open_files"

        /** More than a picture text holds, so only a broken file is refused. */
        private const val MAX_READ_BYTES = 4 * 1024 * 1024
    }
}
