package io.github.kevin_the_llm.kevintexts

import android.app.Activity
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.telephony.SmsManager
import android.util.Log
import com.klinker.android.send_message.Message
import com.klinker.android.send_message.Settings
import com.klinker.android.send_message.Transaction

/** Sends a plain text and keeps the text store true about how it went. */
class Sender(private val context: Context) {
    /**
     * Returns the stored text's address, or null when nothing was stored.
     * [subId]: the SIM to send from (see [Sims.ofChat]).
     */
    fun send(address: String, body: String, subId: Int): Uri? {
        val to = address.trim()
        if (to.isEmpty() || body.isEmpty()) return null
        val store = TextStore(context)
        val uri = try {
            store.addOutgoing(to, body, subId)
        } catch (e: RuntimeException) {
            SendLog(context).add(false, 0, Logic.NOT_SAVED)
            throw e
        }
        if (uri == null) {
            SendLog(context).add(false, 0, Logic.NOT_SAVED)
            return null
        }
        try {
            val sms = manager(subId)
            val parts = sms.divideMessage(body)
            val reports = ArrayList<PendingIntent>(parts.size)
            for (i in parts.indices) {
                val intent = Intent(context, SentReceiver::class.java)
                    .setAction(SentReceiver.ACTION)
                    .setData(uri)
                    .putExtra(SentReceiver.PART, i)
                    .putExtra(SentReceiver.PARTS, parts.size)
                reports.add(PendingIntent.getBroadcast(context, i, intent,
                    PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT))
            }
            // Settings: delivery reports from the phone company.
            val delivered = if (AppSettings(context).get(AppSettings.DELIVERY) == "on") {
                // One report for the text: the LAST part's. Reports for
                // more parts would write over each other in any order.
                ArrayList<PendingIntent?>(parts.size).also { list ->
                    for (i in parts.indices) {
                        list.add(if (i < parts.size - 1) null else PendingIntent.getBroadcast(
                            context, 1000,
                            Intent(context, DeliveredReceiver::class.java)
                                .setAction(DeliveredReceiver.ACTION).setData(uri),
                            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT))
                    }
                }
            } else null
            sms.sendMultipartTextMessage(to, null, parts, reports, delivered)
        } catch (e: RuntimeException) {
            // No permission, no radio, or a number the phone refuses.
            Log.w(TAG, "send refused: " + e.javaClass.simpleName)
            store.markFailed(uri, Logic.REFUSED)
            Notifier(context).showFailed(uri)
        }
        // After the hand-off: the text does not wait for the app icon.
        ChatShortcuts(context).showRecent()
        MemoryJob.textChanged(context)
        return uri
    }

    /**
     * Send a picture text, or a text to a group. The library builds it,
     * saves it in the phone's text store as "going out" and hands it to the
     * phone; MmsSent gets the report. False if it could not start, and the
     * words and pictures go back to the person. True if it is stored, also
     * when the phone refused it and it shows as failed.
     */
    fun sendMms(
        addresses: List<String>, body: String, pictures: List<Attachment>, subId: Int,
    ): Boolean {
        val to = addresses.map { it.trim() }.filter { it.isNotEmpty() }.distinct()
        if (to.isEmpty() || (body.isEmpty() && pictures.isEmpty())) return false
        val store = TextStore(context)
        var newestBeforeSend = Long.MAX_VALUE
        return try {
            val settings = Settings().apply {
                useSystemSending = true
                // One text that all members see, not one plain text for each.
                group = true
                // Nothing reads picture-text delivery reports yet.
                deliveryReports = false
                subscriptionId = subId
            }
            val message = Message(body, to.toTypedArray())
            // All the pictures must fit in ONE text. The limit is for the
            // whole text, so more pictures means each one gets smaller.
            // A video, a GIF or a voice message was made to fit, and goes alone.
            val each = Logic.bytesPerPicture(maxTextBytes(subId), pictures.size)
            val shrinker = Pictures(context)
            pictures.forEachIndexed { i, attachment ->
                if (attachment.isVideo) {
                    val name = "video_" + (i + 1) + ".mp4"
                    message.addMedia(attachment.bytes, attachment.mimeType, name, name)
                    return@forEachIndexed
                }
                if (attachment.isVoice) {
                    val name = "voice_" + (i + 1) + ".amr"
                    message.addMedia(attachment.bytes, attachment.mimeType, name, name)
                    return@forEachIndexed
                }
                val small = shrinker.shrink(attachment, each)
                if (small == null) {
                    SendLog(context).add(true, 0, Logic.BAD_PICTURE)
                    return false
                }
                val name = "picture_" + (i + 1) + "." + Logic.pictureExtension(small.mimeType)
                message.addMedia(small.bytes, small.mimeType, name, name)
            }
            newestBeforeSend = store.lastMmsId()
            Transaction(context, settings)
                .setExplicitBroadcastForSentMms(Intent(context, MmsSent::class.java))
                .sendNewMessage(message)
            ChatShortcuts(context).showRecent()
            MemoryJob.textChanged(context)
            true
        } catch (e: Exception) {
            Log.w(TAG, "picture text refused: " + e.javaClass.simpleName)
            // The library may have saved it as "going out" first: that one
            // failed now, not at some later app start.
            val stuck = try {
                store.outgoingMmsAfter(newestBeforeSend)
            } catch (problem: RuntimeException) {
                emptyList()
            }
            for (uri in stuck) {
                store.markMms(uri, false, Logic.REFUSED)
                if (pictures.isEmpty()) Notifier(context).showFailed(uri)
            }
            if (stuck.isEmpty()) SendLog(context).add(true, 0, Logic.REFUSED)
            // A failed picture text has no send-again button, so its words and
            // pictures go back to the box. Its row stays: nothing is lost.
            stuck.isNotEmpty() && pictures.isEmpty()
        }
    }

    /**
     * The biggest picture text that every SIM's phone company takes, in bytes.
     * A video, GIF or voice message is made to fit before it is sent, and the
     * person can still choose another SIM after that.
     */
    fun maxTextBytesOnAnySim(): Int {
        val limits = Sims(context).all().map { sim -> maxTextBytes(sim.id) }
        return limits.minOrNull() ?: maxTextBytes(Sims.PHONE_CHOICE)
    }

    /** The biggest picture text that the SIM's phone company takes, in bytes. */
    private fun maxTextBytes(subId: Int): Int = try {
        manager(subId).carrierConfigValues
            ?.getInt(SmsManager.MMS_CONFIG_MAX_MESSAGE_SIZE, Logic.MMS_TOTAL_BYTES)
            ?.takeIf { it > 0 } ?: Logic.MMS_TOTAL_BYTES
    } catch (e: RuntimeException) {
        Logic.MMS_TOTAL_BYTES
    }

    @Suppress("DEPRECATION")
    fun manager(subId: Int): SmsManager {
        if (Build.VERSION.SDK_INT >= 31) {
            val m = context.getSystemService(SmsManager::class.java)
            return if (subId >= 0) m.createForSubscriptionId(subId) else m
        }
        return if (subId >= 0) SmsManager.getSmsManagerForSubscriptionId(subId)
        else SmsManager.getDefault()
    }

    companion object {
        const val TAG = "KevinTexts"
    }
}

/**
 * The phone company's delivery report for a sent text (only when delivery
 * reports are on in Settings). It saves the report's status on the text.
 */
class DeliveredReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action != ACTION) return
        val uri = intent.data ?: return
        val pdu = intent.getByteArrayExtra("pdu") ?: return
        val status = try {
            android.telephony.SmsMessage.createFromPdu(pdu, intent.getStringExtra("format"))?.status
        } catch (e: RuntimeException) {
            null
        } ?: return
        val app = context.applicationContext
        val pending = goAsync()
        Work.thread.execute {
            try {
                TextStore(app).markDelivered(uri, status)
            } catch (e: RuntimeException) {
                Log.w(Sender.TAG, "delivery report not saved: " + e.javaClass.simpleName)
            } finally {
                pending.finish()
            }
        }
    }

    companion object {
        const val ACTION = "io.github.kevin_the_llm.kevintexts.DELIVERED"
    }
}

/** The phone reports here how each part of a sent text went. */
class SentReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action != ACTION) return
        val uri = intent.data ?: return
        val outcome = Logic.sendOutcome(
            resultCode == Activity.RESULT_OK,
            intent.getIntExtra(PART, 0),
            intent.getIntExtra(PARTS, 1))
        if (outcome == Logic.Outcome.WAIT) return
        val code = resultCode
        val app = context.applicationContext
        val pending = goAsync()
        Work.thread.execute {
            try {
                val store = TextStore(app)
                if (outcome == Logic.Outcome.SENT) {
                    store.markSent(uri)
                } else {
                    // The code only: no number, no words.
                    Log.w(Sender.TAG, "text not sent: code $code")
                    store.markFailed(uri, code)
                    Notifier(app).showFailed(uri)
                }
            } catch (e: RuntimeException) {
                Log.w(Sender.TAG, "send report not saved: " + e.javaClass.simpleName)
            } finally {
                pending.finish()
            }
        }
    }

    companion object {
        const val ACTION = "io.github.kevin_the_llm.kevintexts.SENT"
        const val PART = "part"
        const val PARTS = "parts"
    }
}

/** A picture (JPEG, PNG or GIF), a video or a voice message that is ready to send. */
class Attachment(val bytes: ByteArray, val mimeType: String) {
    val isVideo get() = mimeType.startsWith("video/")
    val isVoice get() = mimeType.startsWith("audio/")
    val isGif get() = mimeType == GIF

    /** A video, a GIF or a voice message can fill a whole text, so it goes on its own. */
    val goesAlone get() = isVideo || isVoice || isGif

    companion object {
        const val PICTURE = "image/jpeg"
        const val PNG = "image/png"
        const val GIF = "image/gif"
        const val VIDEO = "video/mp4"
        const val VOICE = "audio/amr"
    }
}
