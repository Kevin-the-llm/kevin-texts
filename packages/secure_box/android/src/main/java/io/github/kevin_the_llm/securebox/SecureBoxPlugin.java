package io.github.kevin_the_llm.securebox;

import android.os.Handler;
import android.os.Looper;

import androidx.annotation.NonNull;

import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;

import io.flutter.embedding.engine.plugins.FlutterPlugin;
import io.flutter.plugin.common.MethodCall;
import io.flutter.plugin.common.MethodChannel;

/** Connects lib/secure_box.dart to SecureBox. Keystore work runs off the main thread. */
public final class SecureBoxPlugin implements FlutterPlugin, MethodChannel.MethodCallHandler {
    private static final String CHANNEL = "io.github.kevin_the_llm/secure_box";

    private final ExecutorService worker = Executors.newSingleThreadExecutor();
    private final Handler mainThread = new Handler(Looper.getMainLooper());
    private MethodChannel channel;
    private SecureBox box;

    @Override
    public void onAttachedToEngine(@NonNull FlutterPluginBinding binding) {
        box = new SecureBox(binding.getApplicationContext());
        channel = new MethodChannel(binding.getBinaryMessenger(), CHANNEL);
        channel.setMethodCallHandler(this);
    }

    @Override
    public void onDetachedFromEngine(@NonNull FlutterPluginBinding binding) {
        Turns.leave(this);
        channel.setMethodCallHandler(null);
        worker.shutdown();
    }

    @Override
    public void onMethodCall(@NonNull MethodCall call, @NonNull MethodChannel.Result result) {
        switch (call.method) {
            case "takeTurn":
                Turns.take(this, result);
                break;
            case "endTurn":
                Turns.end(this);
                result.success(null);
                break;
            default:
                worker.execute(() -> answer(call, result));
        }
    }

    /** Does one call and replies on the main thread, as Flutter requires. */
    private void answer(MethodCall call, MethodChannel.Result result) {
        try {
            Object value = run(call);
            mainThread.post(() -> result.success(value));
        } catch (UnsupportedOperationException notImplemented) {
            mainThread.post(result::notImplemented);
        } catch (Exception error) {
            mainThread.post(() -> result.error("secure_box", error.toString(), null));
        }
    }

    private Object run(MethodCall call) throws Exception {
        String key = call.argument("key");
        switch (call.method) {
            case "read":
                return box.read(key);
            case "write":
                box.write(key, call.argument("value"));
                return null;
            case "delete":
                box.delete(key);
                return null;
            case "deleteAll":
                box.deleteAll();
                return null;
            default:
                throw new UnsupportedOperationException(call.method);
        }
    }
}
