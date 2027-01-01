package io.github.kevin_the_llm.kevintexts

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class ScheduledSenderTest {
    private fun text(id: Long, sendAt: Long, mayHaveFailed: Boolean = false) =
        ScheduledText(id, 7, listOf("+15550107"), "Hi", sendAt, emptyList(), mayHaveFailed)

    @Test fun onlyTextsWhoseTimeHasComeAreDue() {
        val texts = listOf(text(1, 900), text(2, 1000), text(3, 1001))
        assertEquals(listOf(1L, 2L), ScheduledSender.dueTexts(texts, 1000).map { it.id })
    }

    @Test fun aTextThatMayHaveGoneOutIsNeverSentAgainByItself() {
        val texts = listOf(text(1, 900, mayHaveFailed = true))
        assertEquals(0, ScheduledSender.dueTexts(texts, 1000).size)
        assertNull(ScheduledSender.nextAlarmTime(texts, 1000, 0))
    }

    @Test fun theAlarmIsForTheEarliestText() {
        val texts = listOf(text(1, 5000), text(2, 3000))
        assertEquals(3000L, ScheduledSender.nextAlarmTime(texts, 1000, 60))
    }

    @Test fun aLateTextWaitsOnlyTheGivenTime() {
        val texts = listOf(text(1, 500))
        assertEquals(1060L, ScheduledSender.nextAlarmTime(texts, 1000, 60))
    }
}
