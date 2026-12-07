package io.github.kevin_the_llm.kevintexts

import org.junit.Assert.assertEquals
import org.junit.Test

class ChangeWatchTest {
    private val heard = ArrayList<String>()
    private val watch = ChangeWatch()
    private val old = watcher("old")
    private val new = watcher("new")

    private fun watcher(name: String) = ChangeWatcher(
        changed = { what -> heard.add("$name $what") },
        typing = { room, users -> heard.add("$name $room $users") },
    )

    private fun startBothAndStop(ended: ChangeWatcher) {
        watch.start(old)
        watch.start(new)
        watch.stop(ended)
        watch.changed("rooms")
        watch.typing("!a", listOf("b"))
    }

    @Test fun anOldScreenThatEndsLateDoesNotStopTheNewOne() {
        startBothAndStop(old)
        assertEquals(listOf("new rooms", "new !a [b]"), heard)
    }

    @Test fun anOldScreenThatStaysStillHearsAfterTheNewOneEnds() {
        startBothAndStop(new)
        assertEquals(listOf("old rooms", "old !a [b]"), heard)
    }

    @Test fun aScreenThatStartsTwiceHearsOnceAndEndsAtOnce() {
        watch.start(old)
        watch.start(old)
        watch.changed("rooms")
        assertEquals(listOf("old rooms"), heard)
        watch.stop(old)
        watch.changed("rooms")
        assertEquals(listOf("old rooms"), heard)
    }
}
