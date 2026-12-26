// Kevin's memory: a while after a text comes in or goes out, Kevin gets the new
// texts of the chats the person switched on, also when the app is closed. The
// work itself is the Flutter code (lib/remember.dart).
package io.github.kevin_the_llm.kevintexts

import android.app.job.JobInfo
import android.app.job.JobParameters
import android.app.job.JobScheduler
import android.app.job.JobService
import android.content.ComponentName
import android.content.Context
import android.os.Handler
import android.os.Looper
import android.util.Log

class MemoryJob : JobService() {
    override fun onStartJob(params: JobParameters): Boolean {
        val app = applicationContext
        isRunning = true
        SpamRunner.remember(app) { isDone ->
            isRunning = false
            jobFinished(params, false)
            // This job's own id still counts as planned here, so it is not asked.
            if (!isDone) plan(app, WAIT_WHEN_AWAY_MS)
            else if (cameMeanwhile) plan(app, WAIT_MS)
            cameMeanwhile = false
        }
        return true
    }

    // Android stopped the job, for example because the network went away.
    override fun onStopJob(params: JobParameters): Boolean = true

    companion object {
        /** SpamJob uses the ids from 0x4000_0000. */
        private const val ID = 1

        /** Texts that follow each other go to Kevin together. */
        private const val WAIT_MS = 60_000L

        /** Kevin was out of reach, for example away from home. */
        private const val WAIT_WHEN_AWAY_MS = 30 * 60_000L

        private val main = Handler(Looper.getMainLooper())

        // Both are used on the main thread only.
        private var isRunning = false
        private var cameMeanwhile = false

        /** A text came in or went out. Nothing happens unless the person
         *  turned Kevin's memory on, and on for a chat. */
        fun textChanged(context: Context) {
            val app = context.applicationContext
            if (!AppSettings(app).memoryIsOn()) return
            main.post {
                if (isRunning) cameMeanwhile = true
                else if (!isPlanned(app)) plan(app, WAIT_MS)
            }
        }

        private fun isPlanned(app: Context): Boolean =
            app.getSystemService(JobScheduler::class.java)?.getPendingJob(ID) != null

        /** Plan the job. One that was planned before is replaced. */
        private fun plan(app: Context, waitMs: Long) {
            val scheduler = app.getSystemService(JobScheduler::class.java) ?: return
            val job = JobInfo.Builder(ID, ComponentName(app, MemoryJob::class.java))
                .setMinimumLatency(waitMs)
                .setRequiredNetworkType(JobInfo.NETWORK_TYPE_ANY)
                .build()
            try {
                scheduler.schedule(job)
            } catch (e: RuntimeException) {
                // The next text plans it again.
                Log.w(Sender.TAG, "no job for the memory: " + e.javaClass.simpleName)
            }
        }
    }
}
