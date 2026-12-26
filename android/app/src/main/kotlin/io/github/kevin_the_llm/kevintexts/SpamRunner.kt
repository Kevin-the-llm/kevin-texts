// Spam protection for a text that just came: Kevin checks it at once, also
// when the app is closed, and its notification waits a few seconds for him.
// The check itself is the Flutter code (lib/spam.dart): one set of rules.
package io.github.kevin_the_llm.kevintexts

import android.app.job.JobInfo
import android.app.job.JobParameters
import android.app.job.JobScheduler
import android.app.job.JobService
import android.content.ComponentName
import android.content.Context
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.PersistableBundle
import android.util.Log
import io.flutter.FlutterInjector
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.dart.DartExecutor
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.ConcurrentHashMap

/** The notifications of new texts that wait for Kevin's spam check. */
object SpamHold {
    /** A notification waits no longer than this for Kevin. */
    private const val WAIT_MS = 8_000L

    private val main = Handler(Looper.getMainLooper())
    private val holding: MutableSet<Long> = ConcurrentHashMap.newKeySet()

    /** Receivers still held (no job ran): they end at the answer or the limit. */
    private val receivers = ConcurrentHashMap<Long, () -> Unit>()

    /**
     * A text of chat [threadId] was saved. Its notification shows now, or
     * after Kevin's check (at most [WAIT_MS]). Run it on the work thread.
     * [done]: the receiver may end now.
     */
    fun afterSave(context: Context, threadId: Long, done: () -> Unit = {}) {
        val app = context.applicationContext
        // A second text while Kevin checks the first: one notification.
        if (holding.contains(threadId)) {
            done()
            return
        }
        val number = numberToCheck(app, threadId)
        if (number == null) {
            Notifier(app).showThread(threadId)
            done()
            return
        }
        holding.add(threadId)
        main.post {
            // The phone gives the next text only when this receiver ends, so
            // it ends now: the job keeps the app running. With no job, it
            // keeps the app running until Kevin answers or the time is up.
            // Held first: with no job, the answer can come inside start().
            receivers[threadId] = done
            if (SpamJob.start(app, threadId, number)) endReceiver(threadId)
            main.postDelayed({
                timeUp(app, threadId)
                endReceiver(threadId)
            }, WAIT_MS)
        }
    }

    /** The check of chat [threadId] ended (with an answer or not). */
    fun answered(context: Context, threadId: Long) {
        endReceiver(threadId)
        val waited = holding.remove(threadId)
        Work.thread.execute {
            try {
                // It reads the chat's new spam mark.
                if (waited) Notifier(context).showThread(threadId)
                else Notifier(context).refreshThread(threadId)
            } catch (e: RuntimeException) {
                Log.w(Sender.TAG, "a checked text was not shown: " + e.javaClass.simpleName)
            }
        }
    }

    /** End a held receiver one time: the phone then gives the next text. */
    private fun endReceiver(threadId: Long) {
        receivers.remove(threadId)?.invoke()
    }

    /** Kevin is slow: show the notification as it is now. */
    private fun timeUp(context: Context, threadId: Long) {
        if (!holding.remove(threadId)) return
        Work.thread.execute {
            try {
                Notifier(context).showThread(threadId)
            } catch (e: RuntimeException) {
                Log.w(Sender.TAG, "a text was not shown: " + e.javaClass.simpleName)
            }
        }
    }

    /**
     * The number to check, or null if spam protection does not cover this
     * chat now. The same rules as spamCheckMayRun in lib/kevin.dart: the
     * person turned it on, Kevin is on, the chat has one other number, that
     * number is in no contact, and Kevin may check this chat (no answer yet,
     * and tries left: AppSettings.spamOpen).
     */
    private fun numberToCheck(context: Context, threadId: Long): String? {
        val settings = AppSettings(context)
        if (settings.get(AppSettings.SPAM_CHECK) != AppSettings.SPAM_AHEAD) return null
        if (settings.get(AppSettings.KEVIN_OFF) == "on") return null
        if (!settings.spamOpen(threadId)) return null
        val numbers = TextStore(context).recipients(threadId)
        if (numbers.size != 1) return null
        val number = numbers.first()
        return if (Contacts(context).isStranger(number)) number else null
    }
}

/**
 * Keeps the app running while Kevin checks a new text, also when the app is
 * closed. An expedited job starts at once and shows no notification.
 */
class SpamJob : JobService() {
    override fun onStartJob(params: JobParameters): Boolean {
        val threadId = params.extras.getLong(THREAD, -1)
        val number = params.extras.getString(NUMBER)
        if (threadId < 0 || number.isNullOrEmpty()) return false
        val app = applicationContext
        SpamRunner.scan(app, threadId, number) {
            SpamHold.answered(app, threadId)
            jobFinished(params, false)
        }
        return true
    }

    // Android stopped the job: the hold's own time limit shows the text.
    override fun onStopJob(params: JobParameters): Boolean = false

    companion object {
        private const val THREAD = "thread"
        private const val NUMBER = "number"

        /** Jobs of this app for other work must not use ids in this range. */
        private const val FIRST_ID = 0x4000_0000

        /**
         * Start the check of chat [threadId]. Run it on the main thread.
         * False: no job, the check runs only while the app still runs.
         */
        fun start(context: Context, threadId: Long, number: String): Boolean {
            val extras = PersistableBundle()
            extras.putLong(THREAD, threadId)
            extras.putString(NUMBER, number)
            val id = FIRST_ID + Logic.notificationId(threadId) % 0x1000_0000
            val job = JobInfo.Builder(id, ComponentName(context, SpamJob::class.java))
                .setExtras(extras)
            if (Build.VERSION.SDK_INT >= 31) job.setExpedited(true)
            else job.setOverrideDeadline(0)
            val scheduler = context.getSystemService(JobScheduler::class.java)
            val started = try {
                scheduler?.schedule(job.build()) == JobScheduler.RESULT_SUCCESS
            } catch (e: RuntimeException) {
                false
            }
            if (started) return true
            // No job (Android's limit for quick jobs): check while the app
            // still runs anyway.
            SpamRunner.scan(context, threadId, number) { SpamHold.answered(context, threadId) }
            return false
        }
    }
}

/**
 * Asks Flutter for the spam check of one chat, or to give Kevin what he may
 * remember. The open app's engine does
 * it if there is one; else a Flutter engine with no screen starts
 * (spamMain in lib/main.dart) and ends after a short rest. Main thread only.
 */
object SpamRunner {
    private const val CHANNEL = "io.github.kevin_the_llm.kevintexts/spam"

    /** The engine ends after this long with no check. */
    private const val REST_MS = 30_000L

    /** A new engine that does not say "ready" in this time is given up. */
    private const val START_MS = 20_000L

    private val main = Handler(Looper.getMainLooper())

    /** The open app's line (MainActivity sets it). */
    var live: MethodChannel? = null

    private var engine: FlutterEngine? = null
    private var channel: MethodChannel? = null
    private var ready = false
    private var busy = 0
    private val waiting = ArrayList<(MethodChannel?) -> Unit>()
    private val rest = Runnable { stopEngine() }
    private val startLimit = Runnable { giveUpStart() }

    /** Check chat [threadId]. [done] gets the chat's spam mark, or null. */
    fun scan(context: Context, threadId: Long, number: String, done: (String?) -> Unit) {
        val args = mapOf("thread" to threadId, "number" to number)
        askFlutter(context, "scan", args) { answer -> done(answer as? String) }
    }

    /**
     * Give Kevin the new texts of the chats he may remember (MemoryJob).
     * [done] gets false if it has to be tried again later.
     */
    fun remember(context: Context, done: (Boolean) -> Unit) {
        askFlutter(context, "remember", null) { answer -> done(answer == true) }
    }

    /** Ask the open app, or the engine with no screen. Null: no answer. */
    private fun askFlutter(context: Context, method: String, args: Any?, done: (Any?) -> Unit) {
        val open = live
        if (open != null) {
            ask(open, method, args, done)
            return
        }
        busy++
        main.removeCallbacks(rest)
        withEngine(context) { line ->
            val finish = { answer: Any? ->
                busy--
                if (busy == 0) main.postDelayed(rest, REST_MS)
                done(answer)
            }
            if (line == null) finish(null) else ask(line, method, args, finish)
        }
    }

    private fun ask(line: MethodChannel, method: String, args: Any?, done: (Any?) -> Unit) {
        line.invokeMethod(method, args, object : MethodChannel.Result {
            override fun success(result: Any?) = done(result)
            override fun error(code: String, message: String?, details: Any?) = done(null)
            override fun notImplemented() = done(null)
        })
    }

    /** Run [job] with the engine's line when it is ready (null: it failed). */
    private fun withEngine(context: Context, job: (MethodChannel?) -> Unit) {
        val line = channel
        if (line != null && ready) {
            job(line)
            return
        }
        waiting.add(job)
        if (engine != null) return
        try {
            startEngine(context.applicationContext)
        } catch (e: RuntimeException) {
            Log.w(Sender.TAG, "no engine for the spam check: " + e.javaClass.simpleName)
            stopEngine()
        }
    }

    private fun startEngine(app: Context) {
        val started = FlutterEngine(app)
        val messenger = started.dartExecutor.binaryMessenger
        val line = MethodChannel(messenger, CHANNEL)
        line.setMethodCallHandler { call, result ->
            if (call.method != "ready") return@setMethodCallHandler result.notImplemented()
            result.success(null)
            ready = true
            main.removeCallbacks(startLimit)
            runWaiting(line)
        }
        BackgroundTexts(app, messenger)
        engine = started
        channel = line
        main.postDelayed(startLimit, START_MS)
        val bundle = FlutterInjector.instance().flutterLoader().findAppBundlePath()
        started.dartExecutor.executeDartEntrypoint(
            DartExecutor.DartEntrypoint(bundle, "spamMain"))
    }

    private fun runWaiting(line: MethodChannel?) {
        val jobs = ArrayList(waiting)
        waiting.clear()
        for (job in jobs) job(line)
    }

    private fun giveUpStart() {
        Log.w(Sender.TAG, "the spam check engine did not start")
        stopEngine()
    }

    private fun stopEngine() {
        main.removeCallbacks(rest)
        main.removeCallbacks(startLimit)
        engine?.destroy()
        engine = null
        channel = null
        ready = false
        // Jobs that still wait get no answer.
        runWaiting(null)
    }
}

/**
 * The few text calls that the spam check needs, for the engine with no
 * screen. The open app has the full TextsBridge; this one has no activity.
 */
class BackgroundTexts(private val context: Context, messenger: BinaryMessenger) :
    MethodChannel.MethodCallHandler {

    private val main = Handler(Looper.getMainLooper())

    init {
        MethodChannel(messenger, "io.github.kevin_the_llm.kevintexts/texts").setMethodCallHandler(this)
        // Kevin's connection in this engine needs the server CA too.
        ServerCaBridge(context, messenger)
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        val thread = (call.argument<Number>("thread") ?: -1).toLong()
        val ticket = (call.argument<Number>("ticket") ?: 0).toLong()
        when (call.method) {
            "setting" -> result.success(AppSettings(context).get(call.argument<String>("key") ?: ""))
            "setSetting" -> {
                AppSettings(context).set(call.argument<String>("key") ?: "", call.argument<String>("value"))
                result.success(null)
            }
            "claimSpam" -> result.success(AppSettings(context).claimSpam(thread))
            "releaseSpam" -> result.success(AppSettings(context).releaseSpam(thread, ticket))
            "answerSpam" -> result.success(
                AppSettings(context).answerSpam(thread, ticket, call.argument<String>("mark") ?: ""))
            "spamOpen" -> result.success(AppSettings(context).spamOpen(thread))
            "isStranger" -> later(result) {
                Contacts(context).isStranger(call.argument<String>("number") ?: "")
            }
            "messages" -> later(result) {
                val limit = (call.argument<Number>("limit") ?: 200).toInt()
                TextStore(context).messages(thread, limit).map { TextStore.toMap(it) }
            }
            "firstIncoming" -> later(result) {
                val limit = (call.argument<Number>("limit") ?: 5).toInt()
                TextStore(context).firstIncoming(thread, limit).map { TextStore.toMap(it) }
            }
            "memoryChats" -> later(result) { TextStore(context).memoryChats() }
            "setArchived" -> {
                val date = (call.argument<Number>("date"))?.toLong()
                Archive(context).change(call.argument<String>("key") ?: "", date)
                result.success(null)
            }
            "logSpam" -> {
                SpamLog(context).add(thread, call.argument<String>("event") ?: "")
                result.success(null)
            }
            "resetSpam" -> result.success(AppSettings(context).resetSpam(thread))
            "setPinned" -> {
                val key = call.argument<String>("key") ?: ""
                Pins(context).setPinned(key, call.argument<Boolean>("on") ?: false)
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    /** Run [job] on the read thread and answer on the main thread. */
    private fun later(result: MethodChannel.Result, job: () -> Any?) {
        Work.read.execute {
            try {
                val value = job()
                main.post { result.success(value) }
            } catch (e: Exception) {
                Log.w(Sender.TAG, "spam check read failed: " + e.javaClass.simpleName)
                main.post { result.error("failed", e.javaClass.simpleName, null) }
            }
        }
    }
}
