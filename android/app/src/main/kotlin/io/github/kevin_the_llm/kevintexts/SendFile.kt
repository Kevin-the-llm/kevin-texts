// The file of the send history (SendLog). One line for one failed text:
// key, time, count and JSON, with a space between.
package io.github.kevin_the_llm.kevintexts

import java.io.File
import java.io.FileOutputStream

class SendFile(private val file: File, private val max: Int) {
    /** One line. [times]: how often the same text failed the same way. */
    data class Entry(val key: String, val at: Long, val times: Int, val json: String) {
        override fun toString() = "$key $at $times $json"
    }

    /** All lines, oldest first. A damaged line, or a file far too big, is left out. */
    fun read(): List<Entry> {
        if (!file.exists()) return emptyList()
        // Never written by this app, and reading it could stop the app.
        if (file.length() > MAX_BYTES) return emptyList()
        return file.readLines().mapNotNull { parse(it) }
    }

    /** False if it could not be saved. The old file is then still whole. */
    fun add(key: String, at: Long, json: String): Boolean {
        val keep = merge(read(), Entry(key, at, 1, json), max)
        // Synced, then renamed: a stop in the middle loses nothing old.
        val fresh = File(file.parentFile, file.name + ".new")
        FileOutputStream(fresh).use { out ->
            out.write((keep.joinToString("\n") + "\n").toByteArray())
            out.flush()
            out.fd.sync()
        }
        return fresh.renameTo(file)
    }

    companion object {
        /** Each part of a long text fails on its own, within this time. */
        private const val SAME_MS = 5 * 60 * 1000L

        /** The newest 200 lines are about 50 KB. */
        private const val MAX_BYTES = 1024 * 1024L

        /** [old] with [fresh] at the end, and only the newest [max] kept. */
        fun merge(old: List<Entry>, fresh: Entry, max: Int): List<Entry> {
            val last = old.lastOrNull()
            if (last != null && isSameFailure(last, fresh)) {
                val counted = last.copy(times = last.times + 1)
                return old.dropLast(1) + counted
            }
            return (old + fresh).takeLast(max)
        }

        /** The parts of one long text fail one by one. A text with no row (id 0) is never the same. */
        private fun isSameFailure(last: Entry, fresh: Entry): Boolean {
            if (last.key != fresh.key) return false
            if (fresh.key.contains(":0:")) return false
            val waited = fresh.at - last.at
            return waited in 0..SAME_MS
        }

        /** The row ids of picture texts whose newest line is "no answer". */
        fun noAnswer(entries: List<Entry>): Set<Long> {
            val newestCode = HashMap<Long, Int>()
            for (entry in entries) {
                val keyParts = entry.key.split(':')
                if (keyParts.size != 3 || keyParts[0] != "m") continue
                val rowId = keyParts[1].toLongOrNull() ?: continue
                val code = keyParts[2].toIntOrNull() ?: continue
                newestCode[rowId] = code
            }
            val quiet = HashSet<Long>()
            for ((rowId, code) in newestCode) {
                if (rowId != 0L && code == Logic.NO_ANSWER) quiet.add(rowId)
            }
            return quiet
        }

        /** One line as an entry, or null if it is damaged. */
        fun parse(line: String): Entry? {
            val fields = line.split(' ', limit = 4)
            if (fields.size != 4) return null
            val at = fields[1].toLongOrNull() ?: return null
            val times = fields[2].toIntOrNull() ?: return null
            return Entry(fields[0], at, times, fields[3])
        }
    }
}
