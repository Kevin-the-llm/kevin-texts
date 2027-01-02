package io.github.kevin_the_llm.kevintexts

import java.security.GeneralSecurityException
import java.security.MessageDigest
import java.security.SecureRandom
import javax.crypto.Cipher
import javax.crypto.spec.GCMParameterSpec
import javax.crypto.spec.SecretKeySpec

/** A sealed picture for the relay. [key] and [hash] go to the chat inside an MLS message. */
class SealedPicture(val sealed: ByteArray, val key: ByteArray, val hash: ByteArray)

/**
 * Seals one picture of a secure chat with AES-256-GCM and a key of its own.
 * The picture is too big for an MLS message, so it goes through the relay
 * beside it. The hash is of the sealed bytes: nobody else who has the key
 * can swap the picture for another one.
 */
object PictureSeal {
    private const val AES_GCM = "AES/GCM/NoPadding"
    private const val KEY_BYTES = 32
    private const val IV_BYTES = 12
    private const val TAG_BITS = 128

    fun seal(picture: ByteArray): SealedPicture {
        val random = SecureRandom()
        val key = ByteArray(KEY_BYTES).also { random.nextBytes(it) }
        val iv = ByteArray(IV_BYTES).also { random.nextBytes(it) }
        val cipher = Cipher.getInstance(AES_GCM)
        cipher.init(Cipher.ENCRYPT_MODE, SecretKeySpec(key, "AES"), GCMParameterSpec(TAG_BITS, iv))
        val sealed = iv + cipher.doFinal(picture)
        return SealedPicture(sealed, key, hashOf(sealed))
    }

    /** The picture, or null when the bytes are not the ones the sender sealed. */
    fun open(sealed: ByteArray, key: ByteArray, hash: ByteArray): ByteArray? {
        if (key.size != KEY_BYTES || sealed.size <= IV_BYTES) return null
        if (!MessageDigest.isEqual(hashOf(sealed), hash)) return null
        return try {
            val cipher = Cipher.getInstance(AES_GCM)
            cipher.init(Cipher.DECRYPT_MODE, SecretKeySpec(key, "AES"),
                GCMParameterSpec(TAG_BITS, sealed, 0, IV_BYTES))
            cipher.doFinal(sealed, IV_BYTES, sealed.size - IV_BYTES)
        } catch (e: GeneralSecurityException) {
            null
        }
    }

    private fun hashOf(bytes: ByteArray): ByteArray = MessageDigest.getInstance("SHA-256").digest(bytes)
}
