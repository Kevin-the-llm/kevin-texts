package io.github.kevin_the_llm.kevintexts

import android.Manifest
import android.app.Activity
import android.app.KeyguardManager
import android.app.role.RoleManager
import android.content.Intent
import android.content.pm.PackageManager
import android.database.ContentObserver
import android.hardware.biometrics.BiometricManager
import android.hardware.biometrics.BiometricPrompt
import android.net.Uri
import android.os.Build
import android.os.CancellationSignal
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import android.provider.Telephony
import android.util.Log
import android.view.WindowManager
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/**
 * The one line between the Flutter screens and the phone's texts
 * (lib/texts.dart is the other end). Flutter asks; this answers from the
 * text store on the background thread.
 */
class TextsBridge(private val activity: Activity, messenger: BinaryMessenger) :
    MethodChannel.MethodCallHandler, EventChannel.StreamHandler {

    private val main = Handler(Looper.getMainLooper())
    private val methods = MethodChannel(messenger, "io.github.kevin_the_llm.kevintexts/texts")
    private val changes = EventChannel(messenger, "io.github.kevin_the_llm.kevintexts/changes")
    private var sink: EventChannel.EventSink? = null
    private var roleAnswer: MethodChannel.Result? = null
    private var permissionAnswer: MethodChannel.Result? = null
    private var launch: Map<String, Any?>? = null
    private var pictureAnswer: MethodChannel.Result? = null
    private var pictureForSecureChat = false
    private var unlockAnswer: MethodChannel.Result? = null

    /** Pictures the person chose and has not sent yet, ready to send. */
    private val picked = java.util.concurrent.ConcurrentHashMap<Int, Attachment>()
    private var nextToken = 1

    /** Plays voice messages. Used only on Work.read. */
    private val sounds = SoundPlayer(activity.applicationContext)

    /** Records a voice message. Used only on Work.read. */
    private val recorder = VoiceRecorder(activity.applicationContext)
    private var microphoneAnswer: MethodChannel.Result? = null

    private val tell = Runnable { sink?.success(null) }
    private val observer = object : ContentObserver(main) {
        override fun onChange(selfChange: Boolean) {
            // Many small changes come at once. Tell Flutter one time.
            main.removeCallbacks(tell)
            main.postDelayed(tell, 150)
        }
    }

    private val scheduledChanged = Runnable { main.post(tell) }

    init {
        methods.setMethodCallHandler(this)
        ScheduledTexts.watchers.add(scheduledChanged)
        changes.setStreamHandler(this)
        // A copy for another app is not kept past the visit it was opened in.
        // Nor is a recording that the app was stopped in the middle of.
        Work.read.execute {
            forgetViewCopies()
            recorder.cancel()
        }
        // On Work.media, so it never runs while a video is being encoded.
        Work.media.execute { Videos(activity).forgetLeftoverEncodes() }
        // A send report is lost if the phone restarts or the app is stopped
        // in the middle of a send. Do not show "Sending" for ever.
        val app = activity.applicationContext
        Work.thread.execute {
            try {
                val n = TextStore(app).failStaleOutgoing(System.currentTimeMillis())
                if (n > 0) Log.i(Sender.TAG, "texts that never went out: " + n)
                // And try again to fetch a picture text that is still waiting.
                if (granted(Manifest.permission.READ_SMS)) {
                    MmsFetch.again(app)
                    // And clear the copies the old fetch-again bug saved.
                    if (isDefault()) MmsFetch.dropCopies(app)
                }
            } catch (e: RuntimeException) {
                // No permission yet, or no text store. Nothing to tidy.
                Log.i(Sender.TAG, "no tidy of old sends: " + e.javaClass.simpleName)
            }
        }
        // Android drops the alarm when the person stops the app in the phone's
        // settings. Send what is late, and set it again.
        Work.thread.execute {
            try {
                ScheduledSender(app).sendDue()
            } catch (e: Exception) {
                Log.w(Sender.TAG, "scheduled texts not looked at: " + e.javaClass.simpleName)
                ErrorLog(app).add("scheduled texts not looked at", e)
            }
        }
        // The app can be stopped before every notification followed the
        // "Hide words" choice. Finish that now.
        Work.thread.execute {
            try {
                Notifier(app).refreshThreads()
            } catch (e: RuntimeException) {
                Log.w(Sender.TAG, "no check of notifications: " + e.javaClass.simpleName)
            }
        }
    }

    /** Delete the copies of videos and files that other apps opened. */
    private fun forgetViewCopies() {
        Videos(activity).forgetViewCopies()
        AttachedFiles(activity).forgetViewCopies()
    }

    fun dispose() {
        Work.read.execute {
            sounds.stop()
            recorder.cancel()
        }
        Notifier.openThread.clear(this)
        ScheduledTexts.watchers.remove(scheduledChanged)
        methods.setMethodCallHandler(null)
        changes.setStreamHandler(null)
        onCancel(null)
    }

    override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
        sink = events
        try {
            activity.contentResolver.registerContentObserver(TextStore.ALL, true, observer)
        } catch (e: SecurityException) {
            // No permission yet. The screens ask again after it is given.
        }
    }

    override fun onCancel(arguments: Any?) {
        sink = null
        main.removeCallbacks(tell)
        activity.contentResolver.unregisterContentObserver(observer)
    }

    private fun granted(permission: String) =
        activity.checkSelfPermission(permission) == PackageManager.PERMISSION_GRANTED

    private fun isDefault(): Boolean {
        if (Build.VERSION.SDK_INT >= 29) {
            val roles = activity.getSystemService(RoleManager::class.java)
            if (roles != null && roles.isRoleHeld(RoleManager.ROLE_SMS)) return true
        }
        return Telephony.Sms.getDefaultSmsPackage(activity) == activity.packageName
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "status" -> result.success(mapOf(
                "isDefault" to isDefault(),
                "canRead" to granted(Manifest.permission.READ_SMS),
                "canSend" to granted(Manifest.permission.SEND_SMS),
                "canContacts" to granted(Manifest.permission.READ_CONTACTS),
                "canNotify" to (Build.VERSION.SDK_INT < 33 ||
                    granted(Manifest.permission.POST_NOTIFICATIONS)),
                "knowsOwnNumber" to OwnNumbers(activity).all().isNotEmpty(),
                "version" to try {
                    activity.packageManager.getPackageInfo(activity.packageName, 0).versionName
                } catch (e: Exception) { null },
            ))
            "setOwnNumber" -> {
                OwnNumbers(activity).save(call.argument<String>("number"))
                result.success(null)
            }
            "waiting" -> background(result) {
                TextStore(activity).waitingMms(System.currentTimeMillis()).size
            }
            "fetchWaiting" -> background(result) { MmsFetch.again(activity) }

            "requestDefault" -> requestDefault(result)
            "requestPermissions" -> requestPermissions(result)
            "takeLaunch" -> {
                result.success(launch)
                launch = null
            }
            "threads" -> {
                val limit = (call.argument<Number>("limit"))?.toInt()
                listThreads(result, limit?.coerceIn(1, 500))
            }
            "messages" -> {
                val thread = (call.argument<Number>("thread") ?: -1).toLong()
                val limit = (call.argument<Number>("limit") ?: 200).toInt()
                background(result, Work.read) {
                    TextStore(activity).messages(thread, limit).map { TextStore.toMap(it) }
                }
            }
            "chatsWithWords" -> {
                val words = (call.argument<String>("words") ?: "").trim()
                background(result, Work.search) {
                    if (words.isEmpty()) emptyList()
                    else TextStore(activity).threadsWithWords(words).toList()
                }
            }
            "textsWithWords" -> {
                val thread = (call.argument<Number>("thread") ?: -1).toLong()
                val words = (call.argument<String>("words") ?: "").trim()
                background(result, Work.read) {
                    if (words.isEmpty()) emptyList()
                    else TextStore(activity).textsWithWords(thread, words).map { TextStore.toMap(it) }
                }
            }
            "send" -> {
                val to = (call.argument<List<*>>("addresses") ?: emptyList<Any>())
                    .filterIsInstance<String>()
                val body = call.argument<String>("body") ?: ""
                val tokens = (call.argument<List<*>>("pictures") ?: emptyList<Any>())
                    .filterIsInstance<Number>().map { it.toInt() }
                val thread = (call.argument<Number>("thread") ?: -1).toLong()
                background(result) {
                    val sender = Sender(activity.applicationContext)
                    val pictures = tokens.mapNotNull { picked[it] }
                    val sim = Sims(activity).ofChat(thread)
                    val ok = when {
                        pictures.size != tokens.size -> false
                        pictures.size > 1 && pictures.any { it.goesAlone } -> false
                        // One person and only words: a plain text.
                        to.size == 1 && pictures.isEmpty() -> sender.send(to[0], body, sim) != null
                        else -> sender.sendMms(to, body, pictures, sim)
                    }
                    if (ok) tokens.forEach { picked.remove(it) }
                    if (ok && thread >= 0) offerInShareMenu(thread)
                    ok
                }
            }
            "chatSims" -> {
                val thread = (call.argument<Number>("thread") ?: -1).toLong()
                background(result, Work.read) { chatSims(thread) }
            }
            "chooseSim" -> {
                val thread = (call.argument<Number>("thread") ?: -1).toLong()
                val sim = (call.argument<Number>("sim") ?: Sims.PHONE_CHOICE).toInt()
                Sims(activity).choose(thread, sim)
                result.success(null)
            }
            "scheduleText" -> scheduleText(call, result)
            "scheduledTexts" -> {
                val thread = call.argument<Number>("thread")?.toLong()
                background(result, Work.read) { scheduledTexts(thread) }
            }
            "moveScheduledText" -> {
                val id = (call.argument<Number>("id") ?: -1).toLong()
                val sendAt = (call.argument<Number>("sendAt") ?: 0).toLong()
                background(result) { moveScheduledText(id, sendAt) }
            }
            "sendScheduledText" -> {
                val id = (call.argument<Number>("id") ?: -1).toLong()
                background(result) { ScheduledSender(activity).sendNow(id) }
            }
            "deleteScheduledText" -> {
                val id = (call.argument<Number>("id") ?: -1).toLong()
                background(result) {
                    val wasThere = ScheduledTexts(activity).remove(id)
                    ScheduledSender(activity).setAlarm()
                    wasThere
                }
            }
            "openBubbleSettings" -> result.success(openBubbleSettings())
            "maySendOnTime" -> result.success(ScheduledSender(activity).mayBeExact())
            "askToSendOnTime" -> result.success(askToSendOnTime())
            "pickPicture" -> pickPicture(result, call.argument<Boolean>("secure") ?: false)
            "pictureLimit" -> background(result, Work.media) { pictureLimit() }
            "keepPicture" -> {
                val bytes = call.argument<ByteArray>("bytes") ?: ByteArray(0)
                background(result, Work.media) { keepForSending(bytes) }
            }
            "keepGif" -> {
                val bytes = call.argument<ByteArray>("bytes") ?: ByteArray(0)
                result.success(keepPicture(Attachment(bytes, Attachment.GIF)))
            }
            "dropPicture" -> {
                picked.remove((call.argument<Number>("token") ?: -1).toInt())
                result.success(null)
            }
            "videoThumb" -> {
                val id = (call.argument<Number>("id") ?: -1).toLong()
                background(result, Work.read) {
                    Videos(activity).thumbnail(Uri.parse("content://mms/part/$id"), 600)
                }
            }
            "forgetViewCopies" -> background(result, Work.read) {
                forgetViewCopies()
                true
            }
            "smallFile" -> {
                val id = (call.argument<Number>("id") ?: -1).toLong()
                background(result, Work.read) { AttachedFiles(activity).smallFile(id) }
            }
            "openFile" -> {
                val id = (call.argument<Number>("id") ?: -1).toLong()
                background(result, Work.read) {
                    AttachedFiles(activity.applicationContext).open(id)
                }
            }
            "soundLength" -> {
                val id = (call.argument<Number>("id") ?: -1).toLong()
                background(result, Work.read) {
                    Videos(activity).durationMs(Uri.parse("content://mms/part/$id"))
                }
            }
            "toggleSound" -> {
                background(result, Work.read) {
                    val sound = soundOf(call)
                    sound != null && sounds.toggle(sound)
                }
            }
            "soundState" -> {
                background(result, Work.read) { soundOf(call)?.let { sounds.state(it.key) } }
            }
            "stopSound" -> background(result, Work.read) {
                sounds.stop()
                true
            }
            "startRecording" -> startRecording(result)
            "finishRecording" -> {
                keepScreenOn(false)
                background(result, Work.read) { finishRecording() }
            }
            "cancelRecording" -> {
                keepScreenOn(false)
                background(result, Work.read) {
                    recorder.cancel()
                    true
                }
            }
            "openVideo" -> {
                val id = (call.argument<Number>("id") ?: -1).toLong()
                background(result, Work.read) {
                    val open = Videos(activity).viewIntent(id) ?: return@background false
                    main.post {
                        try {
                            activity.startActivity(open)
                        } catch (e: RuntimeException) {
                            Log.w(Sender.TAG, "no video player: " + e.javaClass.simpleName)
                        }
                    }
                    true
                }
            }
            "part" -> {
                val id = (call.argument<Number>("id") ?: -1).toLong()
                val side = (call.argument<Number>("side") ?: 600).toInt().coerceIn(64, 2400)
                background(result) {
                    Pictures(activity).forScreen(Uri.parse("content://mms/part/$id"), side)
                }
            }
            "markRead" -> {
                val thread = (call.argument<Number>("thread") ?: -1).toLong()
                background(result) {
                    TextStore(activity).markThreadRead(thread)
                    Notifier(activity).seen(thread)
                    true
                }
            }
            "markUnread" -> {
                val thread = (call.argument<Number>("thread") ?: -1).toLong()
                background(result) { TextStore(activity).markThreadUnread(thread) }
            }
            "deleteThread" -> {
                val thread = (call.argument<Number>("thread") ?: -1).toLong()
                background(result) {
                    // Only here: after deleting texts one by one, a scheduled
                    // text still goes out.
                    ScheduledTexts(activity).removeThread(thread)
                    ScheduledSender(activity).setAlarm()
                    deleteChat(thread)
                    true
                }
            }
            "deleteTexts" -> {
                val thread = (call.argument<Number>("thread") ?: -1).toLong()
                val smsIds = numbers(call, "sms")
                val mmsIds = numbers(call, "mms")
                background(result) { deleteTexts(thread, smsIds, mmsIds) }
            }
            "stars" -> {
                val thread = (call.argument<Number>("thread") ?: -1).toLong()
                result.success(Stars(activity).of(thread))
            }
            "setStar" -> {
                val thread = (call.argument<Number>("thread") ?: -1).toLong()
                val date = call.argument<Number>("date")?.toLong()
                Stars(activity).set(thread, call.argument<String>("text") ?: "", date)
                result.success(null)
            }
            "starredTexts" -> background(result, Work.read) { TextStore(activity).starred() }
            "saveMedia" -> saveMedia(numbers(call, "ids"), result)
            "forwardMedia" -> {
                val pictures = numbers(call, "pictures")
                val videos = numbers(call, "videos")
                // Media, not the text store's thread: a video takes many seconds.
                background(result, Work.media) {
                    ShareIn(activity).forward(pictures, videos, ::keepPicture)
                }
            }
            "deleteMessage" -> {
                val id = (call.argument<Number>("id") ?: -1).toLong()
                val mms = call.argument<Boolean>("mms") ?: false
                background(result) {
                    TextStore(activity).deleteMessage(id, mms)
                    true
                }
            }
            "threadFor" -> {
                val to = (call.argument<List<*>>("addresses") ?: emptyList<Any>())
                    .filterIsInstance<String>().map { it.trim() }.filter { it.isNotEmpty() }.toSet()
                if (to.isEmpty()) result.error("bad_number", "There is no number.", null)
                else background(result) { TextStore(activity).threadIdFor(to) }
            }
            "setOpenThread" -> {
                val thread = (call.argument<Number>("thread") ?: -1).toLong()
                Notifier.openThread.set(this, thread)
                if (thread >= 0) Notifier(activity).seen(thread)
                result.success(null)
            }
            "unlock" -> unlock(result)
            "openLink" -> result.success(openLink(call.argument<String>("url") ?: ""))
            "openCallApp" ->
                result.success(openCallApp(call.argument<String>("number") ?: ""))
            "setSecure" -> {
                // A private chat is on the screen: screenshots and screen
                // recordings of the app show black, and the recent-apps
                // preview is blank (FLAG_SECURE).
                val on = call.argument<Boolean>("on") ?: false
                activity.runOnUiThread {
                    if (on) activity.window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
                    else activity.window.clearFlags(WindowManager.LayoutParams.FLAG_SECURE)
                    result.success(null)
                }
            }
            "isStranger" -> {
                val number = call.argument<String>("number") ?: ""
                background(result, Work.read) { Contacts(activity).isStranger(number) }
            }
            "firstIncoming" -> {
                val thread = (call.argument<Number>("thread") ?: -1).toLong()
                val limit = (call.argument<Number>("limit") ?: 5).toInt()
                background(result, Work.read) {
                    TextStore(activity).firstIncoming(thread, limit).map { TextStore.toMap(it) }
                }
            }
            "blocked" -> background(result) { Blocked(activity).all() }
            "block" -> {
                val number = call.argument<String>("number") ?: ""
                background(result) { Blocked(activity).block(number) }
            }
            "unblock" -> {
                val number = call.argument<String>("number") ?: ""
                background(result) { Blocked(activity).unblock(number); null }
            }
            "setting" -> result.success(AppSettings(activity).get(call.argument<String>("key") ?: ""))
            "setSetting" -> {
                val key = call.argument<String>("key") ?: ""
                AppSettings(activity).set(key, call.argument<String>("value"))
                if (key == AppSettings.LOCK_WORDS) {
                    val app = activity.applicationContext
                    Work.thread.execute { Notifier(app).refreshThreads() }
                }
                result.success(null)
            }
            // Both on one thread, so a read never comes before an earlier save.
            "draft" -> {
                val chatKey = call.argument<String>("chat") ?: ""
                background(result, Work.read) { Drafts(activity).of(chatKey) }
            }
            "setDraft" -> {
                val chatKey = call.argument<String>("chat") ?: ""
                val words = call.argument<String>("words")
                background(result, Work.read) {
                    Drafts(activity).set(chatKey, words)
                    null
                }
            }
            "claimSpam" -> {
                val thread = (call.argument<Number>("thread") ?: -1).toLong()
                result.success(AppSettings(activity).claimSpam(thread))
            }
            "spamOpen" -> {
                val thread = (call.argument<Number>("thread") ?: -1).toLong()
                result.success(AppSettings(activity).spamOpen(thread))
            }
            "releaseSpam" -> {
                val thread = (call.argument<Number>("thread") ?: -1).toLong()
                val ticket = (call.argument<Number>("ticket") ?: 0).toLong()
                result.success(AppSettings(activity).releaseSpam(thread, ticket))
            }
            "answerSpam" -> {
                val thread = (call.argument<Number>("thread") ?: -1).toLong()
                val ticket = (call.argument<Number>("ticket") ?: 0).toLong()
                val mark = call.argument<String>("mark") ?: ""
                result.success(AppSettings(activity).answerSpam(thread, ticket, mark))
            }
            "memoryChats" -> background(result, Work.read) { TextStore(activity).memoryChats() }
            "spamMarks" -> result.success(AppSettings(activity).spamMarks())
            "logSpam" -> {
                val thread = (call.argument<Number>("thread") ?: -1).toLong()
                SpamLog(activity).add(thread, call.argument<String>("event") ?: "")
                result.success(null)
            }
            "logError" -> background(result, Work.read) {
                ErrorLog(activity).add(
                    call.argument<String>("where") ?: "",
                    call.argument<String>("type") ?: "",
                    call.argument<List<String>>("places") ?: emptyList(),
                )
                null
            }
            "debugLog" -> background(result, Work.read) { DebugLog.collect(activity) }
            "versions" -> result.success(mapOf(
                "app" to SendState.appVersion(activity),
                "android" to Build.VERSION.SDK_INT,
            ))
            "shareText" -> result.success(shareText(call.argument<String>("text") ?: ""))
            "startRescan" -> {
                val ids = (call.argument<List<Number>>("ids") ?: emptyList()).map { it.toLong() }
                val numbers = call.argument<List<String>>("numbers") ?: emptyList()
                val ok = ids.size == numbers.size &&
                    RescanService.start(activity, ids.toLongArray(), numbers.toTypedArray())
                result.success(ok)
            }
            "rescanStatus" -> result.success(RescanJob.status())
            "stopRescan" -> {
                RescanService.stop(activity)
                result.success(null)
            }
            "resetSpam" -> {
                val thread = (call.argument<Number>("thread") ?: -1).toLong()
                result.success(AppSettings(activity).resetSpam(thread))
            }
            "reactionLinks" -> {
                val thread = (call.argument<Number>("thread") ?: -1).toLong()
                result.success(ReactionLinks(activity).of(thread))
            }
            "setReactionLink" -> {
                val thread = (call.argument<Number>("thread") ?: -1).toLong()
                ReactionLinks(activity).set(thread, call.argument<String>("link") ?: "",
                    call.argument<String>("value"))
                result.success(null)
            }
            "drawableEmoji" -> {
                val emoji = call.argument<List<String>>("emoji") ?: emptyList()
                background(result, Work.read) {
                    val paint = android.graphics.Paint()
                    emoji.filter { paint.hasGlyph(it) }
                }
            }
            "archived" -> result.success(Archive(activity).all())
            "setArchived" -> {
                val key = call.argument<String>("key") ?: ""
                val date = (call.argument<Number>("date"))?.toLong()
                Archive(activity).change(key, date)
                result.success(null)
            }
            "snoozes" -> result.success(Snoozes(activity).all())
            "setSnoozed" -> {
                val key = call.argument<String>("key") ?: ""
                val until = call.argument<Number>("until")?.toLong()
                Snoozes(activity).set(key, until)
                if (until != null) Notifier(activity).cancelChat(key)
                result.success(null)
            }
            "pins" -> result.success(Pins(activity).order())
            "setPinned" -> {
                val key = call.argument<String>("key") ?: ""
                Pins(activity).setPinned(key, call.argument<Boolean>("on") ?: false)
                // The chat list reads the chats again.
                tell.run()
                result.success(null)
            }
            "chatColors" -> result.success(ChatColors(activity).all())
            "setChatColor" -> {
                val key = call.argument<String>("key") ?: ""
                val color = call.argument<String>("color")
                background(result) {
                    ChatColors(activity).set(key, color)
                    Logic.archivedThread(key)?.let { showNewLook(it) }
                    null
                }
            }
            "groupName" -> {
                val thread = (call.argument<Number>("thread") ?: -1).toLong()
                result.success(GroupNames(activity).of(thread))
            }
            "setGroupName" -> {
                val thread = (call.argument<Number>("thread") ?: -1).toLong()
                val name = call.argument<String>("name")
                background(result) {
                    nameGroup(thread, name)
                    // The chat list reads the chats again.
                    main.post(tell)
                    GroupNames(activity).of(thread)
                }
            }
            "setPinOrder" -> {
                val keys = (call.argument<List<Any?>>("keys") ?: emptyList()).filterIsInstance<String>()
                Pins(activity).setOrder(keys)
                tell.run()
                result.success(null)
            }
            "contacts" -> background(result) { Contacts(activity).all() }
            else -> result.notImplemented()
        }
    }

    /** The phone's SIMs, and the one that a chat's texts go out from now. */
    private fun chatSims(thread: Long): Map<String, Any?> {
        val sims = Sims(activity)
        val chosen = sims.ofChat(thread)
        val current = if (chosen == Sims.PHONE_CHOICE) sims.usual() else chosen
        return mapOf(
            "sims" to sims.all().map { mapOf("id" to it.id, "name" to it.name) },
            "current" to current,
        )
    }

    /** Keep a text on the phone until its time. False: a picture is gone. */
    private fun scheduleText(call: MethodCall, result: MethodChannel.Result) {
        val thread = (call.argument<Number>("thread") ?: -1).toLong()
        val addresses = call.argument<List<String>>("addresses") ?: emptyList()
        val body = call.argument<String>("body") ?: ""
        val tokens = (call.argument<List<Number>>("pictures") ?: emptyList()).map { it.toInt() }
        val sendAt = (call.argument<Number>("sendAt") ?: 0).toLong()
        background(result) {
            val attachments = tokens.mapNotNull { picked[it] }
            if (addresses.isEmpty() || attachments.size != tokens.size) return@background false
            val sim = Sims(activity).ofChat(thread)
            ScheduledTexts(activity).add(thread, addresses, body, attachments, sendAt, sim)
            ScheduledSender(activity).setAlarm()
            for (token in tokens) picked.remove(token)
            true
        }
    }

    /** The scheduled texts of one chat (null: of all chats), for Flutter. */
    private fun scheduledTexts(thread: Long?): List<Map<String, Any?>> {
        val found = ArrayList<Map<String, Any?>>()
        val texts = ScheduledTexts(activity)
        val sims = Sims(activity).all()
        for (text in texts.all()) {
            val textThread = texts.threadOf(text)
            if (thread != null && textThread != thread) continue
            found.add(mapOf(
                "id" to text.id,
                "title" to TextStore(activity).who(textThread).title,
                "body" to text.body,
                "sendAt" to text.sendAt,
                "pictures" to text.attachmentTypes.count { it.startsWith("image/") },
                "videos" to text.attachmentTypes.count { it.startsWith("video/") },
                "voiceMessages" to text.attachmentTypes.count { it.startsWith("audio/") },
                "mayHaveFailed" to text.mayHaveFailed,
                "sim" to sims.firstOrNull { it.id == text.simId }?.name,
            ))
        }
        return found
    }

    /** Give a scheduled text another time. False: it is gone. */
    private fun moveScheduledText(id: Long, sendAt: Long): Boolean {
        val texts = ScheduledTexts(activity)
        val text = texts.find(id) ?: return false
        texts.replace(text.copy(sendAt = sendAt, mayHaveFailed = false))
        ScheduledSender(activity).setAlarm()
        return true
    }

    /**
     * Open the phone's own switch that lets this app wake up at an exact
     * time. False if the phone has no such screen.
     */
    private fun askToSendOnTime(): Boolean {
        if (Build.VERSION.SDK_INT < 31) return false
        val intent = Intent(Settings.ACTION_REQUEST_SCHEDULE_EXACT_ALARM,
            Uri.fromParts("package", activity.packageName, null))
        return try {
            activity.startActivity(intent)
            true
        } catch (e: android.content.ActivityNotFoundException) {
            false
        }
    }

    /**
     * Open the phone's own page that says which chats may float in a bubble.
     * False if the phone has none (before Android 11).
     */
    private fun openBubbleSettings(): Boolean {
        if (Build.VERSION.SDK_INT < 30) return false
        val intent = Intent(Settings.ACTION_APP_NOTIFICATION_BUBBLE_SETTINGS)
            .putExtra(Settings.EXTRA_APP_PACKAGE, activity.packageName)
        return try {
            activity.startActivity(intent)
            true
        } catch (e: android.content.ActivityNotFoundException) {
            false
        }
    }

    private fun numbers(call: MethodCall, name: String): List<Long> =
        (call.argument<List<*>>(name) ?: emptyList<Any>()).filterIsInstance<Number>().map { it.toLong() }

    /** Delete a chat with everything the app keeps about it. On Work.thread. */
    private fun deleteChat(thread: Long) {
        Pins(activity).setPinned(Logic.textKey(thread), false)
        ChatColors(activity).set(Logic.textKey(thread), null)
        // Before the texts go: the widget's title comes from the chat's people.
        nameGroup(thread, null)
        ChatShortcuts(activity.applicationContext).remove(thread)
        ReactionLinks(activity).clear(thread)
        Stars(activity).clear(thread)
        Drafts(activity).forget("t:$thread")
        Snoozes(activity).set(Logic.textKey(thread), null)
        AppSettings(activity).forgetMemory(thread)
        Sims(activity).choose(thread, Sims.PHONE_CHOICE)
        TextStore(activity).deleteThread(thread)
        Notifier(activity).cancel(thread)
        ChatShortcuts(activity.applicationContext).showRecent()
    }

    /**
     * Delete some texts of a chat. True if they were its last ones: Android
     * drops a chat with no texts, so what the app keeps about it goes too.
     * On Work.thread, so no new text can come in between.
     */
    private fun deleteTexts(thread: Long, smsIds: List<Long>, mmsIds: List<Long>): Boolean {
        val store = TextStore(activity)
        val inChat = store.messages(thread, smsIds.size + mmsIds.size + 1).size
        if (inChat <= smsIds.size + mmsIds.size) {
            deleteChat(thread)
            return true
        }
        val allGone = store.deleteTexts(smsIds, mmsIds)
        val textKeys = smsIds.map { "s$it" } + mmsIds.map { "m$it" }
        ReactionLinks(activity).forgetTexts(thread, textKeys.toSet())
        for (textKey in textKeys) Stars(activity).set(thread, textKey, null)
        // Last, so a text that is gone leaves no star or link behind.
        if (!allGone) throw IllegalStateException("texts left")
        return false
    }

    /** What waits for the person's answer about the shared folder (Android 8 and 9). */
    private var saveAnswer: MethodChannel.Result? = null
    private var saveIds: List<Long> = emptyList()

    /** Save pictures and videos to the gallery. Before Android 10 that needs a yes first. */
    private fun saveMedia(partIds: List<Long>, result: MethodChannel.Result) {
        if (Build.VERSION.SDK_INT >= 29 || granted(Manifest.permission.WRITE_EXTERNAL_STORAGE)) {
            background(result, Work.read) { Gallery(activity).saveAll(partIds) }
            return
        }
        if (saveAnswer != null) {
            result.error("busy", "The question is already open.", null)
            return
        }
        saveAnswer = result
        saveIds = partIds
        activity.requestPermissions(arrayOf(Manifest.permission.WRITE_EXTERNAL_STORAGE), ASK_SAVE)
    }

    private fun onSaveAnswer() {
        val result = saveAnswer ?: return
        saveAnswer = null
        if (granted(Manifest.permission.WRITE_EXTERNAL_STORAGE)) saveMedia(saveIds, result)
        else result.success(0)
    }

    /** Name a chat (null: no name), everywhere its title shows. */
    private fun nameGroup(thread: Long, name: String?) {
        val app = activity.applicationContext
        val names = GroupNames(app)
        val before = names.of(thread)
        names.set(thread, name)
        if (names.of(thread) != before) showNewLook(thread)
    }

    /** A chat's name or color changed: show it on its widgets and shortcut. */
    private fun showNewLook(thread: Long) {
        val app = activity.applicationContext
        val who = TextStore(app).who(thread)
        ChatWidget.rename(app, thread, who.title.ifBlank { "No number" })
        ChatShortcuts(app).rename(who)
    }

    /**
     * Callers that wait for a chat list, one group for the full list and one
     * for the quick list. All callers in a group get the next build.
     */
    private class ListAsks {
        val waiting = ArrayList<MethodChannel.Result>()
        var queued = false
    }
    private val fullAsks = ListAsks()
    private val quickAsks = ListAsks()

    /**
     * Build the chat list ([limit]: only the newest chats and the pins).
     * Many changes come at once (a send is two or three), and each asks for
     * the list. They all share ONE build that starts after the newest ask,
     * not one build each. Each kind of list has its own line, so neither
     * waits behind the other or behind the open chat.
     */
    private fun listThreads(result: MethodChannel.Result, limit: Int?) {
        val asks = if (limit == null) fullAsks else quickAsks
        synchronized(asks) {
            asks.waiting.add(result)
            if (asks.queued) return
            asks.queued = true
        }
        (if (limit == null) Work.list else Work.first).execute {
            val waiting = synchronized(asks) {
                asks.queued = false
                ArrayList(asks.waiting).also { asks.waiting.clear() }
            }
            try {
                val t0 = android.os.SystemClock.elapsedRealtime()
                val value = TextStore(activity).threads(limit)
                // Only a count and a time: never a number or words.
                Log.i(Sender.TAG, "chat list: " + value.size + " chats in " +
                    (android.os.SystemClock.elapsedRealtime() - t0) + " ms")
                main.post { waiting.forEach { it.success(value) } }
            } catch (e: SecurityException) {
                main.post { waiting.forEach { it.error("no_permission", "The app may not read texts yet.", null) } }
            } catch (e: Exception) {
                Log.w(Sender.TAG, "chat list failed: " + e.javaClass.simpleName)
                ErrorLog(activity).add("chat list failed", e)
                main.post { waiting.forEach { it.error("failed", e.javaClass.simpleName, null) } }
            }
        }
    }

    private fun background(
        result: MethodChannel.Result,
        on: java.util.concurrent.ExecutorService = Work.thread,
        job: () -> Any?,
    ) {
        on.execute {
            try {
                val value = job()
                main.post { result.success(value) }
            } catch (e: SecurityException) {
                main.post { result.error("no_permission", "The app may not read texts yet.", null) }
            } catch (e: Exception) {
                // Also a file that can't be read: that is not a RuntimeException,
                // and an error that nobody catches here would stop the app.
                Log.w(Sender.TAG, "text store job failed: " + e.javaClass.simpleName)
                ErrorLog(activity).add("text store job failed", e)
                main.post { result.error("failed", e.javaClass.simpleName, null) }
            }
        }
    }

    private fun requestDefault(result: MethodChannel.Result) {
        if (isDefault()) {
            result.success(true)
            return
        }
        if (roleAnswer != null) {
            result.error("busy", "The question is already open.", null)
            return
        }
        val intent = if (Build.VERSION.SDK_INT >= 29) {
            val roles = activity.getSystemService(RoleManager::class.java)
            if (roles == null || !roles.isRoleAvailable(RoleManager.ROLE_SMS)) {
                result.success(false)
                return
            }
            roles.createRequestRoleIntent(RoleManager.ROLE_SMS)
        } else {
            Intent(Telephony.Sms.Intents.ACTION_CHANGE_DEFAULT)
                .putExtra(Telephony.Sms.Intents.EXTRA_PACKAGE_NAME, activity.packageName)
        }
        roleAnswer = result
        try {
            activity.startActivityForResult(intent, ASK_ROLE)
        } catch (e: RuntimeException) {
            roleAnswer = null
            result.success(false)
        }
    }

    /**
     * Open a link from a text, after the person said yes in the app. Only
     * web links and map spots ("geo:"): never an app's own link kinds,
     * which could do things in that app. False if nothing can open it.
     */
    private fun openLink(url: String): Boolean {
        // The app never makes a link with a "\\": Android would read its host
        // differently from the one the app showed.
        if (url.contains('\\')) return false
        val uri = Uri.parse(url.trim())
        val scheme = uri.scheme?.lowercase()
        if (scheme != "http" && scheme != "https" && scheme != "geo") return false
        val intent = Intent(Intent.ACTION_VIEW, uri)
        if (scheme != "geo") intent.addCategory(Intent.CATEGORY_BROWSABLE)
        return try {
            activity.startActivity(intent)
            true
        } catch (e: android.content.ActivityNotFoundException) {
            false
        }
    }

    /** Let the person pick an app to send [text] with. False if the phone has none. */
    private fun shareText(text: String): Boolean {
        val send = Intent(Intent.ACTION_SEND).setType("text/plain").putExtra(Intent.EXTRA_TEXT, text)
        return try {
            activity.startActivity(Intent.createChooser(send, null))
            true
        } catch (e: android.content.ActivityNotFoundException) {
            false
        }
    }

    /**
     * Open the phone's own call app with [number] filled in. ACTION_DIAL
     * needs no permission: the person starts the call there. False if the
     * phone has no call app.
     */
    private fun openCallApp(number: String): Boolean {
        if (number.isBlank()) return false
        val intent = Intent(Intent.ACTION_DIAL, Uri.fromParts("tel", number, null))
        return try {
            activity.startActivity(intent)
            true
        } catch (e: android.content.ActivityNotFoundException) {
            false
        }
    }

    /**
     * Ask the person to prove it is them, before a private chat opens: a
     * fingerprint (or the face, on a phone where that is as strong), or the
     * phone's own PIN, pattern or password. The phone asks; this app never
     * sees a fingerprint or a PIN. Answers "ok", "no", or "noLock" (the
     * phone has no screen lock, so there is nothing to ask for).
     */
    private fun unlock(result: MethodChannel.Result) {
        if (unlockAnswer != null) {
            result.error("busy", "The question is already open.", null)
            return
        }
        val guard = activity.getSystemService(KeyguardManager::class.java)
        if (guard == null || !guard.isDeviceSecure) {
            result.success("noLock")
            return
        }
        unlockAnswer = result
        try {
            // From Android 10. Android 9 has the fingerprint question but
            // not its "or the PIN" part, so 8 and 9 use the PIN screen.
            if (Build.VERSION.SDK_INT >= 29) {
                val prompt = BiometricPrompt.Builder(activity)
                    .setTitle("Open private chat")
                    .setSubtitle("Use your fingerprint or the phone's PIN")
                if (Build.VERSION.SDK_INT >= 30) {
                    prompt.setAllowedAuthenticators(
                        BiometricManager.Authenticators.BIOMETRIC_STRONG or
                            BiometricManager.Authenticators.DEVICE_CREDENTIAL)
                } else {
                    @Suppress("DEPRECATION")
                    prompt.setDeviceCredentialAllowed(true)
                }
                prompt.build().authenticate(CancellationSignal(), activity.mainExecutor,
                    object : BiometricPrompt.AuthenticationCallback() {
                        override fun onAuthenticationSucceeded(r: BiometricPrompt.AuthenticationResult?) =
                            unlocked("ok")
                        // The person closed the question, or tried too many
                        // times. (One wrong finger does not come here: the
                        // phone lets them try again.)
                        override fun onAuthenticationError(code: Int, words: CharSequence?) =
                            unlocked("no")
                    })
            } else {
                @Suppress("DEPRECATION")
                val intent = guard.createConfirmDeviceCredentialIntent("Open private chat", null)
                if (intent == null) unlocked("noLock")
                else activity.startActivityForResult(intent, ASK_UNLOCK)
            }
        } catch (e: Throwable) {
            // Also a part of the phone that is not there (an Error, not an
            // Exception). The chat stays locked; the app does not stop.
            Log.w(Sender.TAG, "the unlock question did not open: " + e.javaClass.simpleName)
            unlocked("no")
        }
    }

    private fun unlocked(answer: String) {
        unlockAnswer?.success(answer)
        unlockAnswer = null
    }

    /** Let the person choose one picture or video. It is made small, kept in
     *  memory under a number, and a little copy goes back for the screen.
     *  [forSecureChat]: pictures only, and not as small as for a text. */
    private fun pickPicture(result: MethodChannel.Result, forSecureChat: Boolean) {
        if (pictureAnswer != null) {
            result.error("busy", "The question is already open.", null)
            return
        }
        val types = if (forSecureChat) arrayOf("image/*") else arrayOf("image/*", "video/*")
        val intent = Intent(Intent.ACTION_GET_CONTENT)
            .setType(if (forSecureChat) "image/*" else "*/*")
            .putExtra(Intent.EXTRA_MIME_TYPES, types)
            .addCategory(Intent.CATEGORY_OPENABLE)
        pictureAnswer = result
        pictureForSecureChat = forSecureChat
        try {
            activity.startActivityForResult(intent, ASK_PICTURE)
        } catch (e: RuntimeException) {
            pictureAnswer = null
            result.success(null)
        }
    }

    private fun onPicture(uri: Uri?) {
        val answer = pictureAnswer ?: return
        pictureAnswer = null
        if (uri == null) {
            answer.success(null)
            return
        }
        val forSecureChat = pictureForSecureChat
        // The picker app could hand back any link, also one to this app's own files.
        if (!OtherAppsLink(activity).mayRead(uri)) {
            answer.error("failed", "link", null)
            return
        }
        // Media, not the text store's thread: a video takes many seconds.
        background(answer, Work.media) {
            if (forSecureChat) return@background pickedForSecure(uri)
            val budget = pictureLimit()
            val type = try {
                activity.contentResolver.getType(uri)
            } catch (e: RuntimeException) {
                null
            }
            if (Logic.sharedKind(type) == SharedKind.VIDEO) {
                ready(Videos(activity).prepare(uri, budget, ::keepPicture))
            } else {
                val pictures = Pictures(activity)
                // Flutter finds out if it moves, and makes it fit.
                val gif = pictures.gif(uri)
                if (gif != null) return@background mapOf("gif" to gif)
                val picture = pictures.forSending(uri, budget)
                    ?: throw IllegalStateException("picture")
                mapOf("token" to keepPicture(picture), "small" to pictures.small(uri, 320, 80))
            }
        }
    }

    /** A picture for a secure chat, for Flutter: its token and little copy. */
    private fun pickedForSecure(uri: Uri): Map<String, Any?> {
        val pictures = Pictures(activity)
        val bytes = pictures.forSecureChat(uri) ?: throw IllegalStateException("picture")
        val token = keepPicture(Attachment(bytes, Attachment.PICTURE))
        return mapOf("token" to token, "small" to pictures.small(uri, 320, 80))
    }

    /** The picked pictures with these tokens, for a secure chat. Null if one is no longer here. */
    fun pickedForSecureChat(tokens: List<Int>): List<ByteArray>? {
        val pictures = ArrayList<ByteArray>()
        for (token in tokens) {
            val attachment = picked[token] ?: return null
            if (attachment.goesAlone) return null
            pictures.add(attachment.bytes)
        }
        return pictures
    }

    /** The most bytes that one picture, GIF or video on its own may have. */
    private fun pictureLimit(): Int =
        Logic.bytesPerPicture(Sender(activity.applicationContext).maxTextBytesOnAnySim(), 1)

    /** A still picture that Flutter already has, such as a sticker from the keyboard. */
    private fun keepForSending(bytes: ByteArray): Map<String, Any?> {
        val picture = Pictures(activity).forSending(bytes, pictureLimit())
            ?: throw IllegalStateException("picture")
        return mapOf("token" to keepPicture(picture), "small" to picture.bytes)
    }

    /** The sound Flutter asks for. Null: it is an unsent one that is gone. */
    private fun soundOf(call: MethodCall): Sound? {
        val id = (call.argument<Number>("id") ?: -1).toLong()
        if (call.argument<Boolean>("unsent") != true) return Sound.ofPart(activity, id)
        val token = id.toInt()
        val recording = picked[token] ?: return null
        return Sound.ofUnsent(token, recording.bytes)
    }

    /**
     * Record a voice message, after the person allowed the microphone. Gives
     * the longest one that fits in a text, or why there is no recording.
     */
    private fun startRecording(result: MethodChannel.Result) {
        if (!granted(Manifest.permission.RECORD_AUDIO)) {
            if (microphoneAnswer != null) {
                result.error("busy", "The question is already open.", null)
                return
            }
            microphoneAnswer = result
            activity.requestPermissions(arrayOf(Manifest.permission.RECORD_AUDIO), ASK_MICROPHONE)
            return
        }
        // The phone would lock in the middle of a long message and end it.
        keepScreenOn(true)
        background(result, Work.read) {
            sounds.stop()
            val limit = Sender(activity.applicationContext).maxTextBytesOnAnySim()
            val budget = Logic.bytesPerPicture(limit, 1)
            val isRecording = recorder.start(budget)
            if (!isRecording) main.post { keepScreenOn(false) }
            mapOf("recording" to isRecording, "longestSeconds" to Logic.longestVoiceSeconds(budget))
        }
    }

    private fun onMicrophoneAnswer() {
        val result = microphoneAnswer ?: return
        microphoneAnswer = null
        if (granted(Manifest.permission.RECORD_AUDIO)) startRecording(result)
        else result.success(mapOf("notAllowed" to true))
    }

    /** The recording for Flutter: its token and length. Null if it is empty. */
    private fun finishRecording(): Map<String, Any?>? {
        val recording = recorder.finish() ?: return null
        val token = keepPicture(Attachment(recording.bytes, Attachment.VOICE))
        return mapOf("token" to token, "lengthMs" to recording.lengthMs)
    }

    private fun keepScreenOn(on: Boolean) {
        val flag = WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON
        if (on) activity.window.addFlags(flag) else activity.window.clearFlags(flag)
    }

    /** A video for Flutter: its token and little picture, or why it can't go. */
    private fun ready(video: PreparedVideo): Map<String, Any?> {
        if (video.tooLong) return mapOf("tooLong" to true, "seconds" to video.longestSeconds)
        val token = video.token ?: throw IllegalStateException("video")
        return mapOf("token" to token, "small" to video.small, "video" to true)
    }

    private fun requestPermissions(result: MethodChannel.Result) {
        if (permissionAnswer != null) {
            result.error("busy", "The question is already open.", null)
            return
        }
        val want = ArrayList<String>()
        for (p in listOf(
            Manifest.permission.READ_SMS, Manifest.permission.SEND_SMS,
            Manifest.permission.RECEIVE_SMS, Manifest.permission.RECEIVE_MMS,
            Manifest.permission.READ_CONTACTS, Manifest.permission.READ_PHONE_STATE,
            Manifest.permission.READ_PHONE_NUMBERS,
        )) if (!granted(p)) want.add(p)
        if (Build.VERSION.SDK_INT >= 33 && !granted(Manifest.permission.POST_NOTIFICATIONS)) {
            want.add(Manifest.permission.POST_NOTIFICATIONS)
        }
        if (want.isEmpty()) {
            result.success(true)
            return
        }
        permissionAnswer = result
        activity.requestPermissions(want.toTypedArray(), ASK_PERMISSIONS)
    }

    fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (requestCode == ASK_PICTURE) {
            onPicture(if (resultCode == Activity.RESULT_OK) data?.data else null)
            return
        }
        if (requestCode == ASK_UNLOCK) {
            unlocked(if (resultCode == Activity.RESULT_OK) "ok" else "no")
            return
        }
        if (requestCode != ASK_ROLE) return
        // The phone says yes with RESULT_OK. Right after that, a question to
        // the phone can still give the old answer, so trust the yes.
        roleAnswer?.success(resultCode == Activity.RESULT_OK || isDefault())
        roleAnswer = null
    }

    fun onPermissionsResult(requestCode: Int) {
        if (requestCode == ASK_SAVE) return onSaveAnswer()
        if (requestCode == ASK_MICROPHONE) return onMicrophoneAnswer()
        if (requestCode != ASK_PERMISSIONS) return
        Contacts.forget()
        permissionAnswer?.success(granted(Manifest.permission.READ_SMS))
        permissionAnswer = null
    }

    /** Why the app was opened: a notification, a "send a text" link, or a share. */
    fun onIntent(intent: Intent?) {
        if (intent != null && isShare(intent)) {
            share(intent)
            return
        }
        val found: Map<String, Any?>? = when (intent?.action) {
            Notifier.OPEN_THREAD -> {
                val thread = intent.getLongExtra(Notifier.THREAD, -1)
                val numbers = intent.getStringArrayExtra(Notifier.NUMBERS)?.toList() ?: emptyList()
                if (thread >= 0) mapOf("thread" to thread, "to" to numbers) else null
            }
            ChatShortcuts.NEW_CHAT -> mapOf("new" to true)
            Intent.ACTION_SENDTO, Intent.ACTION_SEND, Intent.ACTION_VIEW -> {
                val scheme = intent.data?.scheme?.lowercase()
                if (scheme != null && LINKS.contains(scheme)) {
                    val rest = intent.data?.encodedSchemeSpecificPart
                    mapOf(
                        "to" to Logic.addressesFromLink(rest),
                        "body" to (intent.getStringExtra("sms_body")
                            ?: intent.getStringExtra(Intent.EXTRA_TEXT)
                            ?: Logic.bodyFromLink(rest)),
                    )
                } else null
            }
            else -> null
        }
        if (found != null) {
            launch = found
            methods.invokeMethod("launch", null)
        }
    }

    /**
     * A chat the person texts shows as a face in the phone's share menu
     * (Android 10 and newer). Not an archived or spam chat.
     */
    private fun offerInShareMenu(thread: Long) {
        if (Build.VERSION.SDK_INT < 29) return
        if (Archive(activity).all().containsKey("t:$thread")) return
        try {
            val who = TextStore(activity).who(thread)
            if (who.numbers.isNotEmpty()) ChatShortcuts(activity.applicationContext).offerToShare(who)
        } catch (e: RuntimeException) {
            Log.w(Sender.TAG, "no share face for a chat: " + e.javaClass.simpleName)
        }
    }

    /** "Send" with an sms: link is a text to a number. Any other "send" is a share. */
    private fun isShare(intent: Intent): Boolean {
        val scheme = intent.data?.scheme?.lowercase()
        if (scheme != null && LINKS.contains(scheme)) return false
        return ShareIn(activity).isShare(intent)
    }

    /** Read the share in the background, then tell Flutter, as for a link. */
    private fun share(intent: Intent) {
        // Media, not the text store's thread: a video takes many seconds.
        Work.media.execute {
            val found = try {
                ShareIn(activity).read(intent, ::keepPicture)
            } catch (e: Exception) {
                Log.w(Sender.TAG, "a share failed: " + e.javaClass.simpleName)
                mapOf("share" to true, "failed" to 1)
            }
            main.post {
                launch = found
                methods.invokeMethod("launch", null)
            }
        }
    }

    /** Keep a picture that is ready to send, under a new token. The oldest go first when there are too many. */
    private fun keepPicture(attachment: Attachment): Int {
        synchronized(picked) {
            while (picked.size >= MAX_PICKED) {
                val oldest = picked.keys.minOrNull() ?: break
                picked.remove(oldest)
            }
            val token = nextToken++
            picked[token] = attachment
            return token
        }
    }

    companion object {
        private const val ASK_ROLE = 4101
        private const val ASK_PERMISSIONS = 4102
        private const val ASK_PICTURE = 4103
        private const val ASK_UNLOCK = 4104
        private const val ASK_SAVE = 4105
        private const val ASK_MICROPHONE = 4106
        // A share holds up to 5, and a chat can pick 5 more.
        private const val MAX_PICKED = 10
        private val LINKS = setOf("sms", "smsto", "mms", "mmsto")
    }
}
