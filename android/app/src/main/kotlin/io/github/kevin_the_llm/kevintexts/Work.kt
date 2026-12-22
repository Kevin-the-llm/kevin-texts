package io.github.kevin_the_llm.kevintexts

import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors

/**
 * Background threads for the text store.
 *
 * [thread]: every job that CHANGES the store (send, mark read, delete), one
 * at a time, so two of them never interleave.
 * [list]: building the chat list. It can take a while on a phone with years
 * of texts, so it has its own thread.
 * [read]: reading one chat's texts. Its own thread, so an open chat never
 * waits behind the chat list or a send.
 */
object Work {
    val thread: ExecutorService = Executors.newSingleThreadExecutor()
    val list: ExecutorService = Executors.newSingleThreadExecutor()

    /** The quick first chat list (the newest chats only). */
    val first: ExecutorService = Executors.newSingleThreadExecutor()
    val read: ExecutorService = Executors.newSingleThreadExecutor()

    /** Searching every text. It can take a while on a phone with years of texts. */
    val search: ExecutorService = Executors.newSingleThreadExecutor()

    /** Getting a shared or picked picture or video ready. A video takes many seconds. */
    val media: ExecutorService = Executors.newSingleThreadExecutor()
}
