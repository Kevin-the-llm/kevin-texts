package io.github.kevin_the_llm.kevintexts

import android.app.Activity
import android.content.Intent
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/** Lets a Flutter screen ask for one QR code scan ([ScanActivity]). */
class ScanBridge(private val activity: Activity, messenger: BinaryMessenger) :
    MethodChannel.MethodCallHandler {

    private val methods = MethodChannel(messenger, "io.github.kevin_the_llm.kevintexts/scan")
    private var waiting: MethodChannel.Result? = null

    init {
        methods.setMethodCallHandler(this)
    }

    fun dispose() {
        methods.setMethodCallHandler(null)
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        if (call.method != "scan") {
            result.notImplemented()
            return
        }
        // A second ask while the camera is open ends the first with "nothing".
        waiting?.success(null)
        waiting = result
        activity.startActivityForResult(Intent(activity, ScanActivity::class.java), ASK_SCAN)
    }

    /** The scanned text for the screen that asked, or null if the person went back. */
    fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (requestCode != ASK_SCAN) return
        var text: String? = null
        if (resultCode == Activity.RESULT_OK) text = data?.getStringExtra(ScanActivity.EXTRA_TEXT)
        waiting?.success(text)
        waiting = null
    }

    companion object {
        const val ASK_SCAN = 7301
    }
}
