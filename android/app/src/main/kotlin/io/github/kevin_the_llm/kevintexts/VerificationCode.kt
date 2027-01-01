// Finds the sign-in code in a text. No Android in it, so plain unit tests
// can prove it (VerificationCodeTest).
package io.github.kevin_the_llm.kevintexts

object VerificationCode {
    /** A text has to say that it holds a code, or its numbers are left alone. */
    private val CODE_WORD = Regex(
        """\b(?:code|passcode|otp|pin|2fa|one[- ]time password)\b""",
        RegexOption.IGNORE_CASE,
    )

    /** Shops and addresses have codes too, and those are not for signing in. */
    private val OTHER_CODE = Regex(
        """\b(?:promo|coupon|discount|voucher|checkout|zip|area|postal|dress|qr|source) ?code|""" +
            """\b(?:promo|coupon|discount|voucher)\b|\d ?% off""",
        RegexOption.IGNORE_CASE,
    )

    // Not a piece of an amount, a date, a link, a longer number or a word.
    private const val NOT_AFTER = """(?<![\w$€£.,/=&+-])(?<!\d )"""
    private const val NOT_BEFORE = """(?![\w/%-]| \d|[.,:]\d)"""

    /** "123456", and "G-123456", where only the digits are typed in. */
    private val DIGITS = Regex("""$NOT_AFTER(?:[A-Z]{1,3}-)?(\d{4,8})$NOT_BEFORE""")

    /** "123-456" or "123 456". */
    private val TWO_HALVES = Regex("""$NOT_AFTER(\d{3}[ -]\d{3})$NOT_BEFORE""")

    /** "R3F5K": capital letters and digits, with at least one of each. */
    private val LETTERS_AND_DIGITS =
        Regex("""$NOT_AFTER(?=[A-Z]*\d)(?=\d*[A-Z])([A-Z\d]{5,8})$NOT_BEFORE""")

    /** What stands before a number that is not the code: "card ending in 1234". */
    private val OTHER_NUMBER = Regex(
        """(?:ending|ending in|account|acct|card|order|ref|call|dial|text|\*)[ #:]*$""",
        RegexOption.IGNORE_CASE,
    )

    /** A real code stands close to the word "code". */
    private const val MAX_DISTANCE = 80

    /** A sign-in text is short. A long one is not searched. */
    private const val MAX_LENGTH = 1000

    /**
     * The sign-in code in [body], as it is typed in, or null. With several
     * numbers it is the one closest to the word "code".
     */
    fun find(body: String): String? {
        if (body.length > MAX_LENGTH || OTHER_CODE.containsMatchIn(body)) return null
        val codeWords = CODE_WORD.findAll(body).map { it.range }.toList()
        var closest: String? = null
        var closestDistance = MAX_DISTANCE + 1
        for (pattern in listOf(DIGITS, TWO_HALVES, LETTERS_AND_DIGITS)) {
            for (match in pattern.findAll(body)) {
                if (isOtherNumber(body, match.range.first)) continue
                for (codeWord in codeWords) {
                    val distance = distanceBetween(codeWord, match.range)
                    if (distance >= closestDistance) continue
                    closest = match.groupValues[1]
                    closestDistance = distance
                }
            }
        }
        return closest?.filter { it.isLetterOrDigit() }
    }

    /** The words just before [start] say that the number is something else. */
    private fun isOtherNumber(body: String, start: Int): Boolean {
        val wordsBefore = body.substring(maxOf(0, start - 20), start)
        return OTHER_NUMBER.containsMatchIn(wordsBefore)
    }

    /** How many characters are between two pieces of a text. */
    private fun distanceBetween(codeWord: IntRange, number: IntRange): Int {
        if (number.first > codeWord.last) return number.first - codeWord.last
        return codeWord.first - number.last
    }
}
