package io.github.kevin_the_llm.kevintexts

import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Test

class PictureSealTest {
    private val picture = ByteArray(5000) { it.toByte() }

    @Test fun aSealedPictureOpensWithItsKeyAndHash() {
        val made = PictureSeal.seal(picture)
        assertArrayEquals(picture, PictureSeal.open(made.sealed, made.key, made.hash))
    }

    @Test fun everyPictureGetsAKeyOfItsOwn() {
        val first = PictureSeal.seal(picture)
        val second = PictureSeal.seal(picture)
        assertFalse(first.key.contentEquals(second.key))
        assertFalse(first.sealed.contentEquals(second.sealed))
    }

    @Test fun aChangedPictureDoesNotOpen() {
        val made = PictureSeal.seal(picture)
        made.sealed[100] = (made.sealed[100] + 1).toByte()
        assertNull(PictureSeal.open(made.sealed, made.key, made.hash))
    }

    @Test fun anotherPictureSealedWithTheSameKeyDoesNotOpen() {
        val made = PictureSeal.seal(picture)
        val other = PictureSeal.seal(ByteArray(10))
        assertNull(PictureSeal.open(other.sealed, other.key, made.hash))
    }

    @Test fun aBadKeyOrTooFewBytesGiveNothing() {
        val made = PictureSeal.seal(picture)
        assertNull(PictureSeal.open(made.sealed, ByteArray(3), made.hash))
        assertNull(PictureSeal.open(ByteArray(4), made.key, made.hash))
    }
}
