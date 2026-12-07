package io.github.kevin_the_llm.kevintexts

import java.io.File
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

class SendFileTest {
    @get:Rule val dir = TemporaryFolder()

    private fun file(max: Int = 200) = SendFile(File(dir.root, "send_log.txt"), max)

    @Test fun whatIsWrittenIsReadBackAlsoByANewObject() {
        assertTrue(file().add("s:12:4", 1000, "{\"code\":4, \"x\":\"a b\"}"))
        assertTrue(file().add("m:7:-2", 2000, "{}"))
        val entries = file().read()
        assertEquals(listOf("s:12:4", "m:7:-2"), entries.map { it.key })
        assertEquals("{\"code\":4, \"x\":\"a b\"}", entries[0].json)
        assertEquals(1000, entries[0].at)
    }

    @Test fun thePartsOfALongTextCountUpOnOneLine() {
        val history = file()
        for (part in 0 until 6) history.add("s:12:2", 1000L + part, "{}")
        assertEquals(listOf(6), history.read().map { it.times })
        // Another code, or much later (a new text can get an old id): a new line.
        history.add("s:12:4", 2000, "{}")
        history.add("s:12:4", 2000 + 6 * 60 * 1000, "{}")
        assertEquals(listOf(6, 1, 1), history.read().map { it.times })
    }

    @Test fun textsWithNoRowAreNeverOneLine() {
        val history = file()
        history.add("s:0:-4", 1000, "{}")
        history.add("s:0:-4", 1001, "{}")
        assertEquals(2, history.read().size)
    }

    @Test fun onlyTheNewestAreKept() {
        val history = file(3)
        for (id in 1..5) history.add("s:$id:4", 1000L + id, "{}")
        assertEquals(listOf("s:3:4", "s:4:4", "s:5:4"), history.read().map { it.key })
    }

    @Test fun aDamagedLineIsLeftOutAndTheRestStay() {
        val history = file()
        history.add("s:1:4", 1000, "{}")
        File(dir.root, "send_log.txt").appendText("broken\n\ns:2:4 x 1 {}\n")
        history.add("s:3:4", 2000, "{}")
        assertEquals(listOf("s:1:4", "s:3:4"), history.read().map { it.key })
    }

    @Test fun onlyThePictureTextsWithNoAnswerNewestAreFound() {
        val history = file()
        history.add("m:7:-2", 1000, "{}")
        history.add("m:8:-2", 1001, "{}")
        history.add("m:8:5", 1002, "{}")
        history.add("s:9:-2", 1003, "{}")
        history.add("m:0:-2", 1004, "{}")
        assertEquals(setOf(7L), SendFile.noAnswer(history.read()))
    }

    @Test fun aFileFarTooBigIsEmptyAndTheNextLineReplacesIt() {
        val bigLine = "s:1:4 1000 1 " + "a".repeat(2 * 1024 * 1024)
        File(dir.root, "send_log.txt").writeText(bigLine + "\n")
        assertEquals(0, file().read().size)
        file().add("s:2:4", 2000, "{}")
        assertEquals(listOf("s:2:4"), file().read().map { it.key })
    }

    @Test fun noFileIsAnEmptyHistory() = assertEquals(0, file().read().size)
}
