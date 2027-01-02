package io.github.kevin_the_llm.kevintexts

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Assert.assertNull
import org.junit.Test

class LogicTest {
    @Test fun numberKeyMatchesTwoWaysOfWritingANumber() {
        assertEquals(Logic.numberKey("+1 555-010-0107"), Logic.numberKey("5550100107"))
        assertEquals("5550100107", Logic.numberKey("(555) 010-0107"))
        // Too short to match safely.
        assertNull(Logic.numberKey("72345"))
        assertNull(Logic.numberKey("Verizon"))
    }

    @Test fun onlyTheSpamSeenSettingMayBeLong() {
        assertEquals(50_000, Logic.settingLimit(Logic.SPAM_SEEN))
        assertEquals(200, Logic.settingLimit("theme"))
    }

    @Test fun oldPictureNoticesAreNotFetched() {
        val now = 1_800_000_000_000L
        val day = 24 * 60 * 60L
        val nowSec = now / 1000
        // New, with no expiry: fetch.
        assertTrue(Logic.canFetchMms(nowSec - day, 0, now))
        // Older than 7 days, with no expiry: do not fetch.
        assertFalse(Logic.canFetchMms(nowSec - 8 * day, 0, now))
        // Expiry as a time of day, past and to come.
        assertFalse(Logic.canFetchMms(nowSec - day, nowSec - 60, now))
        assertTrue(Logic.canFetchMms(nowSec - day, nowSec + 60, now))
        // Expiry as seconds from arrival: 2 days, and 12 hours.
        assertTrue(Logic.canFetchMms(nowSec - day, 2 * day, now))
        assertFalse(Logic.canFetchMms(nowSec - day, day / 2, now))
        // A known expiry wins over the 7-day limit: 8 days old, held for 14.
        assertTrue(Logic.canFetchMms(nowSec - 8 * day, 14 * day, now))
        assertTrue(Logic.canFetchMms(nowSec - 8 * day, nowSec + day, now))
        // No arrival time known: only the expiry counts.
        assertTrue(Logic.canFetchMms(0, 0, now))
    }

    @Test fun aFailedFetchIsTriedAgainAFewTimesOnly() {
        assertEquals(2 * 60_000L, Logic.fetchRetryWait(0))
        assertEquals(60 * 60_000L, Logic.fetchRetryWait(2))
        assertNull(Logic.fetchRetryWait(3))
    }

    @Test fun aFailedFetchSaysWhyAndWhatToDo() {
        // Android's numbers: 8 is no data network, 11 is data turned off.
        assertEquals("no data network, code 8, HTTP 0", Logic.fetchProblem(8, 0))
        assertTrue(Logic.fetchAdvice(8, 0).startsWith("Mobile data is off"))
        assertTrue(Logic.fetchAdvice(11, 0).startsWith("Mobile data is off"))
        assertTrue(Logic.fetchAdvice(2, 0).contains("APN"))
        assertTrue(Logic.fetchAdvice(4, 404).contains("does not have it"))
        assertEquals(Logic.FETCH_ADVICE, Logic.fetchAdvice(4, 500))
        // The reason must pass the error history's filter unchanged.
        val problem = Logic.fetchProblem(4, 404)
        assertEquals(problem, Logic.spamLogWords(problem))
    }

    @Test fun aNoticeWhosePictureIsSavedIsNotFetchedAgain() {
        val saved = listOf(Logic.SavedKey("T1", "http://mmsc/a", savedSec = 2000, sub = 1))
        // Saved after the notice came, by id or by address.
        assertTrue(Logic.alreadySaved("T1", "http://mmsc/x", 1500, 1, saved))
        assertTrue(Logic.alreadySaved("T9", "http://mmsc/a", 2000, 1, saved))
        assertFalse(Logic.alreadySaved("T9", "http://mmsc/x", 1500, 1, saved))
        // An unknown SIM on either side still matches.
        assertTrue(Logic.alreadySaved("T1", null, 1500, -1, saved))
        // An empty id matches nothing.
        assertFalse(Logic.alreadySaved("", null, 1500, 1,
            listOf(Logic.SavedKey("", "", 2000, 1))))
    }

    @Test fun anOlderPictureWithAReusedIdDoesNotDropANewNotice() {
        val old = listOf(Logic.SavedKey("T1", "http://mmsc/a", savedSec = 1000, sub = 1))
        // The notice came after that picture was saved: it is a new picture.
        assertFalse(Logic.alreadySaved("T1", "http://mmsc/a", 1500, 1, old))
        // Same id on the other SIM: not the same picture.
        val otherSim = listOf(Logic.SavedKey("T1", null, savedSec = 2000, sub = 2))
        assertFalse(Logic.alreadySaved("T1", null, 1500, 1, otherSim))
        // No arrival time: never counted as saved.
        assertFalse(Logic.alreadySaved("T1", null, 0, 1,
            listOf(Logic.SavedKey("T1", null, 2000, 1))))
    }

    @Test fun onlyTrueCopiesAreDeletedAndTheFirstIsKept() {
        fun row(id: Long, thread: Long = 9, m: String? = "M1", t: String? = "T1",
                size: Long = 900, sent: Long = 1000) =
            Logic.SavedMms(id, thread, m, t, size, sent)
        val rows = listOf(
            row(30), row(10), row(20),                 // one picture, 3 copies
            row(40, thread = 515),                     // same ids, other chat
            row(50, size = 901),                       // other size
            row(60, sent = 1001),                      // sent at another time
            row(70, m = null, t = "T7"), row(71, m = null, t = "T7"), // by transaction
            row(80, m = null, t = null), row(81, m = null, t = null), // no id: kept
            row(90, sent = 0), row(91, sent = 0),      // no send time: kept
        )
        assertEquals(listOf(20L, 30L, 71L), Logic.extraCopies(rows))
        assertEquals(emptyList<Long>(), Logic.extraCopies(listOf(row(1))))
    }

    @Test fun chatNameIsOnlyAMarkedNotice() {
        assertEquals("Trip plans", Logic.chatNameIn("family.kevin.chat_name:Trip plans"))
        assertNull(Logic.chatNameIn("Trip plans"))
        assertNull(Logic.chatNameIn(" family.kevin.chat_name:x"))
    }

    @Test fun chatNameIsMadeSafe() {
        assertEquals("Trip plans", Logic.cleanChatName("  Trip plans\n"))
        // A mark that turns the text around, and a hidden one.
        assertEquals("a b c", Logic.cleanChatName("a\u202Eb\u200Bc"))
        assertEquals(60, Logic.cleanChatName("x".repeat(500)).length)
        assertEquals("", Logic.cleanChatName(" \u0000\u200B "))
    }

    @Test fun searchedWordsAreNotPatternSigns() {
        assertEquals("%kitchen tap%", Logic.likePattern("kitchen tap"))
        assertEquals("%50\\% o\\_k \\\\%", Logic.likePattern("50% o_k \\"))
        // An accent, and an emoji made of two chars, are one sign each.
        assertEquals("%caf_ _%", Logic.likePattern("café \uD83D\uDE00"))
    }

    @Test fun privateChatShowsNoWordsInTheList() {
        assertEquals("", Logic.secureSnippet(true, "It is a surprise.", false))
        assertEquals("", Logic.secureSnippet(true, "", true))
        assertEquals("On my way", Logic.secureSnippet(false, "On my way", false))
        assertEquals("Look at this", Logic.secureSnippet(false, "Look at this", true))
        assertEquals("Picture", Logic.secureSnippet(false, "", true))
    }

    @Test fun snoozeCountsUntilItsEnd() {
        assertFalse(Logic.isSnoozed(null, 1000))
        assertTrue(Logic.isSnoozed(1001, 1000))
        assertFalse(Logic.isSnoozed(1000, 1000))
        assertTrue(Logic.isSnoozed(Snoozes.ALWAYS, 1000))
    }

    @Test fun secureNoticeRules() {
        // The first look after a start only records.
        assertEquals(Logic.Notice.NONE, Logic.secureNotice(null, 3, false))
        assertEquals(Logic.Notice.SHOW, Logic.secureNotice(1, 2, false))
        assertEquals(Logic.Notice.NONE, Logic.secureNotice(2, 2, false))
        assertEquals(Logic.Notice.NONE, Logic.secureNotice(3, 2, false))
        // On the screen, or all read: no notification stays.
        assertEquals(Logic.Notice.CANCEL, Logic.secureNotice(1, 2, true))
        assertEquals(Logic.Notice.CANCEL, Logic.secureNotice(2, 0, false))
    }

    @Test fun secureNoticeHasNoMessageWords() {
        assertEquals("New secure message" to "From Robin. Open Kevin Texts to read it.",
            Logic.secureNoticeWords("Robin", false))
        assertEquals("New secure message" to "Open Kevin Texts to read it.",
            Logic.secureNoticeWords(" ", false))
        // A private chat does not say who wrote.
        assertEquals("New private message" to "Open Kevin Texts to read it.",
            Logic.secureNoticeWords("Robin", true))
    }

    @Test fun partsJoinInOrder() {
        assertEquals("Hello world", Logic.joinParts(listOf("Hello ", null, "world")))
        assertEquals("", Logic.joinParts(emptyList()))
    }

    @Test fun linkGivesNumbers() {
        assertEquals(listOf("+15550100"), Logic.addressesFromLink("+15550100"))
        assertEquals(listOf("+15550100", "5550101"),
            Logic.addressesFromLink("+15550100, 5550101;+15550100?body=hi"))
        assertEquals(listOf("555 0100"), Logic.addressesFromLink("555%200100"))
        assertEquals(listOf("5550100"), Logic.addressesFromLink("//5550100"))
        assertEquals(emptyList<String>(), Logic.addressesFromLink("?body=hi"))
        assertEquals(emptyList<String>(), Logic.addressesFromLink(null))
    }

    @Test fun linkGivesBody() {
        assertEquals("hi there", Logic.bodyFromLink("5550100?body=hi%20there"))
        assertEquals("a+b", Logic.bodyFromLink("5550100?x=1&BODY=a+b"))
        // An encoded "&" or "?" is part of the words, not a new field.
        assertEquals("Q&A", Logic.bodyFromLink("5550100?body=Q%26A"))
        assertEquals("why? 50%", Logic.bodyFromLink("5550100?body=why%3F%2050%25"))
        assertEquals(listOf("5550100"), Logic.addressesFromLink("5550100?body=a%2C5550199"))
        assertNull(Logic.bodyFromLink("5550100"))
        assertNull(Logic.bodyFromLink("5550100?body="))
        // A broken escape must not crash the app.
        assertEquals("100%", Logic.bodyFromLink("5550100?body=100%"))
    }

    @Test fun oneBadPartFailsTheText() {
        assertEquals(Logic.Outcome.FAILED, Logic.sendOutcome(false, 0, 3))
        assertEquals(Logic.Outcome.WAIT, Logic.sendOutcome(true, 0, 3))
        assertEquals(Logic.Outcome.SENT, Logic.sendOutcome(true, 2, 3))
        assertEquals(Logic.Outcome.SENT, Logic.sendOutcome(true, 0, 1))
    }

    @Test fun recipientIdsParse() {
        assertEquals(listOf(12L, 7L), Logic.recipientIds("12 7"))
        assertEquals(listOf(3L), Logic.recipientIds(" 3  x "))
        assertEquals(emptyList<Long>(), Logic.recipientIds(null))
    }

    @Test fun notificationIdFitsAnInt() {
        assertEquals(5, Logic.notificationId(5))
        assert(Logic.notificationId(Long.MAX_VALUE) >= 0)
    }

    @Test fun pictureIsReadSmallButNotTooSmall() {
        assertEquals(1, Logic.sampleFor(800, 600, 1600))
        assertEquals(2, Logic.sampleFor(4000, 3000, 1600))
        assertEquals(4, Logic.sampleFor(8000, 6000, 1600))
        assertEquals(1, Logic.sampleFor(3199, 100, 1600))
        assertEquals(1, Logic.sampleFor(0, 0, 1600))
        assertEquals(1, Logic.sampleFor(4000, 3000, 0))
    }

    @Test fun pictureFitsInsideTheLimit() {
        assertEquals(Pair(1600, 1200), Logic.fitInside(4000, 3000, 1600))
        assertEquals(Pair(1200, 1600), Logic.fitInside(3000, 4000, 1600))
        assertEquals(Pair(800, 600), Logic.fitInside(800, 600, 1600))
        assertEquals(Pair(1600, 1), Logic.fitInside(100000, 10, 1600))
    }

    @Test fun pictureTextBoxesMapToPlainTextTypes() {
        assertEquals(1, Logic.smsTypeOfMmsBox(1))
        assertEquals(2, Logic.smsTypeOfMmsBox(2))
        assertEquals(4, Logic.smsTypeOfMmsBox(4))
        assertEquals(5, Logic.smsTypeOfMmsBox(5))
        assertEquals(2, Logic.smsTypeOfMmsBox(3))
    }

    @Test fun allPicturesFitInOneText() {
        val total = 1024 * 1024
        assertEquals(total * 9 / 10, Logic.bytesPerPicture(total, 1))
        // Five pictures together stay under the limit.
        assert(Logic.bytesPerPicture(total, 5) * 5 <= total)
        // A phone company with a small limit is obeyed.
        assert(Logic.bytesPerPicture(300 * 1024, 3) * 3 <= 300 * 1024)
        // A broken value from the phone can't make the limit zero or huge.
        assertEquals(Logic.bytesPerPicture(100 * 1024, 1), Logic.bytesPerPicture(0, 1))
        assertEquals(Logic.bytesPerPicture(2 * 1024 * 1024, 1), Logic.bytesPerPicture(Int.MAX_VALUE, 1))
        assertEquals(Logic.bytesPerPicture(total, 1), Logic.bytesPerPicture(total, 0))
    }

    @Test fun aVoiceMessageFitsInOneText() {
        val budget = Logic.bytesPerPicture(1024 * 1024, 1)
        val seconds = Logic.longestVoiceSeconds(budget)
        assert(seconds > 8 * 60)
        val amrBytes = seconds * 50 * 32
        assert(amrBytes < budget)
        // The smallest limit still leaves room for a short message.
        assert(Logic.longestVoiceSeconds(Logic.bytesPerPicture(0, 1)) >= 45)
    }

    @Test fun twoWaysToWriteOneNumber() {
        assert(Logic.sameNumber("+1 555 010 0123", "5550100123"))
        assert(Logic.sameNumber("(555) 010-0123", "555-010-0123"))
        assert(!Logic.sameNumber("5550100123", "5550100124"))
        assert(!Logic.sameNumber("262966", "966"))
        assert(Logic.sameNumber("AMAZON", "AMAZON"))
        assert(!Logic.sameNumber("AMAZON", "BANK"))
    }

    @Test fun initialsMatchTheChatList() {
        assertEquals("SO", Logic.initials("Sam Ortiz"))
        assertEquals("M", Logic.initials("mom"))
        assertEquals("DL", Logic.initials("Dr. Lee Dental"))
        assertEquals("#", Logic.initials("+1 555 0100"))
        assertEquals("#", Logic.initials(""))
        assertEquals("D", Logic.initials("Dana, +15550102"))
    }

    @Test fun avatarColourIsSteady() {
        assertEquals(Logic.avatarIndex("+15550100", 5), Logic.avatarIndex("+15550100", 5))
        assertEquals(0, Logic.avatarIndex("", 5))
        assert(Logic.avatarIndex("+15550100", 5) in 0..4)
        // '1' is 49: 49 % 5 = 4, the same as the Dart side gives.
        assertEquals(4, Logic.avatarIndex("1", 5))
    }

    @Test fun oldPinsGetASteadyOrder() {
        assertEquals(listOf("t:3", "t:12", "t:40"), Logic.pinOrder(null, setOf("40", "3", "12", "x")))
        assertEquals(emptyList<String>(), Logic.pinOrder(null, null))
        // The saved order wins over the old set, and keeps the person's order.
        assertEquals(listOf("t:40", "t:3"), Logic.pinOrder("40,3,40,", setOf("1")))
        assertEquals(emptyList<String>(), Logic.pinOrder("", setOf("1")))
    }

    @Test fun textAndSecurePinsShareOneOrder() {
        assertEquals(listOf("t:5", "s:ab12", "t:2"), Logic.pinOrder("t:5,s:ab12,t:2", null))
        // Pins an older version saved, with a secure chat pinned after them.
        assertEquals(listOf("t:5", "t:2", "s:ab12"), Logic.pinOrder("5,2,s:ab12", null))
        assertEquals(emptyList<String>(), Logic.pinOrder("t:,s:,x,t:y", null))
    }

    @Test fun aPinKeyIsATextChatOrASecureChat() {
        assertEquals("t:12", Logic.pinKey(Logic.textKey(12)))
        assertEquals("s:ab12", Logic.pinKey(Logic.secureKey("ab12")))
        assertEquals(null, Logic.pinKey("s:a,b"))
        assertEquals(null, Logic.pinKey(""))
    }

    @Test fun aNewPinGoesToTheBottom() {
        assertEquals(listOf("t:5", "t:2", "s:9"), Logic.pinChange(listOf("t:5", "t:2"), "s:9", true))
        assertEquals(listOf("t:5", "t:2"), Logic.pinChange(listOf("t:5", "t:2"), "t:5", true))
        assertEquals(listOf("t:2"), Logic.pinChange(listOf("t:5", "t:2"), "t:5", false))
    }

    @Test fun reorderKeepsOnlyPinsAndLosesNone() {
        val pins = listOf("t:5", "s:2", "t:9")
        assertEquals(listOf("s:2", "t:9", "t:5"), Logic.reorderPins(pins, listOf("s:2", "t:9", "t:5")))
        // 7 is not pinned now; 9 was pinned while the person dragged.
        assertEquals(listOf("s:2", "t:5", "t:9"), Logic.reorderPins(pins, listOf("s:2", "t:7", "t:5")))
    }

    @Test fun aChatShowsItsNameOrItsPeople() {
        assertEquals("Family", Logic.chatTitle("Family", listOf("Mom", "Alex")))
        assertEquals("Mom, Alex", Logic.chatTitle(null, listOf("Mom", "Alex")))
        assertEquals("Mom, Alex", Logic.chatTitle("  ", listOf("Mom", "Alex")))
        // A chat with one person can have a name of its own too.
        assertEquals("Mom (work)", Logic.chatTitle("Mom (work)", listOf("Mom")))
        assertEquals("Mom", Logic.chatTitle(null, listOf("Mom")))
        assertEquals("", Logic.chatTitle(null, emptyList()))
    }

    @Test fun hiddenWordsStillSayWhoWroteInAGroup() {
        assertEquals("New text", Logic.hiddenWords(1, false, listOf("Mom")))
        assertEquals("Mom: new text", Logic.hiddenWords(1, true, listOf("Mom")))
        assertEquals("Mom: 3 new texts", Logic.hiddenWords(3, true, listOf("Mom")))
        // More than one wrote: all are named, each one time.
        assertEquals("Dana, Lee: 3 new texts",
            Logic.hiddenWords(3, true, listOf("Dana", "Lee", "Dana")))
        assertEquals("2 new texts", Logic.hiddenWords(2, true, listOf("")))
    }

    @Test fun aSpamNotificationWithHiddenWordsStillSaysPossibleSpam() {
        assertEquals("Possible spam: 5552092", Logic.hiddenWordsTitle("5552092", true))
        assertEquals("Mom", Logic.hiddenWordsTitle("Mom", false))
    }

    @Test fun aSpamCheckKilledHalfwayMayRunAgainButNotForever() {
        val start = 1_000_000L
        val late = start + Logic.SPAM_STALE_MS + 1
        assertTrue(Logic.spamOpen(null, 0, 0L, start))
        // A try that runs now is not taken over.
        assertFalse(Logic.spamOpen("asked", 1, start, start + 60_000))
        // Killed: long after its start it is still "asked".
        assertTrue(Logic.spamOpen("asked", 1, start, late))
        // The last try, an older "asked" with no start time, or an answer: done.
        assertFalse(Logic.spamOpen("asked", Logic.SPAM_TRIES, start, late))
        assertFalse(Logic.spamOpen("asked", 1, 0L, late))
        assertFalse(Logic.spamOpen("unclear", 1, start, late))
        assertFalse(Logic.spamOpen("ok", 1, start, late))
    }

    @Test fun onlyATextChatHasAShortcutToTakeAway() {
        assertEquals(12L, Logic.archivedThread("t:12"))
        assertEquals(null, Logic.archivedThread("s:!room:example.com"))
        assertEquals(null, Logic.archivedThread("t:x"))
    }

    @Test fun aChatIsArchivedUntilANewTextComes() {
        assertFalse(Logic.isArchived(null, 0))
        assertTrue(Logic.isArchived(2L, 2))
        assertFalse(Logic.isArchived(2L, 3))
        // Spam stays, whatever comes.
        assertTrue(Logic.isArchived(-1L, 9))
        // A time from an older version: archived with 0 unread.
        assertTrue(Logic.isArchived(1_700_000_000_000L, 0))
        assertFalse(Logic.isArchived(1_700_000_000_000L, 1))
    }

    @Test fun theAppIconOffersTheNewestChatsThatAreNotArchived() {
        val newestFirst = listOf(5L to 0, 4L to 1, 3L to 0, 2L to 0, 1L to 0)
        assertEquals(listOf(5L, 4L, 3L), Logic.recentChats(newestFirst, emptyMap(), emptyMap(), 3))
        // 4 is archived with no new text, 3 is spam: the next ones come up.
        val archive = mapOf("t:4" to 1L, "t:3" to -1L, "s:!room:example.com" to 0L)
        assertEquals(listOf(5L, 2L, 1L), Logic.recentChats(newestFirst, archive, emptyMap(), 3))
        assertEquals(listOf(5L), Logic.recentChats(listOf(5L to 0), archive, emptyMap(), 3))
        // Kevin thinks 5 is spam, and the person did not answer yet.
        val marks = mapOf("5" to "spam", "2" to "ok")
        assertEquals(listOf(4L, 3L, 2L), Logic.recentChats(newestFirst, emptyMap(), marks, 3))
        // Confirmed and blocked are spam too, also when the archive missed them.
        val more = mapOf("5" to "confirmed", "4" to "blocked", "3" to "fine")
        assertEquals(listOf(3L, 2L, 1L), Logic.recentChats(newestFirst, emptyMap(), more, 3))
    }

    @Test fun shareFacesComeAfterTheAppIconChats() {
        val newestFirst = listOf(6L to 0, 5L to 0, 4L to 0, 3L to 0, 2L to 0, 1L to 0)
        // 3 newest for the app icon, then texted chats only, newest first.
        assertEquals(listOf(6L, 5L, 4L, 3L, 1L),
            Logic.shortcutChats(newestFirst, emptyMap(), emptyMap(), setOf(3L, 1L, 5L), 3, 7))
        // A texted chat that is archived or a spam guess is not a share face.
        val archive = mapOf("t:3" to 0L)
        val marks = mapOf("1" to "spam")
        assertEquals(listOf(6L, 5L, 4L),
            Logic.shortcutChats(newestFirst, archive, marks, setOf(3L, 1L), 3, 7))
        // At most [shareFaces] more.
        assertEquals(listOf(6L, 5L, 4L, 3L),
            Logic.shortcutChats(newestFirst, emptyMap(), emptyMap(), setOf(3L, 2L, 1L), 3, 1))
    }

    @Test fun chatsFromTheSameSecondPutTheNewerChatFirst() {
        val dates = mapOf(9L to 5_000L, 10L to 5_000L, 11L to 5_000L, 8L to 6_000L)
        val rows = listOf(9L to 0, 10L to 0, 8L to 0, 11L to 0)
        assertEquals(listOf(8L, 11L, 10L, 9L),
            rows.sortedWith(Logic.newestThreadFirst(dates)).map { it.first })
    }

    @Test fun anUnblockFindsTheChatsBlockedForThatNumber() {
        val marks = mapOf("1" to "blocked", "2" to "blocked", "3" to "spam")
        val numbers = mapOf(1L to listOf("+15550101"), 2L to listOf("5550102"), 3L to listOf("5550101"))
        // The same number written another way; a "spam" mark stays.
        assertEquals(listOf(1L), Logic.chatsBlockedFor(marks, "555-010-1") { numbers[it] ?: emptyList() })
        assertEquals(emptyList<Long>(), Logic.chatsBlockedFor(marks, "5550199") { numbers[it] ?: emptyList() })
    }

    @Test fun aGroupNameIsOneTidyLine() {
        assertEquals("Family Dinner", Logic.cleanGroupName("  Family\n Dinner "))
        assertEquals("", Logic.cleanGroupName(" \n "))
        // A family emoji (three joined with U+200D) stays whole.
        val family = "\uD83D\uDC68\u200D\uD83D\uDC69\u200D\uD83D\uDC67"
        assertEquals(family, Logic.cleanGroupName(family))
        // A cut never leaves half an emoji.
        val long = Logic.cleanGroupName("a" + "\uD83D\uDE00".repeat(200))
        assertEquals(239, long.length)
        assert(!long.last().isHighSurrogate())
    }

    @Test
    fun aRescanLeavesOnlyACheckThatRunsNow() {
        val now = 10_000_000L
        assertEquals(true, Logic.spamCheckRunning("asked", now - 1_000L, now))
        assertEquals(false, Logic.spamCheckRunning("asked", now - Logic.SPAM_STALE_MS - 1L, now))
        assertEquals(false, Logic.spamCheckRunning("asked", 0L, now))
        assertEquals(false, Logic.spamCheckRunning("fine", now - 1_000L, now))
        assertEquals(false, Logic.spamCheckRunning(null, now, now))
    }

    @Test
    fun spamHistoryKeepsOnlyShortPlainWords() {
        assertEquals("check error StateError, by sweep",
            Logic.spamLogWords("check error StateError, by sweep"))
        assertEquals("ab", Logic.spamLogWords("  a\n<b>  "))
        assertEquals("?", Logic.spamLogWords("\u00e9\u00e9"))
        assertEquals(80, Logic.spamLogWords("x".repeat(500)).length)
    }

    @Test fun aShareFaceNamesItsChat() {
        assertEquals(42L, Logic.sharedThread("thread_42"))
        assertEquals(null, Logic.sharedThread(null))
        assertEquals(null, Logic.sharedThread("thread_x"))
        assertEquals(null, Logic.sharedThread("thread_-3"))
        assertEquals(null, Logic.sharedThread("other_42"))
    }

    @Test fun onlyAFaceTheAppOffersOpensAChat() {
        val share = "io.github.kevin_the_llm.kevintexts.category.SHARE_TARGET"
        val offered = mapOf(
            "thread_7" to setOf(share),
            // A chat that only got texts (it may be spam): a shortcut, but no face.
            "thread_8" to emptySet<String>(),
            "thread_9" to null,
        )
        assertEquals(7L, Logic.offeredFaceThread("thread_7", offered, share))
        assertEquals(null, Logic.offeredFaceThread("thread_8", offered, share))
        assertEquals(null, Logic.offeredFaceThread("thread_9", offered, share))
        assertEquals(null, Logic.offeredFaceThread("thread_3", offered, share))
        assertEquals(null, Logic.offeredFaceThread(null, offered, share))
    }

    @Test fun sharedWordsAreTheTextOrTheSubject() {
        assertEquals("https://a.example", Logic.sharedWords("  https://a.example ", "Title"))
        assertEquals("Title", Logic.sharedWords(" ", " Title "))
        assertEquals(null, Logic.sharedWords(null, " "))
        assertEquals(Logic.MAX_SHARED_CHARS, Logic.sharedWords("a".repeat(9000), null)!!.length)
    }

    @Test fun onlyAnotherAppsContentLinkMayBeRead() {
        val own = "io.github.kevin_the_llm.kevintexts"
        assertEquals(true, Logic.mayReadShared("content", "com.google.android.apps.photos", own, false))
        assertEquals(true, Logic.mayReadShared("CONTENT", "com.example", own, false))
        // A link to the app's own files would send its private data out.
        assertEquals(false, Logic.mayReadShared("content", own, own, false))
        // A picture text or a contact photo: open only by this app's own permission.
        assertEquals(false, Logic.mayReadShared("content", "com.android.providers.telephony", own, true))
        assertEquals(false, Logic.mayReadShared("file", "com.example", own, false))
        assertEquals(false, Logic.mayReadShared("content", null, own, false))
        assertEquals(false, Logic.mayReadShared(null, "com.example", own, false))
    }

    @Test fun aSharedFileIsAPictureAVideoOrOther() {
        assertEquals(SharedKind.PICTURE, Logic.sharedKind("image/jpeg"))
        assertEquals(SharedKind.VIDEO, Logic.sharedKind("Video/mp4"))
        assertEquals(SharedKind.OTHER, Logic.sharedKind("application/pdf"))
        assertEquals(SharedKind.OTHER, Logic.sharedKind(null))
    }

    @Test fun aGifIsKnownByItsFirstBytes() {
        assertEquals(true, Logic.isGif("GIF89a...".toByteArray()))
        assertEquals(true, Logic.isGif("GIF87a...".toByteArray()))
        assertEquals(false, Logic.isGif("RIFF....WEBP".toByteArray()))
        assertEquals(false, Logic.isGif(ByteArray(0)))
    }

    @Test fun aPictureIsNamedAfterItsType() {
        assertEquals("gif", Logic.pictureExtension("image/gif"))
        assertEquals("png", Logic.pictureExtension("image/png"))
        assertEquals("jpg", Logic.pictureExtension("image/jpeg"))
    }

    @Test fun aTextsKeyGivesItsIdOnlyForItsKind() {
        assertEquals(12L, Logic.idInKey("s12", "s"))
        assertEquals(null, Logic.idInKey("m12", "s"))
        assertEquals(null, Logic.idInKey("s", "s"))
    }

    @Test fun anAttachedFileOpensWithItsRealType() {
        val typeOfExtension = { extension: String ->
            if (extension == "pdf") "application/pdf" else null
        }
        assertEquals("text/x-vcard", Logic.fileType("text/vcard; charset=utf-8", "", typeOfExtension))
        assertEquals("text/calendar", Logic.fileType("Text/Calendar", "a.pdf", typeOfExtension))
        assertEquals("application/pdf", Logic.fileType("application/octet-stream", "Bill.PDF", typeOfExtension))
        assertEquals("application/octet-stream", Logic.fileType("", "bill", typeOfExtension))
    }

    @Test fun anAppInATextIsKnownByItsTypeOrName() {
        assertEquals(true, Logic.isAndroidApp("application/vnd.android.package-archive", ""))
        assertEquals(true, Logic.isAndroidApp("application/zip", "Game.APK"))
        assertEquals(false, Logic.isAndroidApp("application/pdf", "bill.pdf"))
    }

    @Test fun aCopysNameStaysInItsFolder() {
        assertEquals("Bill.pdf", Logic.copyName("Bill.pdf", "pdf", 4))
        assertEquals("_.._shared_prefs_a.xml", Logic.copyName("../../shared_prefs/a.xml", "xml", 4))
        assertEquals("file_4.pdf", Logic.copyName("..", "pdf", 4))
        assertEquals("card.vcf", Logic.copyName("card", "vcf", 4))
        assertEquals("file_4", Logic.copyName("", null, 4))
    }

    @Test fun aShortVideoGetsAGoodRateAndALongOneNone() {
        val megabyte = 1024 * 1024
        // 4 seconds in about 0.9 MB: plenty, so the top rate and height.
        val short = Logic.videoPlan(4_000, megabyte * 9 / 10)!!
        assertEquals(Logic.VIDEO_MAX_BITRATE, short.videoBitrate)
        assertEquals(480, short.height)
        assertEquals(Logic.VIDEO_AUDIO_BITRATE, short.audioBitrate)
        // 60 seconds: a low rate and a small picture.
        val minute = Logic.videoPlan(60_000, megabyte * 9 / 10)!!
        assert(minute.videoBitrate in Logic.VIDEO_MIN_BITRATE until 200_000)
        assertEquals(240, minute.height)
        // 10 minutes can't fit even blurry.
        assertEquals(null, Logic.videoPlan(600_000, megabyte * 9 / 10))
        assertEquals(null, Logic.videoPlan(0, megabyte))
    }

    @Test fun theLongestVideoMatchesThePlan() {
        val budget = 300 * 1024
        val seconds = Logic.longestVideoSeconds(budget)
        assert(Logic.videoPlan(seconds * 1000L, budget) != null)
        assertEquals(null, Logic.videoPlan((seconds + 2) * 1000L, budget))
    }

    @Test fun anOvershootAsksLessByAsMuchAsItMissed() {
        val budget = 900_000
        val first = VideoPlan(800_000, Logic.VIDEO_AUDIO_BITRATE, 480)
        // Twice too big: about half the rate next, with room to spare.
        val next = Logic.nextVideoTry(first, budget, 1_800_000, 0)!!
        assertEquals(340_000, next.videoBitrate)
        assertEquals(360, next.height)
        // Small enough already: the same plan.
        assertEquals(first, Logic.nextVideoTry(first, budget, 800_000, 0))
        // Far too big: the lowest rate, and fewer dots after that.
        val lowest = Logic.nextVideoTry(first, budget, 50_000_000, 0)!!
        assertEquals(Logic.VIDEO_MIN_BITRATE, lowest.videoBitrate)
        assertEquals(240, lowest.height)
        assertEquals(144, Logic.nextVideoTry(lowest, budget, 1_000_000, 0)!!.height)
        // The picture never grows on a later try.
        val small = VideoPlan(800_000, Logic.VIDEO_AUDIO_BITRATE, 144)
        assertEquals(144, Logic.nextVideoTry(small, budget, 1_000_000, 0)!!.height)
    }

    @Test fun anEncoderThatIgnoresTheRateGetsFewerDots() {
        val budget = 943_718
        // Seen on a test phone: 360p stayed 1,078,612 bytes at any rate.
        val stuck = VideoPlan(391_515, Logic.VIDEO_AUDIO_BITRATE, 360)
        assertEquals(240, Logic.nextVideoTry(stuck, budget, 1_078_612, 1_078_612)!!.height)
        val smallest = VideoPlan(Logic.VIDEO_MIN_BITRATE, Logic.VIDEO_AUDIO_BITRATE, 144)
        assertEquals(null, Logic.nextVideoTry(smallest, budget, 1_000_000, 1_000_000))
        assertEquals(240, Logic.smallerShortSide(360))
        assertEquals(360, Logic.smallerShortSide(480))
        assertEquals(null, Logic.smallerShortSide(144))
    }

    @Test fun twoSimsWithOneNameShowTheirSlots() {
        val sims = listOf(Logic.SimLabel("Mint", 1), Logic.SimLabel("Mint", 2), Logic.SimLabel("", 3))
        assertEquals(listOf("Mint (SIM 1)", "Mint (SIM 2)", "SIM 3"), Logic.simNames(sims))
        val work = listOf(Logic.SimLabel("Home", 1), Logic.SimLabel("Work", 2))
        assertEquals(listOf("Home", "Work"), Logic.simNames(work))
    }

    @Test fun aSimThatWasTakenOutIsNotUsed() {
        assertEquals(2, Logic.simToUse(2, listOf(1, 2)))
        assertEquals(Sims.PHONE_CHOICE, Logic.simToUse(2, listOf(1)))
        assertEquals(Sims.PHONE_CHOICE, Logic.simToUse(Sims.PHONE_CHOICE, listOf(1, 2)))
        // The phone gave no list of SIMs: keep to what the person chose.
        assertEquals(2, Logic.simToUse(2, emptyList()))
    }
}
