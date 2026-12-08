package io.github.kevin_the_llm.securebox;

import android.content.Context;
import android.content.SharedPreferences;
import android.security.keystore.KeyGenParameterSpec;
import android.security.keystore.KeyProperties;
import android.util.Base64;

import java.nio.charset.StandardCharsets;
import java.security.KeyStore;

import javax.crypto.Cipher;
import javax.crypto.KeyGenerator;
import javax.crypto.SecretKey;
import javax.crypto.spec.GCMParameterSpec;

/**
 * Values sealed with AES-256-GCM. The key is made in Android's Keystore and
 * never leaves it. It needs no unlock, so work in the background can still
 * read the login.
 */
final class SecureBox {
    private static final String KEYSTORE = "AndroidKeyStore";
    private static final String KEY_ALIAS = "secure_box_aes_256";
    private static final String PREFERENCES = "secure_box";
    private static final String TRANSFORMATION = "AES/GCM/NoPadding";
    private static final int TAG_BITS = 128;

    private final SharedPreferences preferences;

    SecureBox(Context context) {
        preferences = context.getSharedPreferences(PREFERENCES, Context.MODE_PRIVATE);
    }

    /** The value saved under name, or null when nothing is saved. */
    synchronized String read(String name) throws Exception {
        String sealed = preferences.getString(name, null);
        if (sealed == null) {
            return null;
        }
        return open(name, sealed);
    }

    /** Seals value and saves it under name. */
    synchronized void write(String name, String value) throws Exception {
        String sealed = seal(name, value);
        if (!preferences.edit().putString(name, sealed).commit()) {
            throw new IllegalStateException("The phone did not save " + name);
        }
    }

    /** Forgets the value under name. */
    synchronized void delete(String name) {
        preferences.edit().remove(name).commit();
    }

    /** Forgets every saved value. The key stays, for the next write. */
    synchronized void deleteAll() {
        preferences.edit().clear().commit();
    }

    /** "iv:ciphertext" in Base64. The name is bound in, so values can't be swapped. */
    private String seal(String name, String value) throws Exception {
        Cipher cipher = Cipher.getInstance(TRANSFORMATION);
        cipher.init(Cipher.ENCRYPT_MODE, key());
        cipher.updateAAD(name.getBytes(StandardCharsets.UTF_8));
        byte[] ciphertext = cipher.doFinal(value.getBytes(StandardCharsets.UTF_8));
        return encode(cipher.getIV()) + ":" + encode(ciphertext);
    }

    /** Opens what seal made. Throws when it was changed or the key is gone. */
    private String open(String name, String sealed) throws Exception {
        String[] parts = sealed.split(":", 2);
        if (parts.length != 2) {
            throw new IllegalStateException("The saved value of " + name + " is damaged");
        }
        byte[] iv = Base64.decode(parts[0], Base64.NO_WRAP);
        byte[] ciphertext = Base64.decode(parts[1], Base64.NO_WRAP);
        Cipher cipher = Cipher.getInstance(TRANSFORMATION);
        cipher.init(Cipher.DECRYPT_MODE, key(), new GCMParameterSpec(TAG_BITS, iv));
        cipher.updateAAD(name.getBytes(StandardCharsets.UTF_8));
        return new String(cipher.doFinal(ciphertext), StandardCharsets.UTF_8);
    }

    /**
     * The Keystore key, made on first use. Locked for the whole process: each
     * Flutter engine has its own SecureBox, and two keys made at once would
     * leave values sealed with the one that was replaced.
     */
    private static synchronized SecretKey key() throws Exception {
        KeyStore keyStore = KeyStore.getInstance(KEYSTORE);
        keyStore.load(null);
        if (keyStore.containsAlias(KEY_ALIAS)) {
            return (SecretKey) keyStore.getKey(KEY_ALIAS, null);
        }
        return makeKey();
    }

    /** AES-256 for GCM only. Keystore picks every IV, so none is ever reused. */
    private static SecretKey makeKey() throws Exception {
        KeyGenParameterSpec spec = new KeyGenParameterSpec.Builder(
                KEY_ALIAS, KeyProperties.PURPOSE_ENCRYPT | KeyProperties.PURPOSE_DECRYPT)
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                .setKeySize(256)
                .setRandomizedEncryptionRequired(true)
                .build();
        KeyGenerator generator = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, KEYSTORE);
        generator.init(spec);
        return generator.generateKey();
    }

    private static String encode(byte[] bytes) {
        return Base64.encodeToString(bytes, Base64.NO_WRAP);
    }
}
