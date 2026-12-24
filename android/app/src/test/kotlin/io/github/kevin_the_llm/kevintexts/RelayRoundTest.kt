package io.github.kevin_the_llm.kevintexts

import java.io.IOException
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Test

class RelayRoundTest {
    private val steps = ArrayList<String>()

    @Test fun theScreensHearHomeBeforeTheLongWaitForMail() = runBlocking {
        relayRound(
            send = { steps.add("send") },
            answered = { steps.add("home") },
            waitForMail = { steps.add("wait") },
        )
        assertEquals(listOf("send", "home", "wait"), steps)
    }

    @Test fun aRelayThatDoesNotAnswerIsNotHome() = runBlocking {
        try {
            relayRound(
                send = { throw IOException("no network") },
                answered = { steps.add("home") },
                waitForMail = { steps.add("wait") },
            )
        } catch (e: IOException) {
            steps.add("away")
        }
        assertEquals(listOf("away"), steps)
    }
}
