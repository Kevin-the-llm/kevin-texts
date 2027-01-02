// Small rules with no Android in them, so plain unit tests can prove them
// (android/app/src/test).
package io.github.kevin_the_llm.kevintexts

// Only their numbers are used, which the compiler copies in.
import android.app.Activity
import android.telephony.SmsManager
import java.net.URLDecoder

object Logic {
    /** A notification line with no words of the texts in it. */
    fun newTexts(count: Int): String = if (count <= 1) "New text" else "$count new texts"

    /**
     * The same for a chat: in a group the title is the group, so the line
     * says who wrote ("Who wrote" is what the setting keeps). [from]: each
     * person who wrote one of the new texts.
     */
    fun hiddenWords(count: Int, group: Boolean, from: List<String>): String {
        val who = from.filter { it.isNotBlank() }.distinct().joinToString(", ")
        return if (group && who.isNotEmpty())
            "$who: " + newTexts(count).replaceFirstChar { it.lowercase() }
        else newTexts(count)
    }

    /**
     * The title of a notification with hidden words. The phone shows
     * "Possible spam" from the messages style only when words show, so a
     * spam notification with no words says it in its own title.
     */
    fun hiddenWordsTitle(title: String, maySpam: Boolean): String =
        if (maySpam) "Possible spam: $title" else title

    /** What the person saw in "Spam & blocked" (spamSeenSetting in lib/spam.dart). */
    const val SPAM_SEEN = "spam_seen"

    /**
     * The longest value a setting may have. [SPAM_SEEN] has an entry for
     * each spam chat, so a short limit would cut off chats.
     */
    fun settingLimit(key: String): Int = if (key == SPAM_SEEN) 50_000 else 200

    /** How many tries a chat's spam check gets (spamTries in lib/spam.dart). */
    const val SPAM_TRIES = 3

    /**
     * A try that is still "asked" after this long was killed before it
     * ended (the phone stopped the app). It must stay above Kevin's own
     * limit (kevinLimit in lib/kevin.dart, 150 seconds).
     */
    const val SPAM_STALE_MS = 5 * 60 * 1000L

    /**
     * Kevin may check a chat: it has no spam mark, or its last try is still
     * "asked" long after it started ([claimedAt], 0 if not known), and it
     * had fewer than [SPAM_TRIES] tries. Any other mark is an answer.
     */
    fun spamOpen(mark: String?, tries: Int, claimedAt: Long, now: Long): Boolean {
        if (tries >= SPAM_TRIES) return false
        if (mark == null) return true
        if (mark != "asked" || claimedAt <= 0L) return false
        return now - claimedAt > SPAM_STALE_MS
    }

    /**
     * A spam check of a chat runs right now: it is "asked" and its try
     * started less than [SPAM_STALE_MS] ago. A rescan leaves such a chat.
     */
    fun spamCheckRunning(mark: String?, claimedAt: Long, now: Long): Boolean =
        mark == "asked" && claimedAt > 0L && now - claimedAt <= SPAM_STALE_MS

    /**
     * The words of a spam history line: letters, digits and a few signs
     * only, at most 80. Flutter sends fixed words and error type names.
     */
    fun spamLogWords(event: String): String {
        val kept = event.filter { it.isLetterOrDigit() && it.code < 128 || it in " _:.,-" }
        return kept.trim().take(80).ifEmpty { "?" }
    }

    /**
     * True: the text chat is archived. The same rule as isArchived in
     * lib/chat_list.dart: a new unread text brings a chat back, a spam chat
     * ([stored] -1) stays. A very big [stored] is a time from an older version.
     */
    fun isArchived(stored: Long?, unread: Int): Boolean {
        if (stored == null) return false
        if (stored == -1L) return true
        val unreadThen = if (stored > 1_000_000_000L) 0L else stored
        return unread <= unreadThen
    }

    /**
     * The newest [count] chats that are not archived, newest first.
     * [newestFirst]: each chat's id and unread count. [archive]: Archive.all.
     * [spamMarks]: AppSettings.spamMarks. A chat Kevin thinks is spam is left
     * out before the person answers too.
     */
    fun recentChats(
        newestFirst: List<Pair<Long, Int>>,
        archive: Map<String, Long>,
        spamMarks: Map<String, String>,
        count: Int,
    ): List<Long> {
        val recent = ArrayList<Long>()
        for ((thread, unread) in newestFirst) {
            if (recent.size == count) break
            if (isArchived(archive["t:$thread"], unread)) continue
            if (spamMarks[thread.toString()] in SPAM_MARKS) continue
            recent.add(thread)
        }
        return recent
    }

    /**
     * Every chat shortcut, top first: the [recent] newest chats (the app
     * icon shows these), then up to [shareFaces] more chats the person
     * [texted] (faces in the share menu only), newest first. The same
     * chats are left out of both: archived, spam, and Kevin's spam guesses.
     */
    fun shortcutChats(
        newestFirst: List<Pair<Long, Int>>,
        archive: Map<String, Long>,
        spamMarks: Map<String, String>,
        texted: Set<Long>,
        recent: Int,
        shareFaces: Int,
    ): List<Long> {
        val all = recentChats(newestFirst, archive, spamMarks, newestFirst.size)
        val top = all.take(recent)
        val faces = ArrayList<Long>()
        for (thread in all.drop(recent)) {
            if (faces.size == shareFaces) break
            if (thread in texted) faces.add(thread)
        }
        return top + faces
    }

    /**
     * The spam marks that keep a chat off the app icon and the share menu:
     * the same as SpamMark.spam in lib/spam.dart. Not only the archive: an
     * archive write can fail.
     */
    private val SPAM_MARKS = setOf("spam", "confirmed", "blocked")

    /**
     * Newest chat first, by [dates] (chat id to time). A chat's time is in
     * whole seconds: on a tie the newer chat (higher id) first, the same as
     * newestFirst in lib/chat_list.dart.
     */
    fun newestThreadFirst(dates: Map<Long, Long>): Comparator<Pair<Long, Int>> =
        Comparator { a, b ->
            val byTime = (dates[b.first] ?: 0L).compareTo(dates[a.first] ?: 0L)
            if (byTime != 0) byTime else b.first.compareTo(a.first)
        }

    /**
     * The chats with a "blocked" mark that [number] is in. [numbersOf]: a
     * chat's numbers. After an unblock their mark is cleared.
     */
    fun chatsBlockedFor(
        marks: Map<String, String>,
        number: String,
        numbersOf: (Long) -> List<String>,
    ): List<Long> {
        val chats = ArrayList<Long>()
        for ((key, mark) in marks) {
            if (mark != "blocked") continue
            val thread = key.toLongOrNull() ?: continue
            if (numbersOf(thread).any { sameNumber(it, number) }) chats.add(thread)
        }
        return chats
    }

    /**
     * True: a snooze that ends at [until] (Snoozes.ALWAYS: never) still
     * counts at [now]. The same rule as isSnoozed in lib/snooze.dart.
     */
    fun isSnoozed(until: Long?, now: Long): Boolean {
        if (until == null) return false
        return until == Snoozes.ALWAYS || until > now
    }

    /** The text chat an archive key ("t:12") is for, or null. */
    fun archivedThread(key: String): Long? =
        if (key.startsWith("t:")) key.removePrefix("t:").toLongOrNull() else null

    /**
     * A group name the person typed: one line, no spaces at the ends, and
     * not too long. Emoji stay whole (cleanChatName would take a family
     * emoji apart; it is for names that OTHER people choose).
     */
    fun cleanGroupName(name: String): String {
        val line = name.replace(Regex("[\\p{Cc}\\s]+"), " ").trim()
        if (line.length <= GROUP_NAME_MAX) return line
        val cut = line.take(GROUP_NAME_MAX)
        return (if (cut.last().isHighSurrogate()) cut.dropLast(1) else cut).trim()
    }

    /** The box takes 60 letters; one emoji can be many of these. */
    private const val GROUP_NAME_MAX = 240

    /** A chat's title: the name the person gave it, or the names of its
     *  people. The same rule as ChatThread.title in lib/texts.dart. */
    fun chatTitle(groupName: String?, names: List<String>): String =
        groupName?.takeIf { it.isNotBlank() } ?: names.joinToString(", ")

    /**
     * A key to match two ways of writing one phone number: its last 10
     * digits ("+1 555-010-0107" and "5550100107" match). Null for a name or
     * a short code with fewer than 7 digits, which must match exactly.
     */
    fun numberKey(number: String): String? {
        val digits = number.filter { it.isDigit() }
        return if (digits.length < 7) null else digits.takeLast(10)
    }

    /** A secure chat's name is an encrypted notice that starts with this. */
    const val CHAT_NAME_MARK = "family.kevin.chat_name:"

    /** The chat name in a notice's words, or null if it is a normal notice. */
    fun chatNameIn(noticeBody: String): String? =
        if (noticeBody.startsWith(CHAT_NAME_MARK)) noticeBody.removePrefix(CHAT_NAME_MARK) else null

    /**
     * A chat name from the other person, made safe to show: no control or
     * hidden marks (they can turn text around or hide it), and 60 letters at
     * most. Empty: there is no name.
     */
    fun cleanChatName(name: String): String =
        name.replace(Regex("[\\p{Cc}\\p{Cf}]"), " ").trim().take(60)

    /**
     * The store's LIKE pattern for texts with [words] in them (escape sign:
     * backslash). The store ignores big and small letters only for a-z, so
     * any other letter matches every sign: check the texts it finds again.
     */
    fun likePattern(words: String): String {
        val pattern = StringBuilder("%")
        for (code in words.codePoints().toArray()) {
            val sign = String(Character.toChars(code))
            when {
                code > 127 -> pattern.append('_')
                sign == "%" || sign == "_" || sign == "\\" -> pattern.append('\\').append(sign)
                else -> pattern.append(sign)
            }
        }
        return pattern.append('%').toString()
    }

    /** The words under a secure chat in the list. The list is not hidden
     *  from screen recorders, so a private chat shows none. */
    fun secureSnippet(private: Boolean, words: String, hasPicture: Boolean): String {
        if (private) return ""
        if (words.isBlank() && hasPicture) return "Picture"
        return words
    }

    /** What an app from before pictures in secure chats shows in place of one. */
    fun pictureForOldApps(words: String): String {
        val note = "Sent a picture. Update Kevin Texts to see it."
        if (words.isBlank()) return note
        return words + "\n\n" + note
    }

    /** A picture for a secure chat: sharper than a picture text, as no phone company limits it. */
    const val SECURE_MAX_SIDE = 2048

    /** The relay takes a little more than this (MAX_FILE_BYTES in sealed_files.py). */
    const val SECURE_PICTURE_BYTES = 700 * 1024

    enum class Notice { SHOW, CANCEL, NONE }

    /**
     * What to do with a secure chat's notification. [before]: the unread
     * count at the last look, null at the first look after a start (that
     * look only records the count). [onScreen]: the person looks at it now.
     */
    fun secureNotice(before: Int?, unread: Int, onScreen: Boolean): Notice = when {
        unread == 0 || onScreen -> Notice.CANCEL
        before != null && unread > before -> Notice.SHOW
        else -> Notice.NONE
    }

    /** A secure notification's title and text. Never the message's words;
     *  for a private chat, also not who wrote it. */
    fun secureNoticeWords(who: String, private: Boolean): Pair<String, String> =
        if (private) "New private message" to "Open Kevin Texts to read it."
        else "New secure message" to
            (if (who.isBlank()) "Open Kevin Texts to read it."
            else "From $who. Open Kevin Texts to read it.")

    /** The name a text gets when the phone company gives no sender number. */
    const val UNKNOWN_SENDER = "Unknown sender"

    /** A text that is still "going out" after this long did not go out. */
    const val SEND_LIMIT_MS = 5 * 60 * 1000L

    // This app's own codes for a failed text. Not -1: that is Android's "no
    // code", and older versions of this app saved it for both of these.

    /** Saved as a failed text's code: the phone refused it at once. */
    const val REFUSED = -3

    /** Saved as a failed text's code: the phone never said how it went. */
    const val NO_ANSWER = -2

    /** Only in the send history: the text could not be saved to go out. */
    const val NOT_SAVED = -4

    /** Only in the send history: a picture could not be made small enough. */
    const val BAD_PICTURE = -5

    /** A picture text may take longer to go out than a plain text. */
    const val MMS_SEND_LIMIT_MS = 15 * 60 * 1000L

    /** A picture is made this small before it is sent. Phone companies refuse big ones. */
    const val MMS_MAX_SIDE = 1600

    /**
     * A tiny GIF can claim a giant size, and showing it would fill the memory.
     * A GIF with a longer side shows as a still picture (lib/moving_picture.dart
     * has the same limit).
     */
    const val GIF_MAX_SIDE = 1600

    /** A GIF file bigger than this is not read whole: it becomes a still picture. */
    const val GIF_MAX_BYTES = 15 * 1024 * 1024

    /** The size of a whole picture text, if the phone company names no limit. */
    const val MMS_TOTAL_BYTES = 1024 * 1024

    /**
     * Phone companies keep a picture text for a few days only. If a notice
     * names no expiry, the app stops trying after this long.
     */
    const val MMS_FETCH_LIMIT_MS = 7 * 24 * 60 * 60 * 1000L

    /**
     * True if the phone can still fetch a waiting picture text. [arrivedSec]
     * is when its notice came, and [expirySec] is when the phone company
     * throws it away (both in seconds, 0 if not known). The expiry can be a
     * time of day or a count of seconds from the arrival: a value smaller
     * than the arrival is a count. A known expiry wins over the 7-day limit.
     */
    fun canFetchMms(arrivedSec: Long, expirySec: Long, now: Long): Boolean {
        if (expirySec <= 0) {
            return arrivedSec <= 0 || now - arrivedSec * 1000 <= MMS_FETCH_LIMIT_MS
        }
        val endsSec = if (arrivedSec > 0 && expirySec < arrivedSec) arrivedSec + expirySec
            else expirySec
        return endsSec * 1000 >= now
    }

    /** What to do when Android gives no clear reason. */
    const val FETCH_ADVICE =
        "The phone could not fetch it. Check mobile data, then tap to try again."

    /** Waits before the tries that follow the first one. */
    private val FETCH_RETRY_MINUTES = listOf(2, 15, 60)

    /** How long to wait after try [failedTry] (0 is the first), or null to stop. */
    fun fetchRetryWait(failedTry: Int): Long? =
        FETCH_RETRY_MINUTES.getOrNull(failedTry)?.let { it * 60_000L }

    /** Why a picture text was not fetched, for the error history. */
    fun fetchProblem(code: Int, httpStatus: Int): String {
        val name = when (code) {
            Activity.RESULT_OK -> "empty file"
            SmsManager.MMS_ERROR_UNSPECIFIED -> "unspecified"
            SmsManager.MMS_ERROR_INVALID_APN -> "invalid APN"
            SmsManager.MMS_ERROR_UNABLE_CONNECT_MMS -> "unable to connect"
            SmsManager.MMS_ERROR_HTTP_FAILURE -> "HTTP failure"
            SmsManager.MMS_ERROR_IO_ERROR -> "IO error"
            SmsManager.MMS_ERROR_RETRY -> "retry"
            SmsManager.MMS_ERROR_CONFIGURATION_ERROR -> "configuration error"
            SmsManager.MMS_ERROR_NO_DATA_NETWORK -> "no data network"
            SmsManager.MMS_ERROR_INVALID_SUBSCRIPTION_ID -> "invalid SIM"
            SmsManager.MMS_ERROR_INACTIVE_SUBSCRIPTION -> "inactive SIM"
            SmsManager.MMS_ERROR_DATA_DISABLED -> "data disabled"
            else -> "other"
        }
        return "$name, code $code, HTTP $httpStatus"
    }

    /** What the person can do about it, for the notification. */
    fun fetchAdvice(code: Int, httpStatus: Int): String = when {
        code == SmsManager.MMS_ERROR_NO_DATA_NETWORK || code == SmsManager.MMS_ERROR_DATA_DISABLED ->
            "Mobile data is off or not working. Picture texts need it, also on Wi-Fi. " +
                "Turn it on, then tap to try again."
        code == SmsManager.MMS_ERROR_INVALID_APN || code == SmsManager.MMS_ERROR_CONFIGURATION_ERROR ->
            "The phone's settings for picture texts (the APN) look wrong. " +
                "Your phone company can help. Tap to try again."
        httpStatus == 404 || httpStatus == 410 ->
            "Your phone company does not have it any more. Ask for the picture again."
        else -> FETCH_ADVICE
    }

    /** A SIM's name in the phone's settings, and its slot (1 or 2). */
    data class SimLabel(val name: String, val slot: Int)

    /** A name for each SIM. Two SIMs of one phone company get their slot too. */
    fun simNames(sims: List<SimLabel>): List<String> = sims.map { sim ->
        val isNameShared = sims.count { it.name == sim.name } > 1
        when {
            sim.name.isBlank() -> "SIM ${sim.slot}"
            isNameShared -> "${sim.name} (SIM ${sim.slot})"
            else -> sim.name
        }
    }

    /**
     * The [chosen] SIM, or the phone's choice if it was taken out: a text for
     * it would only fail. With no list of [active] SIMs, it may still be there.
     */
    fun simToUse(chosen: Int, active: List<Int>): Int {
        val isGone = active.isNotEmpty() && chosen !in active
        return if (isGone) Sims.PHONE_CHOICE else chosen
    }

    /** One fetched picture text's keys, for [alreadySaved]. */
    data class SavedKey(val transaction: String?, val location: String?, val savedSec: Long, val sub: Int)

    /**
     * True if a "picture waiting" notice's picture is already saved: a
     * picture text with the same transaction id or download address was
     * saved at or after the notice came (the library dates a fetched
     * picture text "now"), on the same SIM when both are known. Fetching it
     * again would only save another copy. An older saved picture with a
     * reused id does not count, so a picture that was never fetched is
     * never dropped because of it.
     */
    fun alreadySaved(transaction: String?, location: String?, noticeSec: Long, noticeSub: Int,
                     saved: List<SavedKey>): Boolean = saved.any { s ->
        val sameId = (!transaction.isNullOrBlank() && s.transaction == transaction) ||
            (!location.isNullOrBlank() && s.location == location)
        val sameSim = noticeSub < 0 || s.sub < 0 || s.sub == noticeSub
        sameId && sameSim && noticeSec > 0 && s.savedSec >= noticeSec
    }

    /** One fetched picture text, for [extraCopies]. */
    data class SavedMms(
        val id: Long, val thread: Long, val messageId: String?,
        val transaction: String?, val size: Long, val dateSent: Long,
    )

    /**
     * The ids of repeated copies of one picture text, to delete. Copies are
     * the same picture text only if all of these match: chat, message id
     * (or transaction id when there is no message id), size, and the time
     * it was sent. The first one saved (lowest id) is kept. A row with
     * neither id is never touched.
     */
    fun extraCopies(rows: List<SavedMms>): List<Long> {
        val groups = rows.groupBy { r ->
            val key = r.messageId?.takeIf { it.isNotBlank() }?.let { "m:$it" }
                ?: r.transaction?.takeIf { it.isNotBlank() }?.let { "t:$it" }
            if (key == null || r.dateSent <= 0) null else listOf(r.thread, key, r.size, r.dateSent)
        }
        return groups.filterKeys { it != null }.values
            .flatMap { same -> same.sortedBy { it.id }.drop(1).map { it.id } }
            .sorted()
    }

    /**
     * How big each picture may be, so that [count] pictures and the words fit
     * in one picture text of [total] bytes. A tenth is kept for the words
     * and the wrapping.
     */
    fun bytesPerPicture(total: Int, count: Int): Int {
        val room = total.coerceIn(100 * 1024, 2 * 1024 * 1024).toLong() * 9 / 10
        return (room / maxOf(1, count)).toInt()
    }

    /** The best quality of AMR, the one sound format every MMS phone must play. */
    const val VOICE_BITRATE = 12_200

    /** One second of it in the file: 50 frames of 32 bytes, and some room. */
    private const val VOICE_BYTES_PER_SECOND = 1_700

    /** The longest voice message that fits in [maxBytes], in seconds. */
    fun longestVoiceSeconds(maxBytes: Int): Int = maxBytes / VOICE_BYTES_PER_SECOND

    /**
     * True if two written phone numbers are the same phone. "+1 555 010 0100"
     * and "5550100100" are: one may have the country code and one not.
     * (lib/chat_screen.dart has the same rule.)
     */
    fun sameNumber(a: String, b: String): Boolean {
        val x = a.filter { it.isDigit() }
        val y = b.filter { it.isDigit() }
        if (x.isEmpty() || y.isEmpty()) return a.trim() == b.trim()
        if (x == y) return true
        val (long, short) = if (x.length >= y.length) Pair(x, y) else Pair(y, x)
        return short.length >= 7 && long.endsWith(short)
    }

    /**
     * A picture text's box (1 in, 2 sent, 4 going out, 5 failed) as the type
     * number of a plain text. Anything else counts as sent.
     */
    fun smsTypeOfMmsBox(box: Int): Int = when (box) {
        1 -> 1
        4 -> 4
        5 -> 5
        else -> 2
    }

    /**
     * How much to shrink a picture while it is read, as the power of two
     * Android wants: the largest one that keeps the long side at [want] or more.
     */
    fun sampleFor(width: Int, height: Int, want: Int): Int {
        var sample = 1
        val long = maxOf(width, height)
        if (want <= 0 || long <= 0) return 1
        while (long / (sample * 2) >= want) sample *= 2
        return sample
    }

    /** The size to scale a picture to, so its long side is at most [max]. */
    fun fitInside(width: Int, height: Int, max: Int): Pair<Int, Int> {
        val long = maxOf(width, height)
        if (long <= max || long <= 0) return Pair(width, height)
        return Pair(maxOf(1, width * max / long), maxOf(1, height * max / long))
    }

    /**
     * One or two letters for a name; a phone number gets "#". The same rule
     * as initials() in lib/parts.dart.
     */
    fun initials(name: String): String {
        val words = name.split(Regex("[\\s,]+")).filter { it.isNotEmpty() && it[0].isLetter() }
        return when {
            words.isEmpty() -> "#"
            words.size == 1 -> words[0].substring(0, 1).uppercase()
            else -> (words[0].substring(0, 1) + words[1].substring(0, 1)).uppercase()
        }
    }

    /** Which colour a chat's round letter gets. The same sum as lib/parts.dart. */
    fun avatarIndex(seed: String, colours: Int): Int {
        var sum = 0
        for (c in seed) sum = (sum + c.code) % 9973
        return sum % maxOf(1, colours)
    }

    /** A long text arrives in parts. The parts are already in order. */
    fun joinParts(parts: List<String?>): String =
        parts.joinToString("") { it ?: "" }

    /**
     * The phone numbers in an `sms:`, `smsto:`, `mms:` or `mmsto:` link.
     * [rest] is the link without its scheme, still encoded (Android's
     * `encodedSchemeSpecificPart`): "+15550100,+15550101?body=Q%26A".
     */
    fun addressesFromLink(rest: String?): List<String> {
        if (rest == null) return emptyList()
        val numbers = rest.substringBefore('?').removePrefix("//")
        return numbers.split(',', ';')
            .map { decode(it).trim() }
            .filter { it.isNotEmpty() }
            .distinct()
    }

    /** The `body=` value of such a link, or null. */
    fun bodyFromLink(rest: String?): String? {
        val query = rest?.substringAfter('?', "") ?: return null
        for (pair in query.split('&')) {
            val key = pair.substringBefore('=')
            if (key.equals("body", ignoreCase = true)) {
                return decode(pair.substringAfter('=', "")).ifEmpty { null }
            }
        }
        return null
    }

    private fun decode(s: String): String = try {
        // A "+" in a phone number is a plus sign, not a space.
        URLDecoder.decode(s.replace("+", "%2B"), "UTF-8")
    } catch (e: IllegalArgumentException) {
        s
    }

    enum class Outcome { WAIT, SENT, FAILED }

    /**
     * What one part's send report means for the whole text. One bad part
     * fails the text. The text is sent when the last part is sent.
     */
    fun sendOutcome(ok: Boolean, part: Int, parts: Int): Outcome = when {
        !ok -> Outcome.FAILED
        part >= parts - 1 -> Outcome.SENT
        else -> Outcome.WAIT
    }

    /** "12 7 31" from the system's thread table, as numbers. */
    fun recipientIds(raw: String?): List<Long> =
        (raw ?: "").split(' ').mapNotNull { it.trim().toLongOrNull() }

    /** A notification number for a thread. It must fit in an Int. */
    fun notificationId(threadId: Long): Int =
        (threadId and 0x3fffffffL).toInt()

    /**
     * The pinned chats' keys in the person's order, from the saved list
     * ([saved]: keys with commas). Before the order was kept, pins were a
     * set ([legacy]): those keep a steady order, lowest number first.
     */
    fun pinOrder(saved: String?, legacy: Set<String>?): List<String> {
        if (saved != null) return saved.split(',').mapNotNull { pinKey(it.trim()) }.distinct()
        val threads = (legacy ?: emptySet()).mapNotNull { it.toLongOrNull() }
        return threads.distinct().sorted().map { textKey(it) }
    }

    /** The key of a text chat among the pins and in the archive. */
    fun textKey(thread: Long): String = "t:$thread"

    /** The key of a secure chat among the pins and in the archive. */
    fun secureKey(chatId: String): String = "s:$chatId"

    /**
     * [saved] as a key of a pinned chat, or null if it is none. Before
     * secure chats could be pinned, a pin was only a text chat's number.
     */
    fun pinKey(saved: String): String? {
        val oldNumber = saved.toLongOrNull()
        if (oldNumber != null) return textKey(oldNumber)
        // A comma would split the key in two in the saved list.
        if (saved.contains(',')) return null
        if (archivedThread(saved) != null) return saved
        if (saved.startsWith("s:") && saved.length > 2) return saved
        return null
    }

    /**
     * Pin or unpin the chat [key] in [order]. A new pin goes to the bottom of the
     * pins, so the order the person made does not change.
     */
    fun pinChange(order: List<String>, key: String, on: Boolean): List<String> =
        if (on) (if (key in order) order else order + key) else order - key

    /**
     * The new order of the pins: [wanted] first, but only chats that are
     * still pinned; a pin that [wanted] does not name keeps its place at the
     * end. So a pin made while the person was dragging is not lost.
     */
    fun reorderPins(order: List<String>, wanted: List<String>): List<String> {
        val now = order.toSet()
        val first = wanted.filter { it in now }.distinct()
        return first + order.filter { it !in first }
    }

    /** At most this many pictures go in one picture text (chat_screen.dart). */
    const val MAX_SHARED_PICTURES = 5

    /** The id in a text's key ("s12"), or null if it is not of this [kind] ("s" or "m"). */
    fun idInKey(textKey: String, kind: String): Long? {
        if (!textKey.startsWith(kind)) return null
        return textKey.removePrefix(kind).toLongOrNull()
    }

    /** Shared words longer than this are cut: no one types a text this long. */
    const val MAX_SHARED_CHARS = 5000

    /** The chat of a face in the share menu (ChatShortcuts.id), or null. */
    fun sharedThread(shortcutId: String?): Long? {
        if (shortcutId == null || !shortcutId.startsWith("thread_")) return null
        val thread = shortcutId.removePrefix("thread_").toLongOrNull() ?: return null
        return if (thread >= 0) thread else null
    }

    /**
     * The chat of a share-menu face, only if this app offers that face:
     * [offered] maps each of the app's shortcut ids to its categories.
     */
    fun offeredFaceThread(shortcutId: String?, offered: Map<String, Set<String>?>, shareCategory: String): Long? {
        val thread = sharedThread(shortcutId) ?: return null
        val categories = offered[shortcutId] ?: return null
        return if (categories.contains(shareCategory)) thread else null
    }

    /** The words another app shared: its text, or its subject if it gave no text. */
    fun sharedWords(text: String?, subject: String?): String? {
        val words = if (text.isNullOrBlank()) subject?.trim() else text.trim()
        if (words.isNullOrEmpty()) return null
        return if (words.length > MAX_SHARED_CHARS) words.take(MAX_SHARED_CHARS) else words
    }

    /**
     * True if the app may read a shared file. Only a content link from
     * another app: a "file://" link, a link to this app's own files, or a
     * link that this app can open only by its OWN permission (texts,
     * contacts) could send private data out in a picture text.
     * [holdsProviderPermission]: this app holds the provider's read permission.
     */
    fun mayReadShared(
        scheme: String?, providerPackage: String?, ownPackage: String,
        holdsProviderPermission: Boolean,
    ): Boolean {
        if (scheme?.lowercase() != "content") return false
        if (providerPackage == null) return false
        if (providerPackage == ownPackage) return false
        return !holdsProviderPermission
    }

    private val CONTACT_CARD_TYPES = setOf("text/x-vcard", "text/vcard", "text/directory")
    private val UNKNOWN_TYPES = setOf("", "*/*", "application/octet-stream")
    private const val ANDROID_APP_TYPE = "application/vnd.android.package-archive"

    /**
     * The type to open an attached file with. A phone may send a file with no
     * real type; then the end of its name tells ([typeOfExtension]).
     */
    fun fileType(mime: String, name: String, typeOfExtension: (String) -> String?): String {
        val type = mime.substringBefore(';').trim().lowercase()
        if (type in CONTACT_CARD_TYPES) return "text/x-vcard"
        if (type !in UNKNOWN_TYPES) return type
        val extension = name.substringAfterLast('.', "").lowercase()
        return typeOfExtension(extension) ?: "application/octet-stream"
    }

    /** True for an app file (APK): a text is no safe place to get an app from. */
    fun isAndroidApp(type: String, name: String): Boolean =
        type == ANDROID_APP_TYPE || name.trim().lowercase().endsWith(".apk")

    /** True for a contact card, from its type or its name. */
    fun isContactCard(mime: String, name: String): Boolean =
        mime.substringBefore(';').trim().lowercase() in CONTACT_CARD_TYPES ||
            name.lowercase().endsWith(".vcf")

    /**
     * A safe file name for the copy of an attached file. The sender chose
     * [name], so it must not point to another folder.
     */
    fun copyName(name: String, extension: String?, partId: Long): String {
        val safe = name.map { if (it.isLetterOrDigit() || it in " ._-") it else '_' }
            .joinToString("").trim().trimStart('.').takeLast(80)
        val base = safe.ifBlank { "file_$partId" }
        if ('.' in base || extension == null) return base
        return "$base.$extension"
    }

    /** The end of the file name of a picture to send. */
    fun pictureExtension(mimeType: String): String = when (mimeType) {
        Attachment.GIF -> "gif"
        Attachment.PNG -> "png"
        else -> "jpg"
    }

    /** True if [bytes] are a GIF. A file's own start tells more than its name. */
    fun isGif(bytes: ByteArray): Boolean {
        val mark = "GIF8".toByteArray(Charsets.US_ASCII)
        return bytes.size > mark.size && bytes.copyOf(mark.size).contentEquals(mark)
    }

    /** What a shared file is, from its type. */
    fun sharedKind(type: String?): SharedKind {
        val t = type?.lowercase() ?: return SharedKind.OTHER
        if (t.startsWith("image/")) return SharedKind.PICTURE
        if (t.startsWith("video/")) return SharedKind.VIDEO
        return SharedKind.OTHER
    }

    /** Sound in a video text: mono speech quality, in bits per second. */
    const val VIDEO_AUDIO_BITRATE = 32_000

    /** Below this the picture is too blurry to be worth sending. */
    const val VIDEO_MIN_BITRATE = 64_000

    /** Above this a short video looks no better on a phone screen. */
    const val VIDEO_MAX_BITRATE = 1_200_000

    /**
     * How to make a video of [durationMs] fit in [budgetBytes]: the bit
     * rates and the height. Null if it is too long to fit even blurry.
     */
    fun videoPlan(durationMs: Long, budgetBytes: Int): VideoPlan? {
        if (durationMs <= 0 || budgetBytes <= 0) return null
        // The file's own boxes and headers take some room too.
        val usableBits = budgetBytes.toLong() * 8 * 85 / 100
        val totalBitrate = usableBits * 1000 / durationMs
        val videoBitrate = totalBitrate - VIDEO_AUDIO_BITRATE
        if (videoBitrate < VIDEO_MIN_BITRATE) return null
        val bitrate = minOf(videoBitrate, VIDEO_MAX_BITRATE.toLong()).toInt()
        return VideoPlan(bitrate, VIDEO_AUDIO_BITRATE, shortSideFor(bitrate))
    }

    /**
     * The next try after an encode of [last] gave [gotBytes], more than
     * [budgetBytes]. An encoder can miss the asked rate by a lot, so the
     * rate drops by as much as it missed, with room to spare. If the file
     * did not shrink since the try before ([previousBytes], 0 for none),
     * the encoder ignores the rate: then the picture gets fewer dots. Null
     * when there is nothing left to try.
     */
    fun nextVideoTry(last: VideoPlan, budgetBytes: Int, gotBytes: Int, previousBytes: Int): VideoPlan? {
        if (gotBytes <= budgetBytes) return last
        val scaled = last.videoBitrate.toLong() * budgetBytes / gotBytes * 85 / 100
        val bitrate = maxOf(VIDEO_MIN_BITRATE.toLong(), scaled).toInt()
        val stuck = previousBytes > 0 && gotBytes.toLong() * 100 >= previousBytes.toLong() * 95
        val atLowestRate = last.videoBitrate <= VIDEO_MIN_BITRATE
        if (stuck || atLowestRate) {
            val fewerDots = smallerShortSide(last.height) ?: return null
            return VideoPlan(bitrate, last.audioBitrate, fewerDots)
        }
        return VideoPlan(bitrate, last.audioBitrate, minOf(last.height, shortSideFor(bitrate)))
    }

    /** The next smaller short side to try, or null below the smallest. */
    fun smallerShortSide(shortSide: Int): Int? {
        for (side in intArrayOf(360, 240, 144)) {
            if (side < shortSide) return side
        }
        return null
    }

    /** The short side of the picture that a video [bitrate] is worth. */
    fun shortSideFor(bitrate: Int): Int = when {
        bitrate < 200_000 -> 240
        bitrate < 500_000 -> 360
        else -> 480
    }

    /** The longest video, in whole seconds, that [budgetBytes] can hold. */
    fun longestVideoSeconds(budgetBytes: Int): Int {
        val usableBits = budgetBytes.toLong() * 8 * 85 / 100
        return (usableBits / (VIDEO_MIN_BITRATE + VIDEO_AUDIO_BITRATE)).toInt()
    }
}

/** A file another app shared: a picture or a video can be sent. */
enum class SharedKind { PICTURE, VIDEO, OTHER }

/** Bit rates and the picture's short side for a video text (Logic.videoPlan). */
data class VideoPlan(val videoBitrate: Int, val audioBitrate: Int, val height: Int)
