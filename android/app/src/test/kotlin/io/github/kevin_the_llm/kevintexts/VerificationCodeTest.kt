package io.github.kevin_the_llm.kevintexts

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class VerificationCodeTest {
    private fun assertCode(code: String, body: String) =
        assertEquals(body, code, VerificationCode.find(body))

    private fun assertNoCode(body: String) = assertNull(body, VerificationCode.find(body))

    @Test fun usualSignInTexts() {
        assertCode("123456", "Your verification code is 123456.")
        assertCode("123456", "123456 is your Example OTP. Do not share it.")
        assertCode("4821", "Your Example code: 4821. Never share this code.")
        assertCode("90210774", "Use 90210774 as your one-time password")
        assertCode("747723", "Your code is 747723.\n\n@example.com #747723")
    }

    @Test fun theCodeIsCopiedAsItIsTypedIn() {
        assertCode("123456", "G-123456 is your Google verification code.")
        assertCode("123456", "Your Example code is 123-456")
        assertCode("123456", "Your Example code is 123 456. It ends in 10 minutes.")
        assertCode("R3F5K", "Your Example access code: R3F5K")
    }

    @Test fun otherNumbersInTheTextAreNotTheCode() {
        assertCode("123456", "Example Bank: code 123456 for $2500.00 on 01/02/2027")
        assertCode("123456", "The code for your card ending in 4321 is 123456")
        assertCode("123456", "Account 5678: your code is 123456")
        assertCode("123456", "Your code is 123456. Not you? Call 312-555-0142")
    }

    @Test fun textsWithNoSignInCode() {
        assertNoCode("Dinner at 1830 on 12/05/2027?")
        assertNoCode("Your order 123456 has shipped")
        assertNoCode("Never share your code with anyone")
        assertNoCode("Use promo code 20277 at the shop")
        assertNoCode("Get 20% off with code SAVE20")
        assertNoCode("What is your zip code? Mine is 62704")
        assertNoCode("Lost the code, call me: 312 555 0142 or (312) 555-0143")
        assertNoCode("The code is at https://example.com/code/123456?pin=123456")
        assertNoCode("")
    }

    @Test fun aVeryLongTextIsNotSearched() {
        assertNoCode("code 123456 " + "a".repeat(1000))
    }
}
