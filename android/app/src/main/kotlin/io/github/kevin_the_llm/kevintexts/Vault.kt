package io.github.kevin_the_llm.kevintexts

import android.content.Context
import org.json.JSONObject

/**
 * Secure chat's login on this phone: the relay's address, this phone's relay
 * token and its account. One small sealed file (see [SealedFile]).
 */
class Vault(context: Context) {
    private val file = SealedFile(context, "vault")

    /** What was saved, or null: nothing saved, or a file that can't be opened. */
    fun read(): JSONObject? {
        val bytes = file.read() ?: return null
        return try {
            JSONObject(String(bytes, Charsets.UTF_8))
        } catch (e: Exception) {
            null
        }
    }

    /** Save [value]; null takes the file away. */
    fun write(value: JSONObject?) {
        file.write(value?.toString()?.toByteArray(Charsets.UTF_8))
    }
}
