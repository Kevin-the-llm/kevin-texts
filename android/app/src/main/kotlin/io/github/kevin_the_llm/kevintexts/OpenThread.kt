package io.github.kevin_the_llm.kevintexts

/** The plain chat that is on the screen now, so its texts do not notify. */
class OpenThread {
    @Volatile var thread: Long = NONE
        private set
    private var owner: Any? = null

    /** [screen] shows [thread], or no chat ([NONE]). */
    @Synchronized fun set(screen: Any, thread: Long) {
        if (thread == NONE) {
            clear(screen)
            return
        }
        owner = screen
        this.thread = thread
    }

    /** [screen] shows no chat. A newer screen's chat stays. */
    @Synchronized fun clear(screen: Any) {
        if (owner !== screen) return
        owner = null
        thread = NONE
    }

    companion object {
        const val NONE = -1L
    }
}
