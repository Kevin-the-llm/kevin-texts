// The doors the phone knocks on when the app is closed.
package io.github.kevin_the_llm.kevintexts

import android.app.Activity
import android.app.Service
import android.content.BroadcastReceiver
import android.content.ClipData
import android.content.ClipDescription
import android.content.ClipboardManager
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.IBinder
import android.os.PersistableBundle
import android.provider.Telephony
import android.util.Log
import android.widget.Toast
import androidx.core.app.RemoteInput
import com.klinker.android.send_message.MmsReceivedReceiver
import java.io.File
import java.util.concurrent.TimeUnit

/** A plain text arrived. Only the default texting app gets this. */
class SmsReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action != Telephony.Sms.Intents.SMS_DELIVER_ACTION) return
        val parts = Telephony.Sms.Intents.getMessagesFromIntent(intent)
        if (parts == null || parts.isEmpty()) return
        // A text with no sender number is still a text. Keep it.
        val address = parts[0].displayOriginatingAddress?.takeIf { it.isNotBlank() }
            ?: parts[0].originatingAddress?.takeIf { it.isNotBlank() }
            ?: Logic.UNKNOWN_SENDER
        val body = Logic.joinParts(parts.map { it.displayMessageBody })
        val sentAt = parts[0].timestampMillis
        val subId = intent.getIntExtra("subscription", -1)
        val app = context.applicationContext
        val pending = goAsync()
        Work.thread.execute {
            try {
                val saved = TextStore(app).saveIncoming(address, body, sentAt, subId)
                if (saved == null) {
                    Log.e(Sender.TAG, "a text was not saved")
                    ErrorLog(app).add("a text was not saved", "no row")
                    pending.finish()
                } else {
                    MemoryJob.textChanged(app)
                    SpamHold.afterSave(app, saved.threadId) { pending.finish() }
                    ChatRemoval.deleteOldSoon(app)
                }
            } catch (e: RuntimeException) {
                Log.e(Sender.TAG, "a text was not saved: " + e.javaClass.simpleName)
                ErrorLog(app).add("a text was not saved", e)
                pending.finish()
            }
        }
    }
}

/**
 * A picture or group text (MMS) was fetched and saved by the library. Show
 * the notification for its chat.
 */
class MmsDownloaded : MmsReceivedReceiver() {
    override fun onMessageReceived(context: Context, messageUri: Uri?) {
        val app = context.applicationContext
        Work.thread.execute {
            try {
                val store = TextStore(app)
                // The library leaves the notice behind (TextStore.dropNoticeOf).
                if (messageUri != null) store.dropNoticeOf(messageUri)
                if (messageUri != null) store.fixGroupThread(messageUri)
                // Opening the app during the first fetch starts a second one.
                MmsFetch.dropCopies(app)
                val thread = messageUri?.let { store.threadOfMms(it) }
                MemoryJob.textChanged(app)
                if (store.waitingMms(System.currentTimeMillis()).isEmpty()) {
                    Notifier(app).cancelPictureTextFailed()
                }
                if (thread != null) SpamHold.afterSave(app, thread)
            } catch (e: RuntimeException) {
                Log.e(Sender.TAG, "a picture text was not shown: " + e.javaClass.simpleName)
                ErrorLog(app).add("a picture text was not shown", e)
            }
        }
    }

    override fun onError(context: Context, error: String?) {
        val app = context.applicationContext
        Log.e(Sender.TAG, "a picture text was not fetched")
        // The library's own words are left out: nobody here knows what they hold.
        ErrorLog(app).add("a picture text was not fetched", "library error")
        Work.thread.execute {
            val started = try {
                MmsFetch.afterLibraryError(app)
            } catch (e: RuntimeException) {
                ErrorLog(app).add("a picture text was not tried again", e)
                0
            }
            if (started == 0) Notifier(app).showPictureTextFailed(Logic.FETCH_ADVICE)
        }
    }
}

/**
 * Fetch again the picture texts that the phone company still holds
 * (PictureFetch.kt). The first fetch can fail (no mobile data for a moment).
 * The library does not try a second time, and without one the text would be lost.
 */
object MmsFetch {
    /** When a fetched file last went to the library. Used on Work.thread only. */
    private var handedOverAt: Long? = null

    fun handedOver() {
        handedOverAt = System.nanoTime()
    }

    /**
     * The library's fetch failed, so try again now. Not if it just failed to
     * save a file that was fetched: a new copy would fail for ever.
     */
    fun afterLibraryError(context: Context): Int {
        val last = handedOverAt
        if (last != null && System.nanoTime() - last < TimeUnit.MINUTES.toNanos(1)) return 0
        return again(context)
    }

    /**
     * Returns how many fetches were started. [tryNumber] counts the tries
     * that follow each other (Logic.fetchRetryWait). Run it on the work thread.
     */
    fun again(context: Context, tryNumber: Int = 0): Int {
        val app = context.applicationContext
        val store = TextStore(app)
        val now = System.currentTimeMillis()
        // A notice whose picture is already saved is not fetched again (that
        // only saved another copy). It is dropped.
        val saved = store.savedNotices(now)
        if (saved.isNotEmpty()) {
            val gone = store.deleteMms(saved.map { it.uri })
            Log.i(Sender.TAG, "notices already fetched: ${saved.size}, dropped: $gone")
        }
        var started = 0
        for (waiting in store.waitingMms(now)) {
            if (PictureFetch.start(app, waiting, tryNumber)) started++
        }
        return started
    }

    /**
     * Delete the repeated copies of picture texts that the old bug saved
     * (Logic.extraCopies keeps the first of each). Safe to run each start:
     * with no copies it deletes nothing. Run it on the work thread.
     */
    fun dropCopies(context: Context): Int {
        val store = TextStore(context.applicationContext)
        val extra = store.extraMmsCopies()
        if (extra.isEmpty()) return 0
        val gone = store.deleteMms(extra)
        Log.i(Sender.TAG, "repeated picture texts: ${extra.size}, deleted: $gone")
        return gone
    }
}

/** The phone reports here how the send of a picture or group text went. */
class MmsSent : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val text = intent.getStringExtra("content_uri")?.let { Uri.parse(it) }
        val file = intent.getStringExtra("file_path")
        val code = resultCode
        val ok = code == Activity.RESULT_OK
        val app = context.applicationContext
        val pending = goAsync()
        Work.thread.execute {
            try {
                // The library's temporary copy of the text. Only a file in
                // this app's own cache folder is deleted.
                if (file != null) {
                    val f = File(file).canonicalFile
                    if (f.path.startsWith(app.cacheDir.canonicalPath + File.separator)) f.delete()
                }
                if (!ok) Log.w(Sender.TAG, "picture text not sent: code $code")
                if (text != null && text.authority == "mms") {
                    TextStore(app).markMms(text, ok, code)
                    if (!ok) Notifier(app).showFailed(text)
                }
            } catch (e: Exception) {
                Log.w(Sender.TAG, "picture text report not saved: " + e.javaClass.simpleName)
            } finally {
                pending.finish()
            }
        }
    }
}

/** The Reply and "Mark as read" buttons on a notification. */
class NotificationActionReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val threadId = intent.getLongExtra(Notifier.THREAD, -1)
        if (threadId < 0) return
        val address = intent.getStringExtra(Notifier.ADDRESS) ?: ""
        val reply = if (intent.action == Notifier.REPLY) {
            RemoteInput.getResultsFromIntent(intent)
                ?.getCharSequence(Notifier.REPLY_TEXT)?.toString()?.trim()
        } else null
        if (intent.action != Notifier.REPLY && intent.action != Notifier.MARK_READ) return
        val app = context.applicationContext
        val pending = goAsync()
        Work.thread.execute {
            try {
                if (!reply.isNullOrEmpty()) {
                    // A reply in a group chat goes to the group, not to the
                    // one person who wrote last.
                    val to = TextStore(app).recipients(threadId)
                    val sim = Sims(app).ofChat(threadId)
                    if (to.size > 1) Sender(app).sendMms(to, reply, emptyList(), sim)
                    else if (address.isNotEmpty()) Sender(app).send(address, reply, sim)
                }
                TextStore(app).markThreadRead(threadId)
                Notifier(app).cancel(threadId)
            } catch (e: RuntimeException) {
                Log.w(Sender.TAG, "notification button failed: " + e.javaClass.simpleName)
            } finally {
                pending.finish()
            }
        }
    }
}

/**
 * The "Copy" button for a sign-in code on a notification. The notification
 * stays, because the chat can have other unread texts.
 */
class CopyCodeReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val code = intent.getStringExtra(Notifier.CODE) ?: return
        val clip = ClipData.newPlainText("Code", code)
        if (Build.VERSION.SDK_INT >= 33) {
            // Android then shows dots, not the code, in its "copied" note.
            clip.description.extras = PersistableBundle().apply {
                putBoolean(ClipDescription.EXTRA_IS_SENSITIVE, true)
            }
        }
        context.getSystemService(ClipboardManager::class.java).setPrimaryClip(clip)
        // From Android 13 on, the phone itself says that something was copied.
        if (Build.VERSION.SDK_INT < 33) {
            Toast.makeText(context, "Code copied.", Toast.LENGTH_SHORT).show()
        }
    }
}

/**
 * "Reply with a text" on the screen of a phone call. The phone asks the
 * default texting app to send it, with no screen.
 */
class HeadlessSmsSendService : Service() {
    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == "android.intent.action.RESPOND_VIA_MESSAGE") {
            val to = Logic.addressesFromLink(intent.data?.encodedSchemeSpecificPart)
            val body = intent.getStringExtra(Intent.EXTRA_TEXT) ?: ""
            val app = applicationContext
            if (to.isNotEmpty() && body.isNotEmpty()) {
                Work.thread.execute {
                    try {
                        for (address in to) {
                            val sim = Sims(app).ofChat(TextStore(app).threadIdFor(address))
                            Sender(app).send(address, body, sim)
                        }
                    } finally {
                        stopSelf(startId)
                    }
                }
                return START_NOT_STICKY
            }
        }
        stopSelf(startId)
        return START_NOT_STICKY
    }
}
