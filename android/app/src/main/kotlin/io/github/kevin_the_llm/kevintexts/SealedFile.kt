package io.github.kevin_the_llm.kevintexts

import android.content.Context
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import java.io.File
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

/**
 * One file in the app's "secure" folder, sealed with AES-256-GCM. The key is
 * made in Android's key store and can't leave the phone, so a copy of the
 * file is of no use anywhere else. Secure chat keeps its login, its MLS keys
 * and its messages in these.
 */
class SealedFile(context: Context, name: String) {
    private val folder = File(context.filesDir, "secure").apply { mkdirs() }
    private val file = File(folder, name)

    /** The file's bytes, or null: nothing saved, or a file that can't be opened. */
    fun read(): ByteArray? {
        if (!file.exists()) return null
        return try {
            val sealed = file.readBytes()
            val cipher = Cipher.getInstance(AES_GCM)
            cipher.init(Cipher.DECRYPT_MODE, key(), GCMParameterSpec(TAG_BITS, sealed, 0, IV_BYTES))
            cipher.doFinal(sealed, IV_BYTES, sealed.size - IV_BYTES)
        } catch (e: Exception) {
            null
        }
    }

    /** There is a file, but it can't be opened now. */
    fun isUnreadable(): Boolean = file.exists() && read() == null

    /** Save [bytes]; null takes the file away. */
    fun write(bytes: ByteArray?) {
        if (bytes == null) {
            file.delete()
            return
        }
        val cipher = Cipher.getInstance(AES_GCM)
        cipher.init(Cipher.ENCRYPT_MODE, key())
        val sealed = cipher.iv + cipher.doFinal(bytes)
        // Written whole, then renamed: a stop in the middle leaves the old file.
        val next = File(folder, file.name + ".new")
        next.writeBytes(sealed)
        if (!next.renameTo(file)) throw java.io.IOException("could not save " + file.name)
    }

    companion object {
        /** The names of the saved files that start with [prefix]. */
        fun names(context: Context, prefix: String): List<String> {
            val all = File(context.filesDir, "secure").list() ?: return emptyList()
            return all.filter { it.startsWith(prefix) }
        }

        private const val ALIAS = "kevintexts-secure"
        private const val AES_GCM = "AES/GCM/NoPadding"
        private const val IV_BYTES = 12
        private const val TAG_BITS = 128

        /** The phone's key for these files, made the first time. */
        @Synchronized
        private fun key(): SecretKey {
            val store = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
            val existing = store.getKey(ALIAS, null) as? SecretKey
            if (existing != null) return existing
            val maker = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore")
            maker.init(
                KeyGenParameterSpec.Builder(ALIAS,
                    KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
                    .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                    .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                    .setKeySize(256)
                    .build())
            return maker.generateKey()
        }
    }
}
