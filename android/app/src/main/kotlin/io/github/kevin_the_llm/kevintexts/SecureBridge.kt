package io.github.kevin_the_llm.kevintexts

import android.content.Context
import android.os.Handler
import android.os.Looper
import android.util.Log
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.launch

/** The line between the Flutter screens and secure chat (lib/secure.dart). */
class SecureBridge(
    private val context: Context,
    messenger: BinaryMessenger,
    /** The pictures the person picked, by token (TextsBridge). Null if one is no longer there. */
    private val pickedPictures: (List<Int>) -> List<ByteArray>?,
) :
    MethodChannel.MethodCallHandler, EventChannel.StreamHandler {

    private val main = Handler(Looper.getMainLooper())
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    private val methods = MethodChannel(messenger, "io.github.kevin_the_llm.kevintexts/secure")
    private val changes = EventChannel(messenger, "io.github.kevin_the_llm.kevintexts/secure_changes")
    private var sink: EventChannel.EventSink? = null
    private val watcher = ChangeWatcher(
        changed = { what -> main.post { sink?.success(mapOf("what" to what)) } },
        typing = { room, users ->
            main.post { sink?.success(mapOf("what" to "typing", "room" to room, "users" to users)) }
        },
    )

    init {
        methods.setMethodCallHandler(this)
        changes.setStreamHandler(this)
        Secure.watch.start(watcher)
        Secure.start(context)
    }

    fun dispose() {
        methods.setMethodCallHandler(null)
        changes.setStreamHandler(null)
        Secure.watch.stop(watcher)
        scope.cancel()
    }

    override fun onListen(arguments: Any?, events: EventChannel.EventSink?) { sink = events }
    override fun onCancel(arguments: Any?) { sink = null }

    /** Run a secure chat job off the main thread. A [SecureError] carries
     *  words for the person; any other failure gets plain words, never the
     *  library's own text. */
    private fun run(result: MethodChannel.Result, job: suspend () -> Any?) {
        scope.launch {
            try {
                val value = job()
                main.post { result.success(value) }
            } catch (e: SecureError) {
                main.post { result.error("secure", e.message, null) }
            } catch (e: Throwable) {
                // Also an Error (for example a part of the library that does
                // not load): the person gets "did not work", and the app does
                // not stop.
                Log.w("KevinTexts", "secure chat job failed: " + e.javaClass.simpleName)
                main.post { result.error("secure", "That did not work. Try again.", null) }
            }
        }
    }

    private suspend fun send(room: String, call: MethodCall) {
        val tokens = ArrayList<Int>()
        for (token in call.argument<List<*>>("pictures") ?: emptyList<Any>()) {
            if (token is Number) tokens.add(token.toInt())
        }
        val pictures = pickedPictures(tokens) ?: throw SecureError("Choose the picture again.")
        Secure.send(room, call.argument<String>("body") ?: "", pictures)
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        val room = call.argument<String>("room") ?: ""
        when (call.method) {
            "state" -> result.success(mapOf("state" to Secure.state, "me" to Secure.me(),
                "server" to Secure.server(context), "renewDue" to Secure.renewDue()))
            "signIn" -> run(result) {
                Secure.signIn(context,
                    call.argument<String>("server") ?: "",
                    call.argument<String>("kevinToken") ?: "")
                null
            }
            "renew" -> run(result) { Secure.renew(call.argument<String>("kevinToken") ?: ""); null }
            "signOut" -> run(result) { Secure.signOut(context); null }
            "chats" -> run(result) { Secure.chats() }
            "messages" -> run(result) { Secure.messages(room) }
            "chatsWithWords" -> run(result) {
                Secure.chatsWithWords((call.argument<String>("words") ?: "").trim())
            }
            "front" -> { Secure.setFront(room.ifEmpty { null }); result.success(null) }
            "send" -> run(result) { send(room, call); null }
            "picture" -> run(result) { Secure.picture(room, call.argument<String>("id") ?: "") }
            "cancel" -> run(result) { Secure.cancel(room, call.argument<String>("id") ?: ""); null }
            "markRead" -> run(result) { Secure.markRead(room); null }
            "markUnread" -> run(result) { Secure.markUnread(room); null }
            "typing" -> run(result) { Secure.typing(room, call.argument<Boolean>("on") ?: false); null }
            "close" -> { Secure.close(room); result.success(null) }
            "create" -> run(result) {
                Secure.create(
                    (call.argument<List<*>>("users") ?: emptyList<Any>()).filterIsInstance<String>(),
                    call.argument<String>("name"),
                    // Anything but a clear "false" is private: when in doubt, Kevin is off.
                    call.argument<Boolean>("private") != false)
            }
            "setKevin" -> run(result) { Secure.setKevin(room, call.argument<Boolean>("on") ?: false); null }
            "setName" -> run(result) { Secure.setName(room, call.argument<String>("name")) }
            "forget" -> run(result) { Secure.forget(room); null }
            "agents" -> run(result) { Secure.agents() }
            "people" -> run(result) { Secure.people(call.argument<String>("term") ?: "") }
            "safetyNumber" -> run(result) {
                Secure.safetyNumber(room, call.argument<String>("account") ?: "")
            }
            "trustKey" -> run(result) {
                Secure.trustKey(
                    room,
                    call.argument<String>("account") ?: "",
                    call.argument<String>("digits") ?: "",
                )
                null
            }
            else -> result.notImplemented()
        }
    }
}
