package io.github.kevin_the_llm.kevintexts

import android.content.Context
import android.os.Handler
import android.os.Looper
import android.util.Log
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/** The server's CAs for Flutter (ServerCa), in every engine. */
class ServerCaBridge(private val context: Context, messenger: BinaryMessenger) :
    MethodChannel.MethodCallHandler {

    private val methods = MethodChannel(messenger, "io.github.kevin_the_llm.kevintexts/server_ca")
    private val main = Handler(Looper.getMainLooper())

    init {
        methods.setMethodCallHandler(this)
    }

    fun dispose() {
        methods.setMethodCallHandler(null)
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "read" -> later(result) { describe() }
            "usePhoneCas" -> later(result) {
                ServerCa.setUsesPhoneCas(context, call.argument<Boolean>("on") == true)
                describe()
            }
            else -> result.notImplemented()
        }
    }

    /** The PEMs to trust, their names, and where they come from. */
    private fun describe(): Map<String, Any?> {
        val pems = ArrayList<String>()
        val names = ArrayList<String>()
        for (certificate in ServerCa.trusted(context)) {
            pems.add(ServerCa.toPem(certificate))
            names.add(certificate.subjectX500Principal.name)
        }
        return mapOf(
            "pems" to pems,
            "names" to names,
            "bundled" to (ServerCa.bundled(context) != null),
            "phoneCas" to ServerCa.usesPhoneCas(context),
        )
    }

    /** Run [job] off the main thread: the phone's CA store reads files. */
    private fun later(result: MethodChannel.Result, job: () -> Any?) {
        Work.thread.execute {
            try {
                val value = job()
                main.post { result.success(value) }
            } catch (e: Exception) {
                Log.w(Sender.TAG, "server CA job failed: " + e.javaClass.simpleName)
                main.post { result.error("failed", e.javaClass.simpleName, null) }
            }
        }
    }
}
