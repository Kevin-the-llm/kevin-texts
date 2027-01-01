// Saves pictures and videos of picture texts where the phone's gallery
// shows them. Only when the person asks for it.
package io.github.kevin_the_llm.kevintexts

import android.content.ContentValues
import android.content.Context
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.provider.MediaStore
import android.util.Log
import android.webkit.MimeTypeMap
import java.io.File

class Gallery(private val context: Context) {
    private val cr get() = context.contentResolver

    /** Save the files with these part ids. Gives how many were saved. */
    fun saveAll(partIds: List<Long>): Int = partIds.count { save(it) }

    private fun save(partId: Long): Boolean {
        var entry: Uri? = null
        return try {
            val part = Uri.parse("content://mms/part/$partId")
            val type = galleryType(cr.getType(part)) ?: return false
            entry = newEntry(partId, type) ?: return false
            copy(part, entry)
            showInGallery(entry)
            true
        } catch (e: Exception) {
            Log.w(Sender.TAG, "a picture or video was not saved: " + e.javaClass.simpleName)
            if (entry != null) cr.delete(entry, null, null)
            false
        }
    }

    /** The type to save with, or null for a file the gallery does not take. */
    private fun galleryType(type: String?): String? {
        if (Logic.sharedKind(type) == SharedKind.OTHER) return null
        val clean = type?.substringBefore(';')?.trim()?.lowercase()
        // Some phones send this name, which Android does not know.
        return if (clean == "image/jpg") "image/jpeg" else clean
    }

    /** An empty file in Pictures/Kevin Texts. */
    private fun newEntry(partId: Long, type: String): Uri? {
        val extension = MimeTypeMap.getSingleton().getExtensionFromMimeType(type)
            ?: type.substringAfter('/')
        // The time keeps a second save of the same picture apart.
        val name = "kevin_texts_${partId}_${System.currentTimeMillis()}.$extension"
        val values = ContentValues()
        values.put(MediaStore.MediaColumns.DISPLAY_NAME, name)
        values.put(MediaStore.MediaColumns.MIME_TYPE, type)
        if (Build.VERSION.SDK_INT >= 29) {
            values.put(MediaStore.MediaColumns.RELATIVE_PATH, "${Environment.DIRECTORY_PICTURES}/$FOLDER")
            values.put(MediaStore.MediaColumns.IS_PENDING, 1)
        } else {
            @Suppress("DEPRECATION")
            values.put(MediaStore.MediaColumns.DATA, File(oldPhoneFolder(), name).absolutePath)
        }
        val isVideo = Logic.sharedKind(type) == SharedKind.VIDEO
        val collection = if (isVideo) MediaStore.Video.Media.EXTERNAL_CONTENT_URI
            else MediaStore.Images.Media.EXTERNAL_CONTENT_URI
        return cr.insert(collection, values)
    }

    /** Before Android 10 an app writes to the shared folder itself. */
    private fun oldPhoneFolder(): File {
        @Suppress("DEPRECATION")
        val pictures = Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_PICTURES)
        val folder = File(pictures, FOLDER)
        folder.mkdirs()
        return folder
    }

    private fun copy(from: Uri, to: Uri) {
        val input = cr.openInputStream(from) ?: throw IllegalStateException("no file")
        input.use {
            val output = cr.openOutputStream(to) ?: throw IllegalStateException("no place to save")
            output.use { input.copyTo(output) }
        }
    }

    /** Other apps see the file only after it is whole. */
    private fun showInGallery(entry: Uri) {
        if (Build.VERSION.SDK_INT < 29) return
        val values = ContentValues()
        values.put(MediaStore.MediaColumns.IS_PENDING, 0)
        cr.update(entry, values, null, null)
    }

    companion object {
        private const val FOLDER = "Kevin Texts"
    }
}
