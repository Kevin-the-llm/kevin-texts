package io.github.kevin_the_llm.kevintexts

import android.Manifest
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.service.notification.StatusBarNotification
import android.util.Log
import androidx.core.app.NotificationCompat
import androidx.core.app.Person
import androidx.core.app.RemoteInput
import androidx.core.content.LocusIdCompat
import androidx.core.graphics.drawable.IconCompat
import java.util.concurrent.atomic.AtomicInteger

/** The phone notifications: one for each chat that has unread texts. */
class Notifier(private val context: Context) {
    private val manager =
        context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager

    private fun allowed(): Boolean = Build.VERSION.SDK_INT < 33 ||
        context.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) ==
        PackageManager.PERMISSION_GRANTED

    private fun channel() {
        if (Build.VERSION.SDK_INT < 26) return
        manager.createNotificationChannel(
            NotificationChannel(CHANNEL, "Texts", NotificationManager.IMPORTANCE_HIGH))
        // Kevin thinks it is spam: no sound, and not on top of the screen.
        manager.createNotificationChannel(
            NotificationChannel(CHANNEL_SPAM, "Possible spam", NotificationManager.IMPORTANCE_LOW))
    }

    /** [numbers]: who the chat is with, for a chat that has no texts yet. */
    private fun open(threadId: Long, numbers: List<String> = emptyList()): PendingIntent {
        val intent = Intent(context, MainActivity::class.java)
            .setAction(OPEN_THREAD)
            .setData(Uri.parse("kevintexts://thread/$threadId"))
            .putExtra(THREAD, threadId)
            .putExtra(NUMBERS, numbers.toTypedArray())
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP)
        return PendingIntent.getActivity(context, 0, intent,
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
    }

    private fun action(name: String, threadId: Long, address: String, mutable: Boolean): PendingIntent {
        val intent = Intent(context, NotificationActionReceiver::class.java)
            .setAction(name)
            .setData(Uri.parse("kevintexts://thread/$threadId"))
            .putExtra(THREAD, threadId)
            .putExtra(ADDRESS, address)
        // The reply text is written into the intent by the system, so that
        // one must be mutable. It names its own class, so no other app gets it.
        val flag = if (mutable && Build.VERSION.SDK_INT >= 31) PendingIntent.FLAG_MUTABLE
        else PendingIntent.FLAG_IMMUTABLE
        return PendingIntent.getBroadcast(context, 0, intent,
            flag or PendingIntent.FLAG_UPDATE_CURRENT)
    }

    /**
     * Lets the person float the chat of [who] over other apps. Android asks
     * them first, with a button on the notification.
     */
    private fun bubble(who: ChatWho): NotificationCompat.BubbleMetadata {
        val intent = Intent(context, BubbleActivity::class.java)
            .setAction(OPEN_THREAD)
            .setData(Uri.parse("kevintexts://thread/${who.threadId}"))
            .putExtra(THREAD, who.threadId)
        // Android adds flags of its own to a bubble's intent, so it must be
        // mutable. It names its own class, so no other app gets it.
        val mutable = if (Build.VERSION.SDK_INT >= 31) PendingIntent.FLAG_MUTABLE else 0
        val open = PendingIntent.getActivity(context, 0, intent,
            mutable or PendingIntent.FLAG_UPDATE_CURRENT)
        val face = Faces.full(context, who.title, who.numbers.firstOrNull() ?: "",
            ChatColors(context).fillOf(who.threadId))
        return NotificationCompat.BubbleMetadata.Builder(open, IconCompat.createWithAdaptiveBitmap(face))
            .setDesiredHeight(BUBBLE_HEIGHT_DP)
            .build()
    }

    /**
     * The person read [threadId] in the app or in its bubble. Android takes
     * a bubble away with its notification, so a chat in a bubble keeps a
     * quiet one that is not in the list and has no dot.
     */
    fun seen(threadId: Long) {
        val id = Logic.notificationId(threadId)
        val shown = shownThreads().firstOrNull { it.id == id } ?: return
        val isBubble = shown.notification.flags and Notification.FLAG_BUBBLE != 0
        if (Build.VERSION.SDK_INT < 30 || !isBubble || hideWords()) {
            cancel(threadId)
            return
        }
        val bubble = shown.notification.bubbleMetadata
        if (bubble != null && bubble.isNotificationSuppressed) return
        val open = bubble?.intent
        val face = bubble?.icon
        if (open == null || face == null) {
            cancel(threadId)
            return
        }
        val quiet = Notification.BubbleMetadata.Builder(open, face)
            .setDesiredHeight(BUBBLE_HEIGHT_DP)
            .setSuppressNotification(true)
            .build()
        val n = Notification.Builder.recoverBuilder(context, shown.notification)
            .setBubbleMetadata(quiet)
            .setOnlyAlertOnce(true)
            .build()
        manager.notify(TAG_THREAD, id, n)
    }

    /**
     * The person changed if notifications show words. Make the ones that show
     * now again, with no sound, so they follow the new choice too. Android
     * drops updates that come too fast and does not say so, so they go out
     * slowly, and the ones that did not change get more [tries].
     */
    fun refreshThreads(tries: Int = REFRESH_TRIES) {
        val round = refreshRound.incrementAndGet()
        val wrong = shownThreads().filter { hasWords(it) == hideWords() }
        wrong.forEachIndexed { i, shown ->
            later(round, i * REFRESH_GAP_MS) { refresh(shown.id) }
        }
        // The first check always runs: a notification with words can be on its
        // way to the screen now.
        if (wrong.isEmpty() && tries < REFRESH_TRIES) return
        later(round, wrong.size * REFRESH_GAP_MS + REFRESH_CHECK_MS) {
            if (tries > 1) refreshThreads(tries - 1) else cancelLeftWords()
        }
    }

    /** Run [job] in [delayMs], unless the person changed the choice again. */
    private fun later(round: Int, delayMs: Long, job: () -> Unit) {
        Handler(Looper.getMainLooper()).postDelayed({
            Work.thread.execute { if (refreshRound.get() == round) job() }
        }, delayMs)
    }

    /** Make the notification of [threadId] again with no sound, if it shows. */
    fun refreshThread(threadId: Long) = refresh(Logic.notificationId(threadId))

    private fun refresh(id: Int) {
        // Read again: the person may have swiped it away.
        val shown = shownThreads().firstOrNull { it.id == id } ?: return
        try {
            // The number of a chat's notification is the chat's own id.
            showThread(id.toLong(), shown.notification)
        } catch (e: RuntimeException) {
            // It can't be made again: it must not keep showing words.
            Log.w(Sender.TAG, "a notification went away: " + e.javaClass.simpleName)
            manager.cancel(TAG_THREAD, id)
        }
    }

    /** Words are hidden, but a notification still has them: take it away. */
    private fun cancelLeftWords() {
        if (!hideWords()) return
        for (shown in shownThreads()) {
            if (hasWords(shown)) manager.cancel(TAG_THREAD, shown.id)
        }
    }

    /** Only a notification with words has the messages style. */
    private fun hasWords(shown: StatusBarNotification) =
        shown.notification.extras.containsKey(Notification.EXTRA_MESSAGES)

    private fun shownThreads() = manager.activeNotifications.filter { it.tag == TAG_THREAD }

    /** Settings: no words in a text notification, only who wrote. */
    private fun hideWords() = AppSettings(context).get(AppSettings.LOCK_WORDS) == "hide"

    /**
     * Show, or take away, the notification of one chat from its unread texts.
     * [again]: the chat's notification that shows now, to make it again with
     * no sound. Its chat is not offered on the app icon for that.
     */
    fun showThread(threadId: Long, again: Notification? = null) {
        showThreadNow(threadId, again)
        // A new text moves its chat to the top of the app icon's list. Also
        // with notifications off, or with the chat on the screen.
        if (again == null) ChatShortcuts(context).showRecent()
    }

    private fun showThreadNow(threadId: Long, again: Notification?) {
        val store = TextStore(context)
        val unread = store.unread(threadId, 8)
        if (unread.isEmpty()) {
            seen(threadId)
            return
        }
        // The person is looking at this chat. They see the text arrive.
        if (openThread.thread == threadId) return
        // Spam for sure: it waits in the archive with no notification.
        // Brought back from the archive, it notifies again.
        if (Archive(context).isSpam(threadId)) {
            cancel(threadId)
            return
        }
        if (Snoozes(context).isSnoozed(Logic.textKey(threadId))) {
            cancel(threadId)
            return
        }
        if (!allowed()) return
        channel()
        val who = store.who(threadId)
        val address = unread.last().address
        val name = nameOf(address)
        // Kevin's guess, and the person did not answer it yet.
        val maySpam = AppSettings(context).spamMark(threadId) == "spam"
        // The same as Google Messages: in a group the title is the group's
        // name (or its people), and each text carries who wrote it. A chat
        // with one person that the person named shows that name too.
        val named = who.groupName != null
        val title = if (who.group || named) who.title else name
        val people = LinkedHashMap<String, Person>()
        val style = NotificationCompat.MessagingStyle(Person.Builder().setName("You").build())
        if (who.group) style.setConversationTitle(title).setGroupConversation(true)
        // The phone shows "Possible spam: <name>".
        else if (maySpam) style.setConversationTitle("Possible spam")
        else if (named) style.setConversationTitle(title)
        for (t in unread) {
            // One person can write from "+1 555..." and "555...": one face.
            val from = who.numbers.firstOrNull { Logic.sameNumber(it, t.address) } ?: t.address
            style.addMessage(t.preview(), t.date, people.getOrPut(from) { person(from) })
        }
        val shortcut = when {
            again != null -> again.shortcutId
            Build.VERSION.SDK_INT >= 30 -> ChatShortcuts(context).push(who)
            else -> null
        }

        val reply = NotificationCompat.Action.Builder(
            R.drawable.ic_stat_text, "Reply", action(REPLY, threadId, address, true))
            .addRemoteInput(RemoteInput.Builder(REPLY_TEXT).setLabel("Text message").build())
            .setSemanticAction(NotificationCompat.Action.SEMANTIC_ACTION_REPLY)
            .setAllowGeneratedReplies(false)
            .build()
        val read = NotificationCompat.Action.Builder(
            R.drawable.ic_stat_text, "Mark as read", action(MARK_READ, threadId, address, false))
            .setSemanticAction(NotificationCompat.Action.SEMANTIC_ACTION_MARK_AS_READ)
            .build()

        val hide = hideWords()
        val code = unread.last().code()
        // A bubble shows words, and Kevin may think this chat is spam.
        val mayBubble = shortcut != null && !hide && !maySpam
        val n = NotificationCompat.Builder(context, if (maySpam) CHANNEL_SPAM else CHANNEL)
            .setSmallIcon(R.drawable.ic_stat_text)
            .setColor(0xFFB5401F.toInt())
            .apply { if (!hide) setStyle(style) }
            .apply {
                if (shortcut != null) setShortcutId(shortcut).setLocusId(LocusIdCompat(shortcut))
            }
            .apply { if (mayBubble) setBubbleMetadata(bubble(who)) }
            .setContentTitle(if (hide) Logic.hiddenWordsTitle(title, maySpam) else title)
            .setContentText(if (hide) Logic.hiddenWords(unread.size, who.group,
                    people.values.map { it.name?.toString() ?: "" })
                else unread.last().preview())
            .setWhen(unread.last().date)
            .setCategory(NotificationCompat.CATEGORY_MESSAGE)
            .setPriority(if (maySpam) NotificationCompat.PRIORITY_LOW
                else NotificationCompat.PRIORITY_HIGH)
            // On a locked phone the text itself stays hidden.
            .setVisibility(NotificationCompat.VISIBILITY_PRIVATE)
            .setContentIntent(open(threadId))
            .setAutoCancel(true)
            .setOnlyAlertOnce(again != null)
            .apply {
                if (code == null) return@apply
                addAction(copyCode(threadId, code, hide))
                // Android can add a "Copy" button of its own for a code.
                setAllowSystemGeneratedContextualActions(false)
            }
            .addAction(reply)
            .addAction(read)
            .build()
        manager.notify(TAG_THREAD, Logic.notificationId(threadId), n)
    }

    /**
     * The button that copies [code]. With [hide] it does not show the code.
     * A locked phone asks to be unlocked first.
     */
    private fun copyCode(threadId: Long, code: String, hide: Boolean): NotificationCompat.Action {
        val intent = Intent(context, CopyCodeReceiver::class.java)
            .setData(Uri.parse("kevintexts://thread/$threadId"))
            .putExtra(CODE, code)
        val copy = PendingIntent.getBroadcast(context, 0, intent,
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
        val label = if (hide) "Copy code" else "Copy $code"
        return NotificationCompat.Action.Builder(R.drawable.ic_stat_text, label, copy)
            .setAuthenticationRequired(true)
            .build()
    }

    private fun nameOf(address: String): String =
        (Contacts(context).nameFor(address) ?: address).ifBlank { "Unknown" }

    /** Who wrote a text, with their round face. */
    private fun person(address: String): Person {
        val name = nameOf(address)
        val b = Person.Builder().setName(name).setKey(address)
            .setIcon(IconCompat.createWithBitmap(Faces.round(context, name, address)))
        // The number lets the phone match the person to a contact, for its
        // own "people who may interrupt" rules.
        if (address.isNotBlank()) b.setUri("tel:" + Uri.encode(address, "+"))
        return b.build()
    }

    fun cancel(threadId: Long) = manager.cancel(TAG_THREAD, Logic.notificationId(threadId))

    /** Take away the notification of the chat with this archive [key]. */
    fun cancelChat(key: String) {
        val threadId = Logic.archivedThread(key)
        if (threadId != null) cancel(threadId) else cancelSecure(key.removePrefix("s:"))
    }

    /** Tell the person that a text did not go out. */
    fun showFailed(text: Uri) {
        val store = TextStore(context)
        val threadId: Long
        val name: String
        if (text.authority == "mms") {
            threadId = store.threadOfMms(text) ?: return
            val who = store.who(threadId)
            name = if (who.numbers.size == 1) who.title else who.groupName ?: "the group"
        } else {
            val (thread, address) = store.threadAndAddress(text) ?: return
            threadId = thread
            name = Contacts(context).nameFor(address) ?: address
        }
        if (store.isInTrash(text, threadId)) return
        showNotSent(threadId, "Your text to $name did not go out. Tap to try again.")
    }

    /** A scheduled text did not go out at its time. It still waits in its chat. */
    fun showScheduledFailed(text: ScheduledText) {
        val threadId = ScheduledTexts(context).threadOf(text)
        // The person is looking at this chat, which shows it too.
        if (openThread.thread == threadId) return
        val title = TextStore(context).who(threadId).title
        showNotSent(threadId, "Your scheduled text to $title did not go out. Tap to see it.",
            text.addresses)
    }

    private fun showNotSent(
        threadId: Long,
        words: String,
        numbers: List<String> = emptyList(),
    ) {
        if (!allowed()) return
        channel()
        val n = NotificationCompat.Builder(context, CHANNEL)
            .setSmallIcon(R.drawable.ic_stat_text)
            .setColor(0xFFB5401F.toInt())
            .setContentTitle("Not sent")
            .setContentText(words)
            .setCategory(NotificationCompat.CATEGORY_ERROR)
            .setContentIntent(open(threadId, numbers))
            .setAutoCancel(true)
            .build()
        manager.notify(TAG_FAILED, Logic.notificationId(threadId), n)
    }

    /**
     * A new secure or private message. No words of the message: only that
     * there is one, and for a secure chat, from whom.
     */
    fun showSecure(roomId: String, who: String, private: Boolean) {
        if (Snoozes(context).isSnoozed(Logic.secureKey(roomId))) return
        if (!allowed()) return
        channel()
        val n = NotificationCompat.Builder(context, CHANNEL)
            .setSmallIcon(R.drawable.ic_stat_text)
            .setColor(0xFFB5401F.toInt())
            .setContentTitle(Logic.secureNoticeWords(who, private).first)
            .setContentText(Logic.secureNoticeWords(who, private).second)
            .setCategory(NotificationCompat.CATEGORY_MESSAGE)
            .setPriority(NotificationCompat.PRIORITY_HIGH)
            .setVisibility(NotificationCompat.VISIBILITY_PRIVATE)
            .setContentIntent(PendingIntent.getActivity(context, 3,
                Intent(context, MainActivity::class.java)
                    .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP),
                PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT))
            .setAutoCancel(true)
            .build()
        manager.notify(TAG_SECURE, roomId.hashCode() and 0x3fffffff, n)
    }

    fun cancelSecure(roomId: String) = manager.cancel(TAG_SECURE, roomId.hashCode() and 0x3fffffff)

    /** A picture or group text is waiting, and the phone could not fetch it. */
    fun showPictureTextFailed(advice: String) {
        if (!allowed()) return
        channel()
        val n = NotificationCompat.Builder(context, CHANNEL)
            .setSmallIcon(R.drawable.ic_stat_text)
            .setColor(0xFFB5401F.toInt())
            .setContentTitle("A picture text did not arrive")
            .setContentText(advice)
            .setStyle(NotificationCompat.BigTextStyle().bigText(advice))
            // Each later try that fails only changes the words.
            .setOnlyAlertOnce(true)
            .setCategory(NotificationCompat.CATEGORY_ERROR)
            .setContentIntent(PendingIntent.getActivity(context, 1,
                Intent(context, MainActivity::class.java)
                    .setAction(FETCH_PICTURES)
                    .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP),
                PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT))
            .setAutoCancel(true)
            .build()
        manager.notify(TAG_PICTURE, 1, n)
    }

    fun cancelPictureTextFailed() = manager.cancel(TAG_PICTURE, 1)

    companion object {
        /** The chat that is on the screen right now, or -1. */
        val openThread = OpenThread()

        /** Goes up with each [refreshThreads]. Jobs of an old round do nothing. */
        private val refreshRound = AtomicInteger()
        private const val REFRESH_TRIES = 3

        /** Under Android's limit of about 5 updates a second. */
        private const val REFRESH_GAP_MS = 300L

        /** Time for the last update to show, before the check. */
        private const val REFRESH_CHECK_MS = 1000L

        private const val BUBBLE_HEIGHT_DP = 600

        const val CHANNEL = "texts"
        const val CHANNEL_SPAM = "spam"
        const val OPEN_THREAD = "io.github.kevin_the_llm.kevintexts.OPEN_THREAD"
        const val REPLY = "io.github.kevin_the_llm.kevintexts.REPLY"
        const val MARK_READ = "io.github.kevin_the_llm.kevintexts.MARK_READ"
        const val THREAD = "thread"

        /** Kevin's link to one text names it, like s12, with its time in ms
         *  (KevinItems.kt in kevin-app). */
        const val TEXT = "text"
        const val TEXT_TIME = "text_time"
        const val ADDRESS = "address"
        const val CODE = "code"

        /** A widget also names the chat's phone numbers (ChatWidget.kt). */
        const val NUMBERS = "numbers"
        const val REPLY_TEXT = "reply_text"
        private const val TAG_THREAD = "thread"
        private const val TAG_FAILED = "failed"
        private const val TAG_PICTURE = "picture"

        /** A tap on "A picture text did not arrive". */
        const val FETCH_PICTURES = "io.github.kevin_the_llm.kevintexts.FETCH_PICTURES"
        private const val TAG_SECURE = "secure"
    }
}
