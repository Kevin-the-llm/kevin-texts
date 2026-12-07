// "Check all chats again" in the background: Kevin checks the chats while
// the person leaves Settings or closes the app. A quiet notification shows
// the progress and a Stop button. The check itself is the Flutter code
// (SpamScan.rescan in lib/spam.dart), run in an engine with no screen.
package io.github.kevin_the_llm.kevintexts

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.util.Log
import androidx.core.app.NotificationCompat
import io.flutter.FlutterInjector
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.dart.DartExecutor
import io.flutter.plugin.common.MethodChannel

/**
 * Keeps the app running while a rescan runs. It is never started again by
 * Android (after a kill or a phone restart): the person starts a new one.
 */
class RescanService : Service() {
    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == ACTION_STOP) {
            // A Stop that comes after the end must not leave a started
            // service behind.
            if (RescanJob.running) RescanJob.stop() else stopSelf(startId)
            return START_NOT_STICKY
        }
        val ids = intent?.getLongArrayExtra(EXTRA_IDS)
        val numbers = intent?.getStringArrayExtra(EXTRA_NUMBERS)
        if (ids == null || numbers == null || ids.size != numbers.size) {
            stopSelf()
            return START_NOT_STICKY
        }
        try {
            val n = RescanNotes.progress(this, "Getting your chats ready", 0, 0)
            if (Build.VERSION.SDK_INT >= 29) {
                startForeground(RescanNotes.ID, n, ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC)
            } else {
                startForeground(RescanNotes.ID, n)
            }
        } catch (e: RuntimeException) {
            Log.w(Sender.TAG, "the rescan can't run in the background: " + e.javaClass.simpleName)
            RescanJob.finish(this, "The check could not start. Try again.", RescanNotes.STOPPED)
            stopSelf()
            return START_NOT_STICKY
        }
        RescanNotes.clearDone(this)
        val chats = ids.indices.map { mapOf("id" to ids[it], "number" to numbers[it]) }
        RescanJob.run(this, chats)
        return START_NOT_STICKY
    }

    /**
     * Android 15 ends a data job after some hours a day, and the service
     * must end within seconds: end now, not after the chat Kevin checks.
     */
    override fun onTimeout(startId: Int, fgsType: Int) {
        RescanJob.finish(this, "Android stopped the check. Try again later.", RescanNotes.STOPPED)
    }

    override fun onDestroy() {
        RescanJob.engineGone()
        super.onDestroy()
    }

    companion object {
        const val ACTION_STOP = "io.github.kevin_the_llm.kevintexts.RESCAN_STOP"
        private const val EXTRA_IDS = "ids"
        private const val EXTRA_NUMBERS = "numbers"

        /** Start a rescan of these chats. False: one runs, or Android said no. */
        fun start(context: Context, ids: LongArray, numbers: Array<String>): Boolean {
            if (RescanJob.running) return false
            val app = context.applicationContext
            val intent = Intent(app, RescanService::class.java)
                .putExtra(EXTRA_IDS, ids)
                .putExtra(EXTRA_NUMBERS, numbers)
            return try {
                RescanJob.begin(ids.size)
                app.startForegroundService(intent)
                true
            } catch (e: RuntimeException) {
                Log.w(Sender.TAG, "the rescan did not start: " + e.javaClass.simpleName)
                RescanJob.finish(app, "The check could not start. Try again.", RescanNotes.STOPPED)
                false
            }
        }

        /** Ask the rescan that runs to stop after the chat it checks now. */
        fun stop(context: Context) {
            if (!RescanJob.running) return
            val app = context.applicationContext
            app.startService(Intent(app, RescanService::class.java).setAction(ACTION_STOP))
        }
    }
}

/** The one rescan, its engine and where it stands. Main thread only. */
object RescanJob {
    private const val CHANNEL = "io.github.kevin_the_llm.kevintexts/rescan"

    /** An engine that does not say "ready" in this time is given up. */
    private const val START_MS = 30_000L

    private val main = Handler(Looper.getMainLooper())
    private var engine: FlutterEngine? = null
    private var channel: MethodChannel? = null
    private var service: Service? = null

    var running = false
        private set

    /** The person tapped Stop: the chats Kevin checks now still end. */
    private var stopping = false
    private var done = 0
    private var all = 0
    private var words: String? = null
    private var finishedAt = 0L

    /** Where it stands, for Settings (lib/texts.dart RescanStatus). */
    fun status(): Map<String, Any?> = mapOf(
        "running" to running, "stopping" to stopping, "done" to done, "all" to all,
        "words" to words, "finished" to finishedAt)

    /** A rescan of [count] chats is about to start. */
    fun begin(count: Int) {
        running = true
        stopping = false
        done = 0
        all = count
        words = null
    }

    /** Start the engine (rescanMain in lib/main.dart) and hand it [chats]. */
    fun run(owner: Service, chats: List<Map<String, Any>>) {
        service = owner
        val app = owner.applicationContext
        try {
            val started = FlutterEngine(app)
            val messenger = started.dartExecutor.binaryMessenger
            val line = MethodChannel(messenger, CHANNEL)
            line.setMethodCallHandler { call, result ->
                when (call.method) {
                    "ready" -> {
                        main.removeCallbacks(startLimit)
                        result.success(chats)
                    }
                    "progress" -> {
                        done = (call.argument<Number>("done") ?: 0).toInt()
                        if (running) showProgress(app)
                        result.success(null)
                    }
                    "done" -> {
                        result.success(null)
                        val title = if (call.argument<Boolean>("complete") == true) {
                            RescanNotes.DONE
                        } else {
                            RescanNotes.STOPPED
                        }
                        finish(app, call.argument<String>("words") ?: "The check ended.", title)
                    }
                    else -> result.notImplemented()
                }
            }
            BackgroundTexts(app, messenger)
            engine = started
            channel = line
            main.postDelayed(startLimit, START_MS)
            val bundle = FlutterInjector.instance().flutterLoader().findAppBundlePath()
            started.dartExecutor.executeDartEntrypoint(
                DartExecutor.DartEntrypoint(bundle, "rescanMain"))
        } catch (e: RuntimeException) {
            Log.w(Sender.TAG, "no engine for the rescan: " + e.javaClass.simpleName)
            finish(app, "The check could not start. Try again.", RescanNotes.STOPPED)
        }
    }

    private val startLimit = Runnable {
        val app = service?.applicationContext ?: return@Runnable
        Log.w(Sender.TAG, "the rescan engine did not start")
        finish(app, "The check could not start. Try again.", RescanNotes.STOPPED)
    }

    /** Stop after the chats Kevin checks now. Before the engine runs: at once. */
    fun stop() {
        if (stopping) return
        stopping = true
        val line = channel
        val app = service?.applicationContext
        if (app != null) showProgress(app)
        if (line == null) {
            if (app != null) finish(app, "Stopped.", RescanNotes.STOPPED)
            return
        }
        line.invokeMethod("stop", null)
    }

    private fun showProgress(app: Context) {
        val title = if (stopping) RescanNotes.STOPPING else "Kevin is checking chats"
        RescanNotes.show(app, RescanNotes.progress(app, title, done, all, canStop = !stopping))
    }

    /** The rescan ended with [text]: show it, end the engine and the service. */
    fun finish(context: Context, text: String, title: String) {
        val app = context.applicationContext
        main.removeCallbacks(startLimit)
        running = false
        words = text
        finishedAt = System.currentTimeMillis()
        val owner = service
        service = null
        // The progress note goes, and the done note has its own id: Android
        // can post its own copy of a detached progress note after ours.
        owner?.stopForeground(Service.STOP_FOREGROUND_REMOVE)
        RescanNotes.endProgress(app)
        RescanNotes.showDone(app, RescanNotes.done(app, title, text))
        // Not inside the engine's own call: end it a moment later.
        main.post {
            engineGone()
            owner?.stopSelf()
        }
    }

    /** The service ended: the engine goes too. */
    fun engineGone() {
        engine?.destroy()
        engine = null
        channel = null
        if (running) {
            running = false
            words = "The check stopped."
            finishedAt = System.currentTimeMillis()
            val app = service?.applicationContext
            service = null
            if (app != null) {
                RescanNotes.endProgress(app)
                RescanNotes.showDone(app, RescanNotes.done(app, RescanNotes.STOPPED, "The check stopped."))
            }
        }
    }
}

/** The rescan's notification: quiet, one at a time. */
object RescanNotes {
    const val ID = 7002

    /** The done note has its own id (see RescanJob.finish). */
    private const val DONE_ID = 7003
    private const val CHANNEL = "rescan"
    const val STOPPING = "Stopping after the chats Kevin checks now"

    /** The note's title when every chat was looked at, and when not. */
    const val DONE = "Spam check done"
    const val STOPPED = "Spam check stopped"

    /** [canStop]: with a Stop button (not while it already stops). */
    fun progress(
        context: Context,
        title: String,
        done: Int,
        all: Int,
        canStop: Boolean = true,
    ): Notification {
        val b = builder(context)
            .setContentTitle(title)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
        if (canStop) {
            val stop = PendingIntent.getService(context, 3,
                Intent(context, RescanService::class.java).setAction(RescanService.ACTION_STOP),
                PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
            b.addAction(0, "Stop", stop)
        }
        if (all > 0) {
            b.setContentText("$done of $all chats").setProgress(all, done, false)
        } else {
            b.setProgress(0, 0, true)
        }
        return b.build()
    }

    fun done(context: Context, title: String, text: String): Notification =
        builder(context)
            .setContentTitle(title)
            .setContentText(text)
            .setStyle(NotificationCompat.BigTextStyle().bigText(text))
            .setAutoCancel(true)
            .build()

    fun showDone(context: Context, n: Notification) = post(context, DONE_ID, n)

    fun endProgress(context: Context) = manager(context).cancel(ID)

    /** A new rescan starts: the last one's done note goes. */
    fun clearDone(context: Context) = manager(context).cancel(DONE_ID)

    fun show(context: Context, n: Notification) = post(context, ID, n)

    private fun post(context: Context, id: Int, n: Notification) {
        try {
            manager(context).notify(id, n)
        } catch (e: RuntimeException) {
            // No right to show notifications: the check still runs.
            Log.w(Sender.TAG, "rescan note not shown: " + e.javaClass.simpleName)
        }
    }

    private fun builder(context: Context): NotificationCompat.Builder {
        manager(context).createNotificationChannel(NotificationChannel(
            CHANNEL, "Spam check of all chats", NotificationManager.IMPORTANCE_LOW))
        val open = PendingIntent.getActivity(context, 4,
            Intent(context, MainActivity::class.java)
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
        return NotificationCompat.Builder(context, CHANNEL)
            .setSmallIcon(R.drawable.ic_stat_text)
            .setPriority(NotificationCompat.PRIORITY_LOW)
            .setContentIntent(open)
    }

    private fun manager(context: Context) =
        context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
}
