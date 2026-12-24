package io.github.kevin_the_llm.kevintexts

/**
 * One round with the home relay. [send] gets an answer at once. [waitForMail]
 * can wait almost a minute, so [answered] runs between the two: the screens
 * must not say "away" while the relay already answers.
 */
suspend fun relayRound(
    send: suspend () -> Unit,
    answered: () -> Unit,
    waitForMail: suspend () -> Unit,
) {
    send()
    answered()
    waitForMail()
}
