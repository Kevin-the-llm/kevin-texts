// The doors the phone knocks on when the app is closed.
package io.github.kevin_the_llm.kevintexts

import android.app.Activity
import android.app.Service
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.IBinder
import android.provider.Telephony
import android.util.Log
import android.telephony.SmsManager
import androidx.core.app.RemoteInput
import com.android.mms.transaction.DownloadManager
import com.klinker.android.send_message.MmsReceivedReceiver
import java.io.File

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
                val thread = messageUri?.let { store.threadOfMms(it) }
                MemoryJob.textChanged(app)
                if (thread != null) SpamHold.afterSave(app, thread)
            } catch (e: RuntimeException) {
                Log.e(Sender.TAG, "a picture text was not shown: " + e.javaClass.simpleName)
                ErrorLog(app).add("a picture text was not shown", e)
            }
        }
    }

    override fun onError(context: Context, error: String?) {
        Log.e(Sender.TAG, "a picture text was not fetched")
        // The library's own words are left out: nobody here knows what they hold.
        ErrorLog(context).add("a picture text was not fetched", "library error")
        Notifier(context.applicationContext).showPictureTextFailed()
    }
}

/**
 * Fetch again the picture texts that the phone company still holds. The
 * first fetch can fail (no mobile data for a moment). The library does not
 * try a second time, and without one the text would be lost.
 */
object MmsFetch {
    /** Returns how many fetches were started. Run it on the work thread. */
    fun again(context: Context): Int {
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
        val waiting = store.waitingMms(now)
        for (w in waiting) {
            // The library skips a text whose fetch is still running.
            DownloadManager.getInstance().downloadMultimediaMessage(
                app, w.location, w.transaction, w.uri, true,
                if (w.subId >= 0) w.subId else SmsManager.getDefaultSmsSubscriptionId())
        }
        return waiting.size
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
                    if (to.size > 1) Sender(app).sendMms(to, reply, emptyList())
                    else if (address.isNotEmpty()) Sender(app).send(address, reply)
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
                        for (address in to) Sender(app).send(address, body)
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
