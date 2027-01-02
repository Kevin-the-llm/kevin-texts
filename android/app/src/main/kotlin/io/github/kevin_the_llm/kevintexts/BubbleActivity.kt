package io.github.kevin_the_llm.kevintexts

import android.content.Intent
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine

/**
 * One text chat in a floating bubble (Notifier.bubble). Android shows it
 * over other apps and ends it when the bubble closes. lib/bubble.dart draws it.
 *
 * Not a FlutterActivity: there, Back finishes the activity, and Android then
 * takes the bubble away. Here Back goes to Android, which only closes it.
 */
class BubbleActivity : FlutterFragmentActivity() {
    private var bridge: TextsBridge? = null
    private var serverCa: ServerCaBridge? = null

    override fun getDartEntrypointFunctionName(): String = "bubbleMain"

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val messenger = flutterEngine.dartExecutor.binaryMessenger
        // Always: a bubble that Android builds again is still for this chat.
        bridge = TextsBridge(this, messenger).also { it.onIntent(intent) }
        serverCa = ServerCaBridge(applicationContext, messenger)
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        bridge?.dispose()
        bridge = null
        serverCa?.dispose()
        serverCa = null
        super.cleanUpFlutterEngine(flutterEngine)
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        bridge?.onActivityResult(requestCode, resultCode, data)
    }

    override fun onRequestPermissionsResult(
        requestCode: Int, permissions: Array<out String>, grantResults: IntArray,
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        bridge?.onPermissionsResult(requestCode)
    }
}
