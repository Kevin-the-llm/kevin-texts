// Words, links, pictures and a video that another app shares with Kevin Texts (the
// phone's share menu). Nothing is sent here: the person picks a chat, sees
// the draft, and taps Send.
package io.github.kevin_the_llm.kevintexts

import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.util.Log
import androidx.core.content.pm.ShortcutManagerCompat

class ShareIn(private val context: Context) {
    /** True for a share from the phone's share menu (not a "text this number" link). */
    fun isShare(intent: Intent): Boolean =
        intent.action == Intent.ACTION_SEND || intent.action == Intent.ACTION_SEND_MULTIPLE

    /**
     * Read the share, for the Flutter side. Each picture or video is made
     * small enough to send and given to [keep], which gives back its token.
     * Slow (it reads pictures and encodes a video): never on the main thread.
     */
    fun read(intent: Intent, keep: (Attachment) -> Int): Map<String, Any?> {
        val found = Found()
        val pictureLinks = ArrayList<Uri>()
        val videoLinks = ArrayList<Uri>()
        for (uri in streams(intent)) {
            val kind = if (mayRead(uri)) Logic.sharedKind(typeOf(uri, intent)) else SharedKind.OTHER
            when (kind) {
                SharedKind.PICTURE -> pictureLinks.add(uri)
                SharedKind.VIDEO -> videoLinks.add(uri)
                SharedKind.OTHER -> found.failed++
            }
        }
        addFiles(pictureLinks, videoLinks, keep, found)
        val words = Logic.sharedWords(
            intent.getCharSequenceExtra(Intent.EXTRA_TEXT)?.toString(),
            intent.getCharSequenceExtra(Intent.EXTRA_SUBJECT)?.toString(),
        )
        return answer(found) + mapOf("thread" to faceThread(intent), "body" to words)
    }

    /**
     * Make pictures and videos of picture texts ready to send again, in the
     * same shape as a share. Slow, like [read].
     */
    fun forward(pictureIds: List<Long>, videoIds: List<Long>, keep: (Attachment) -> Int): Map<String, Any?> {
        val found = Found()
        addFiles(pictureIds.map { partLink(it) }, videoIds.map { partLink(it) }, keep, found)
        return answer(found)
    }

    private fun partLink(partId: Long): Uri = Uri.parse("content://mms/part/$partId")

    /** What fits in one text: one video, or up to five pictures. */
    private fun addFiles(
        pictureLinks: List<Uri>, videoLinks: List<Uri>, keep: (Attachment) -> Int, found: Found,
    ) {
        val budget = Logic.bytesPerPicture(Sender(context).maxTextBytesOnAnySim(), 1)
        // A video fills a whole text, so it goes on its own.
        if (videoLinks.isNotEmpty()) addVideo(videoLinks.first(), budget, keep, found)
        if (found.items.isNotEmpty()) {
            found.videos = videoLinks.size - 1
            found.alone = pictureLinks.size
        } else {
            found.videos = maxOf(0, videoLinks.size - 1)
            addPictures(pictureLinks, budget, keep, found)
        }
    }

    private fun answer(found: Found): Map<String, Any?> = mapOf(
        "share" to true,
        "pictures" to found.items,
        "videos" to found.videos,
        "alone" to found.alone,
        "tooLong" to found.tooLong,
        "failed" to found.failed,
        "more" to found.more,
    )

    /** What a share gave, and what was left out. */
    private class Found {
        val items = ArrayList<Map<String, Any?>>()
        var videos = 0
        var alone = 0
        var failed = 0
        var more = 0

        /** Set when the video is too long: the longest that fits, in seconds. */
        var tooLong: Int? = null
    }

    /** The video, made to fit. Too long or unreadable: noted in [found]. */
    private fun addVideo(uri: Uri, budget: Int, keep: (Attachment) -> Int, found: Found) {
        val video = try {
            Videos(context).prepare(uri, budget, keep)
        } catch (e: Exception) {
            Log.w(Sender.TAG, "a shared video failed: " + e.javaClass.simpleName)
            null
        }
        when {
            video == null -> found.failed++
            video.tooLong -> found.tooLong = video.longestSeconds
            video.token == null -> found.failed++
            else -> found.items.add(mapOf("token" to video.token, "small" to video.small, "video" to true))
        }
    }

    /** Up to five pictures, each made small enough to send. */
    private fun addPictures(links: List<Uri>, budget: Int, keep: (Attachment) -> Int, found: Found) {
        val reader = Pictures(context)
        // A GIF fills a text, so it moves only when it is the one thing shared.
        // Flutter makes it fit.
        val gif = if (links.size == 1) readGif(reader, links.first()) else null
        if (gif != null) {
            found.items.add(mapOf("gif" to gif))
            return
        }
        for (uri in links) {
            if (found.items.size >= Logic.MAX_SHARED_PICTURES) {
                found.more++
                continue
            }
            val picture = picture(reader, uri, budget, keep)
            if (picture == null) found.failed++ else found.items.add(picture)
        }
    }

    private fun readGif(reader: Pictures, uri: Uri): ByteArray? = try {
        reader.gif(uri)
    } catch (e: Exception) {
        Log.w(Sender.TAG, "a shared GIF failed: " + e.javaClass.simpleName)
        null
    }

    /** One picture, ready to send, and a little copy for the screen. Null if it can't be read. */
    private fun picture(
        reader: Pictures, uri: Uri, budget: Int, keep: (Attachment) -> Int,
    ): Map<String, Any?>? = try {
        val picture = reader.forSending(uri, budget)
        val small = if (picture == null) null else reader.small(uri, 320, 80)
        if (picture == null || small == null) null
        else mapOf("token" to keep(picture), "small" to small)
    } catch (e: Exception) {
        // A file that is gone, or that is not a picture after all.
        Log.w(Sender.TAG, "a shared picture failed: " + e.javaClass.simpleName)
        null
    }

    /** The files of the share: one for "send", a list for "send many". */
    private fun streams(intent: Intent): List<Uri> {
        if (intent.action == Intent.ACTION_SEND_MULTIPLE) {
            val list = if (Build.VERSION.SDK_INT >= 33) {
                intent.getParcelableArrayListExtra(Intent.EXTRA_STREAM, Uri::class.java)
            } else {
                @Suppress("DEPRECATION")
                intent.getParcelableArrayListExtra<Uri>(Intent.EXTRA_STREAM)
            }
            return list?.filterNotNull() ?: emptyList()
        }
        val one = if (Build.VERSION.SDK_INT >= 33) {
            intent.getParcelableExtra(Intent.EXTRA_STREAM, Uri::class.java)
        } else {
            @Suppress("DEPRECATION")
            intent.getParcelableExtra<Uri>(Intent.EXTRA_STREAM)
        }
        return if (one == null) emptyList() else listOf(one)
    }

    /** See OtherAppsLink: a sharing app can name any link. */
    private fun mayRead(uri: Uri): Boolean = OtherAppsLink(context).mayRead(uri)

    /**
     * The chat of the face the person tapped. Only a face this app put in
     * the share menu counts (a chat the person texted): a sharing app can
     * name any chat here.
     */
    private fun faceThread(intent: Intent): Long? {
        val id = intent.getStringExtra(ShortcutManagerCompat.EXTRA_SHORTCUT_ID) ?: return null
        val offered = HashMap<String, Set<String>?>()
        try {
            for (shortcut in ShortcutManagerCompat.getDynamicShortcuts(context)) {
                offered[shortcut.id] = shortcut.categories
            }
        } catch (e: RuntimeException) {
            return null
        }
        return Logic.offeredFaceThread(id, offered, ChatShortcuts.SHARE_CATEGORY)
    }


    /** The file's type as its app tells it. The share's own type can be "*" for a mix. */
    private fun typeOf(uri: Uri, intent: Intent): String? = try {
        context.contentResolver.getType(uri) ?: intent.type
    } catch (e: RuntimeException) {
        intent.type
    }
}
