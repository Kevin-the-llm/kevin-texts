package io.github.kevin_the_llm.kevintexts

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class ErrorLogTest {
    @Test fun anErrorKeepsItsPlacesButNotItsMessage() {
        val places = ErrorLog.codePlaces(IllegalStateException("The door code is 4711"))
        assertTrue(places.first().contains("ErrorLogTest.anErrorKeepsItsPlacesButNotItsMessage:"))
        assertTrue(places.size <= 8)
        assertFalse(places.any { it.contains("4711") })
    }

    @Test fun anErrorWithNoPlacesIsFine() {
        val error = IllegalStateException()
        error.stackTrace = emptyArray()
        assertEquals(emptyList<String>(), ErrorLog.codePlaces(error))
    }
}
