// Fetches a waiting picture text again when the library's first try failed.
// Unlike the library, it keeps Android's reason for a failure, and it tries a
// few more times on its own.
package io.github.kevin_the_llm.kevintexts

import android.app.Activity
import android.app.PendingIntent
import android.app.job.JobInfo
import android.app.job.JobParameters
import android.app.job.JobScheduler
import android.app.job.JobService
import android.content.BroadcastReceiver
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.PersistableBundle
import android.os.PowerManager
import android.os.SystemClock
import android.telephony.SmsManager
import android.util.Log
import java.io.File

object PictureFetch {
    /** The library's names for these, which its receiver (MmsDownloaded) reads. */
    const val FILE_PATH = "file_path"
    private const val LOCATION = "location_url"
    private const val TRANSACTION = "transaction_id"
    private const val SIM = "subscription_id"

    const val NOTICE = "notice"
    const val TRY_NUMBER = "try_number"

    /** A fetch with no answer after this long is taken as lost. */
    private const val ANSWER_LIMIT_MS = 5 * 60_000L

    /** When each running fetch started, by address. Used on Work.thread only. */
    private val startedAt = HashMap<String, Long>()

    /** Ask the phone to fetch [waiting]. False if that fetch already runs. */
    fun start(app: Context, waiting: TextStore.Waiting, tryNumber: Int): Boolean {
        val now = SystemClock.elapsedRealtime()
        val started = startedAt[waiting.location]
        if (started != null && now - started < ANSWER_LIMIT_MS) return false
        startedAt[waiting.location] = now
        val file = File.createTempFile("download.", ".dat", app.cacheDir)
        // The library's file provider shares the cache folder with the phone.
        val target = Uri.Builder().scheme("content")
            .authority(app.packageName + ".MmsFileProvider").path(file.name).build()
        val answer = Intent(app, PictureFetched::class.java)
            .setData(target)
            .putExtra(FILE_PATH, file.path)
            .putExtra(LOCATION, waiting.location)
            .putExtra(TRANSACTION, waiting.transaction)
            .putExtra(SIM, simOf(waiting))
            .putExtra(NOTICE, waiting.uri.toString())
            .putExtra(TRY_NUMBER, tryNumber)
        try {
            Sender(app).manager(waiting.subId).downloadMultimediaMessage(
                app, waiting.location, target, null, answerIntent(app, answer))
        } catch (e: RuntimeException) {
            startedAt.remove(waiting.location)
            file.delete()
            throw e
        }
        return true
    }

    /** The phone answered, so the same picture text may be fetched again. */
    fun ended(answer: Intent) {
        startedAt.remove(answer.getStringExtra(LOCATION))
    }

    /** Give the fetched file to the library, which saves it as a picture text. */
    fun save(app: Context, answer: Intent) {
        // The library saves on a thread of its own, after its receiver ended.
        app.getSystemService(PowerManager::class.java)
            .newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "kevintexts:save-picture")
            .acquire(60_000)
        app.sendBroadcast(Intent(app, MmsDownloaded::class.java).putExtras(answer))
    }

    private fun simOf(waiting: TextStore.Waiting): Int =
        if (waiting.subId >= 0) waiting.subId else SmsManager.getDefaultSmsSubscriptionId()

    /** Mutable, or Android can't add the phone company's HTTP status to it. */
    private fun answerIntent(app: Context, answer: Intent): PendingIntent {
        var flags = PendingIntent.FLAG_ONE_SHOT
        if (Build.VERSION.SDK_INT >= 31) flags = flags or PendingIntent.FLAG_MUTABLE
        return PendingIntent.getBroadcast(app, 0, answer, flags)
    }
}

/** The phone reports here how a fetch that [PictureFetch] started went. */
class PictureFetched : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val app = context.applicationContext
        val code = resultCode
        val pending = goAsync()
        Work.thread.execute {
            try {
                PictureFetch.ended(intent)
                val file = File(intent.getStringExtra(PictureFetch.FILE_PATH) ?: "")
                if (code == Activity.RESULT_OK && file.length() > 0) {
                    fetched(app, intent, file)
                } else {
                    file.delete()
                    failed(app, intent, code)
                }
            } catch (e: RuntimeException) {
                Log.e(Sender.TAG, "a fetched picture text was not handled: " + e.javaClass.simpleName)
                ErrorLog(app).add("a fetched picture text was not handled", e)
            } finally {
                pending.finish()
            }
        }
    }

    private fun fetched(app: Context, answer: Intent, file: File) {
        val notice = Uri.parse(answer.getStringExtra(PictureFetch.NOTICE) ?: "")
        // The library's own fetch can end first. Then the notice is gone, and
        // saving this one would show the picture twice.
        if (TextStore(app).threadOfMms(notice) == null) {
            file.delete()
            return
        }
        MmsFetch.handedOver()
        PictureFetch.save(app, answer)
    }

    private fun failed(app: Context, answer: Intent, code: Int) {
        val httpStatus = answer.getIntExtra(SmsManager.EXTRA_MMS_HTTP_STATUS, 0)
        val reason = Logic.fetchProblem(code, httpStatus)
        Log.w(Sender.TAG, "a picture text was not fetched: $reason")
        ErrorLog(app).add("a picture text was not fetched", reason)
        val tryNumber = answer.getIntExtra(PictureFetch.TRY_NUMBER, 0)
        PictureRetryJob.plan(app, tryNumber)
        Notifier(app).showPictureTextFailed(Logic.fetchAdvice(code, httpStatus))
    }
}

/** Tries the waiting picture texts again some time later, with the app closed. */
class PictureRetryJob : JobService() {
    override fun onStartJob(params: JobParameters): Boolean {
        val app = applicationContext
        Work.thread.execute {
            try {
                MmsFetch.again(app, params.extras.getInt(PictureFetch.TRY_NUMBER))
            } catch (e: RuntimeException) {
                ErrorLog(app).add("a picture text was not tried again", e)
            } finally {
                jobFinished(params, false)
            }
        }
        return true
    }

    override fun onStopJob(params: JobParameters): Boolean = true

    companion object {
        /** MemoryJob has 1, and SpamJob the ids from 0x4000_0000. */
        private const val ID = 2

        /** Plan the try after try [failedTry]. After the last one, none. */
        fun plan(app: Context, failedTry: Int) {
            val waitMs = Logic.fetchRetryWait(failedTry) ?: return
            val scheduler = app.getSystemService(JobScheduler::class.java) ?: return
            val extras = PersistableBundle()
            extras.putInt(PictureFetch.TRY_NUMBER, failedTry + 1)
            val job = JobInfo.Builder(ID, ComponentName(app, PictureRetryJob::class.java))
                .setMinimumLatency(waitMs)
                .setExtras(extras)
                .build()
            try {
                scheduler.schedule(job)
            } catch (e: RuntimeException) {
                Log.w(Sender.TAG, "no job for picture texts: " + e.javaClass.simpleName)
            }
        }
    }
}
