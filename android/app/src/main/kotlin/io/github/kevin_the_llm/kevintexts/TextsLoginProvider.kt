package io.github.kevin_the_llm.kevintexts

import android.content.Context
import io.flutter.FlutterInjector
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.dart.DartExecutor
import io.github.kevin_the_llm.sharedlogin.LoginProvider

/**
 * Lets the other Kevin apps on this phone use this app's Kevin login. When the
 * app is open, its own Dart code answers. Else this starts lendLoginMain in
 * lib/main.dart, which has no screen.
 */
class TextsLoginProvider : LoginProvider() {
    private var engine: FlutterEngine? = null

    override fun startEngine(context: Context) {
        if (engine != null) return
        val started = FlutterEngine(context.applicationContext)
        // Kevin's connection in this engine needs the server CA too.
        ServerCaBridge(context.applicationContext, started.dartExecutor.binaryMessenger)
        val bundle = FlutterInjector.instance().flutterLoader().findAppBundlePath()
        started.dartExecutor.executeDartEntrypoint(
            DartExecutor.DartEntrypoint(bundle, "lendLoginMain"))
        engine = started
    }
}
