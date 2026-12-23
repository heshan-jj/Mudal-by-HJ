package com.heshanj.moneyyyy

import android.content.Context
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import java.security.KeyStore
import java.security.SecureRandom
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

object SecureKeyStore {
    private const val ANDROID_KEYSTORE = "AndroidKeyStore"
    private const val KEY_ALIAS = "moneyyyy_db_key"
    private const val TRANSFORMATION = "AES/GCM/NoPadding"
    private const val GCM_TAG_BITS = 128
    private const val DB_KEY_BYTES = 32

    private const val PREFS_NAME = "moneyyyy_secure_prefs"
    private const val PREF_WRAPPED_KEY = "db_key_ct"
    private const val PREF_KEY_IV = "db_key_iv"

    private val lock = Any()

    fun getOrCreateDbKey(context: Context): ByteArray = synchronized(lock) {
        val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        val existingCt = prefs.getString(PREF_WRAPPED_KEY, null)
        val existingIv = prefs.getString(PREF_KEY_IV, null)

        if (existingCt != null && existingIv != null) {
            val ct = Base64.decode(existingCt, Base64.NO_WRAP)
            val iv = Base64.decode(existingIv, Base64.NO_WRAP)
            val key = decryptBytes(ct, iv)
            require(key.size == DB_KEY_BYTES) { "Unwrapped DB key has invalid length: ${key.size}" }
            return@synchronized key
        }

        // Refuse to silently mint a replacement key if only half of the wrapped record exists.
        if (existingCt != null || existingIv != null) {
            throw IllegalStateException("Corrupted database key metadata in SharedPreferences")
        }

        val rawKey = ByteArray(DB_KEY_BYTES)
        SecureRandom().nextBytes(rawKey)
        val (ct, iv) = encryptBytes(rawKey)
        val saved = prefs.edit()
            .putString(PREF_WRAPPED_KEY, Base64.encodeToString(ct, Base64.NO_WRAP))
            .putString(PREF_KEY_IV, Base64.encodeToString(iv, Base64.NO_WRAP))
            .commit()
        check(saved) { "Failed to persist wrapped database key" }
        rawKey
    }

    fun encryptBytes(plaintext: ByteArray): Pair<ByteArray, ByteArray> = synchronized(lock) {
        val cipher = Cipher.getInstance(TRANSFORMATION)
        cipher.init(Cipher.ENCRYPT_MODE, getOrCreateMasterKey())
        val ciphertext = cipher.doFinal(plaintext)
        ciphertext to cipher.iv
    }

    fun decryptBytes(ciphertext: ByteArray, iv: ByteArray): ByteArray = synchronized(lock) {
        val cipher = Cipher.getInstance(TRANSFORMATION)
        cipher.init(
            Cipher.DECRYPT_MODE,
            getOrCreateMasterKey(),
            GCMParameterSpec(GCM_TAG_BITS, iv),
        )
        cipher.doFinal(ciphertext)
    }

    private fun getOrCreateMasterKey(): SecretKey {
        val keyStore = KeyStore.getInstance(ANDROID_KEYSTORE).apply { load(null) }
        val existing = keyStore.getKey(KEY_ALIAS, null) as? SecretKey
        if (existing != null) {
            return existing
        }

        val keyGenerator = KeyGenerator.getInstance(
            KeyProperties.KEY_ALGORITHM_AES,
            ANDROID_KEYSTORE,
        )
        val spec = KeyGenParameterSpec.Builder(
            KEY_ALIAS,
            KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT,
        )
            .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
            .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
            .setKeySize(256)
            .build()
        keyGenerator.init(spec)
        return keyGenerator.generateKey()
    }
}
