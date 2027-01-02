// Scheduled texts going out: one alarm for the next one, and the send itself.
package io.github.kevin_the_llm.kevintexts

import android.app.AlarmManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.os.Build
import android.util.Log

/** Sends scheduled texts. Use it on Work.thread only. */
class ScheduledSender(context: Context) {
    private val app = context.applicationContext
    private val texts = ScheduledTexts(app)
    private val alarms = app.getSystemService(AlarmManager::class.java)

    /** False: Android may wake the app late (up to about an hour). */
    fun mayBeExact(): Boolean =
        Build.VERSION.SDK_INT < 31 || alarms.canScheduleExactAlarms()

    /** Set the alarm for the next text. A text that is late waits [lateWaitMs] more. */
    fun setAlarm(lateWaitMs: Long = 0) {
        val intent = Intent(app, ScheduledTextReceiver::class.java)
        val alarm = PendingIntent.getBroadcast(app, 0, intent,
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
        val next = nextAlarmTime(texts.all(), System.currentTimeMillis(), lateWaitMs)
        if (next == null) {
            alarms.cancel(alarm)
        } else if (mayBeExact()) {
            alarms.setExactAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, next, alarm)
        } else {
            alarms.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, next, alarm)
        }
    }

    /** Send every text whose time has come, then wait for the next one. */
    fun sendDue() {
        for (text in dueTexts(texts.all(), System.currentTimeMillis())) {
            try {
                send(text)
            } catch (e: Exception) {
                // One bad text must not stop the others.
                Log.w(Sender.TAG, "scheduled text not sent: " + e.javaClass.simpleName)
                ErrorLog(app).add("scheduled text not sent", e)
            }
        }
        setAlarm(RETRY_WAIT_MS)
    }

    /** The person does not want to wait. False: it is gone, or it did not go out. */
    fun sendNow(id: Long): Boolean {
        val text = texts.find(id) ?: return false
        // The person is here, so a SIM that is gone does not stop the text.
        val isTaken = send(text.copy(simId = Logic.simToUse(text.simId, activeSims())))
        setAlarm()
        return isTaken
    }

    /**
     * True if the phone took the text. It is then a normal text in the chat,
     * which also shows a failure that comes later.
     */
    private fun send(text: ScheduledText): Boolean {
        // Saved before the send: a stop in the middle must not send it twice.
        texts.replace(text.copy(mayHaveFailed = true))
        val isTaken = try {
            handOver(text)
        } catch (e: RuntimeException) {
            ErrorLog(app).add("scheduled text not sent", e)
            false
        }
        if (isTaken) texts.remove(text.id)
        else Notifier(app).showScheduledFailed(text)
        return isTaken
    }

    private fun activeSims(): List<Int> = Sims(app).all().map { it.id }

    private fun handOver(text: ScheduledText): Boolean {
        // Never by itself from a number the person did not choose.
        val isSimGone = Logic.simToUse(text.simId, activeSims()) != text.simId
        if (isSimGone) return false
        val attachments = texts.attachments(text) ?: return false
        val isPlainText = text.addresses.size == 1 && attachments.isEmpty()
        if (isPlainText) return Sender(app).send(text.addresses[0], text.body, text.simId) != null
        return Sender(app).sendMms(text.addresses, text.body, attachments, text.simId)
    }

    companion object {
        /** A text that could not even be tried is tried again after this. */
        private const val RETRY_WAIT_MS = 60_000L

        /** The texts to send at [now]. A failed one waits for the person. */
        fun dueTexts(texts: List<ScheduledText>, now: Long): List<ScheduledText> =
            texts.filter { !it.mayHaveFailed && it.sendAt <= now }

        /** When the next text goes out. Null: none waits. */
        fun nextAlarmTime(texts: List<ScheduledText>, now: Long, lateWaitMs: Long): Long? {
            val next = texts.filter { !it.mayHaveFailed }.minOfOrNull { it.sendAt } ?: return null
            return if (next > now) next else now + lateWaitMs
        }
    }
}

/**
 * The alarm of the next scheduled text. Android also forgets alarms, or lets
 * them be exact, at the events listed in the manifest: then it is set again.
 */
class ScheduledTextReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val phoneJustStarted = intent.action == Intent.ACTION_BOOT_COMPLETED
        val app = context.applicationContext
        val pending = goAsync()
        Work.thread.execute {
            try {
                val sender = ScheduledSender(app)
                // The phone has no signal yet, so a late text would fail.
                if (phoneJustStarted) sender.setAlarm(SIGNAL_WAIT_MS) else sender.sendDue()
            } catch (e: Exception) {
                Log.w(Sender.TAG, "scheduled texts not looked at: " + e.javaClass.simpleName)
                ErrorLog(app).add("scheduled texts not looked at", e)
            } finally {
                pending.finish()
            }
        }
    }

    companion object {
        private const val SIGNAL_WAIT_MS = 60_000L
    }
}
