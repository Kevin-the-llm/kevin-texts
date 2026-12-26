package io.github.kevin_the_llm.securebox;

import java.util.ArrayDeque;
import java.util.Queue;

import io.flutter.plugin.common.MethodChannel;

/**
 * Lets one Flutter engine at a time do work that the others must not do at the
 * same moment. All of this runs on the main thread, so it needs no lock itself.
 */
final class Turns {
    private static final Queue<Waiter> waiting = new ArrayDeque<>();

    /** Whose turn it is, or null when nobody has one. */
    private static SecureBoxPlugin holder;

    private Turns() {}

    /** Answers result when it is the engine's turn: now, or after the others. */
    static void take(SecureBoxPlugin engine, MethodChannel.Result result) {
        waiting.add(new Waiter(engine, result));
        startNext();
    }

    static void end(SecureBoxPlugin engine) {
        if (holder != engine) {
            return;
        }
        holder = null;
        startNext();
    }

    /** An engine that closes in its turn would keep all the others waiting. */
    static void leave(SecureBoxPlugin engine) {
        waiting.removeIf(waiter -> waiter.engine == engine);
        end(engine);
    }

    private static void startNext() {
        if (holder != null || waiting.isEmpty()) {
            return;
        }
        Waiter next = waiting.remove();
        holder = next.engine;
        next.result.success(null);
    }

    private static final class Waiter {
        final SecureBoxPlugin engine;
        final MethodChannel.Result result;

        Waiter(SecureBoxPlugin engine, MethodChannel.Result result) {
            this.engine = engine;
            this.result = result;
        }
    }
}
