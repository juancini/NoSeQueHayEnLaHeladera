package com.heladerapp

import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import java.security.GeneralSecurityException
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

/**
 * Locks a small secret with a key that never leaves this phone: it lives in the
 * Android Keystore, which doesn't give it to anyone, and no backup copies it.
 */
internal object KeyBox {
    private const val STORE = "AndroidKeyStore"
    private const val NAME = "heladera.vault"
    private const val CIPHER = "AES/GCM/NoPadding"

    /** The length of the nonce that Android makes for GCM. */
    private const val NONCE_BYTES = 12
    private const val TAG_BITS = 128

    fun wrap(value: String): String {
        val cipher = Cipher.getInstance(CIPHER)
        cipher.init(Cipher.ENCRYPT_MODE, key())
        val locked = cipher.iv + cipher.doFinal(value.toByteArray(Charsets.UTF_8))
        return Base64.encodeToString(locked, Base64.NO_WRAP)
    }

    /** Null when it can't be opened, as when it was locked on another phone. */
    fun unwrap(value: String): String? = try {
        val locked = Base64.decode(value, Base64.NO_WRAP)
        val cipher = Cipher.getInstance(CIPHER)
        val nonce = GCMParameterSpec(TAG_BITS, locked, 0, NONCE_BYTES)
        cipher.init(Cipher.DECRYPT_MODE, key(), nonce)
        String(cipher.doFinal(locked, NONCE_BYTES, locked.size - NONCE_BYTES), Charsets.UTF_8)
    } catch (error: GeneralSecurityException) {
        null
    } catch (error: IllegalArgumentException) {
        null
    }

    /** Made the first time, and kept until the app is uninstalled. */
    private fun key(): SecretKey {
        val store = KeyStore.getInstance(STORE).apply { load(null) }
        (store.getKey(NAME, null) as SecretKey?)?.let { return it }
        val purposes = KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT
        val spec = KeyGenParameterSpec.Builder(NAME, purposes)
            .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
            .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
            .build()
        return KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, STORE)
            .apply { init(spec) }
            .generateKey()
    }
}
