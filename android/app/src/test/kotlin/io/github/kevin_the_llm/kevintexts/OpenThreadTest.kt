package io.github.kevin_the_llm.kevintexts

import org.junit.Assert.assertEquals
import org.junit.Test

class OpenThreadTest {
    private val open = OpenThread()
    private val oldScreen = Any()
    private val newScreen = Any()

    @Test fun anOldScreenThatEndsLateDoesNotCloseTheNewScreensChat() {
        open.set(oldScreen, 5)
        open.set(newScreen, 5)
        open.clear(oldScreen)
        assertEquals(5, open.thread)
        open.set(oldScreen, OpenThread.NONE)
        assertEquals(5, open.thread)
    }

    @Test fun aScreenClosesItsOwnChat() {
        open.set(newScreen, 5)
        open.set(newScreen, OpenThread.NONE)
        assertEquals(OpenThread.NONE, open.thread)
        open.set(newScreen, 6)
        open.clear(newScreen)
        assertEquals(OpenThread.NONE, open.thread)
    }
}
