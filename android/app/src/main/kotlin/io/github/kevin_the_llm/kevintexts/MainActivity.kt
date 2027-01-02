package io.github.kevin_the_llm.kevintexts

import android.content.Intent
import android.os.Bundle
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private var bridge: TextsBridge? = null
    private var secure: SecureBridge? = null
    private var scan: ScanBridge? = null
    private var serverCa: ServerCaBridge? = null

    /** False when Android builds the screen again from an old intent. */
    private var freshStart = true

    override fun onCreate(savedInstanceState: Bundle?) {
        // After a restore, or from the list of recent apps, the intent is the
        // old one. Acting on it again would open the same chat or fill in the
        // same words a second time.
        freshStart = savedInstanceState == null &&
            (intent.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY) == 0
        super.onCreate(savedInstanceState)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val texts = TextsBridge(this, flutterEngine.dartExecutor.binaryMessenger)
            .also { if (freshStart) it.onIntent(intent) }
        bridge = texts
        secure = SecureBridge(
            applicationContext, flutterEngine.dartExecutor.binaryMessenger, texts::pickedForSecureChat)
        scan = ScanBridge(this, flutterEngine.dartExecutor.binaryMessenger)
        serverCa = ServerCaBridge(applicationContext, flutterEngine.dartExecutor.binaryMessenger)
        // A contact's new name shows on the app icon after the next start.
        val app = applicationContext
        Work.thread.execute { ChatShortcuts(app).showRecent(always = true) }
        // A new text's spam check runs in this engine while it is open.
        SpamRunner.live = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger, "io.github.kevin_the_llm.kevintexts/spam")
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        bridge?.dispose()
        bridge = null
        secure?.dispose()
        secure = null
        scan?.dispose()
        scan = null
        serverCa?.dispose()
        serverCa = null
        SpamRunner.live = null
        super.cleanUpFlutterEngine(flutterEngine)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        // A fresh start does this by itself (TextsBridge).
        if (intent.action == Notifier.FETCH_PICTURES) fetchPictures()
        bridge?.onIntent(intent)
    }

    private fun fetchPictures() {
        val app = applicationContext
        Work.thread.execute {
            try {
                MmsFetch.again(app)
            } catch (e: RuntimeException) {
                ErrorLog(app).add("a picture text was not tried again", e)
            }
        }
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        bridge?.onActivityResult(requestCode, resultCode, data)
        scan?.onActivityResult(requestCode, resultCode, data)
    }

    override fun onRequestPermissionsResult(
        requestCode: Int, permissions: Array<out String>, grantResults: IntArray,
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        bridge?.onPermissionsResult(requestCode)
    }
}
