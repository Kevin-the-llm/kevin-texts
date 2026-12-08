package io.github.kevin_the_llm.kevintexts

import java.util.concurrent.CopyOnWriteArrayList

/** One screen that wants to hear about secure chat changes. */
class ChangeWatcher(
    val changed: (what: String) -> Unit,
    val typing: (room: String, users: List<String>) -> Unit,
)

/**
 * The screens that hear about changes. Usually one. Two for a moment after
 * Back and a quick reopen (the old screen ends after the new one starts), and
 * two for longer when another app opens its own copy of the screen.
 */
class ChangeWatch {
    private val watchers = CopyOnWriteArrayList<ChangeWatcher>()

    fun start(watcher: ChangeWatcher) { watchers.addIfAbsent(watcher) }

    fun stop(watcher: ChangeWatcher) { watchers.remove(watcher) }

    fun changed(what: String) {
        for (watcher in watchers) watcher.changed(what)
    }

    fun typing(room: String, users: List<String>) {
        for (watcher in watchers) watcher.typing(room, users)
    }
}
