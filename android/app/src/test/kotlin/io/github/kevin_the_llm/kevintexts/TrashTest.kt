package io.github.kevin_the_llm.kevintexts

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class TrashTest {
    private val chat = TrashedChat(7, lastSmsId = 40, lastMmsId = 12, lastDate = 90_000, deletedAt = 100_000)

    @Test fun theTextsTheChatHadAreInTheTrash() {
        assertTrue(chat.holds(40, 90_000, isMms = false))
        assertTrue(chat.holds(3, 1_000, isMms = false))
        assertTrue(chat.holds(12, 80_000, isMms = true))
    }

    @Test fun aNewTextIsNotInTheTrash() {
        assertFalse(chat.holds(41, 110_000, isMms = false))
        // Sent before the delete, but it came in after it.
        assertFalse(chat.holds(13, 70_000, isMms = true))
    }

    @Test fun aNewTextWithTheIdOfADeletedOneIsNotInTheTrash() {
        assertFalse(chat.holds(40, 110_000, isMms = false))
    }

    @Test fun aChatWithNoPictureTextsHoldsNone() {
        assertFalse(chat.copy(lastMmsId = 0).holds(1, 1_000, isMms = true))
    }

    @Test fun pictureTextsAreAskedForInSeconds() {
        assertEquals("(_id <= 40 AND date <= 90000)", chat.whereHeld(isMms = false))
        assertEquals("(_id <= 12 AND date <= 90)", chat.whereHeld(isMms = true))
    }

    @Test fun itIsGoneAfter30Days() {
        assertEquals(100_000L + 30L * 86_400_000L, chat.goneAt)
    }

    @Test fun itIsSavedAndReadAgain() {
        assertEquals(chat, TrashedChat.fromSaved(7, chat.toSaved()))
        assertNull(TrashedChat.fromSaved(7, "40 12"))
        assertNull(TrashedChat.fromSaved(7, ""))
    }
}
