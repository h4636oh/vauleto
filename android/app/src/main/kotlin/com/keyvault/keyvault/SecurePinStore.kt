package com.keyvault.keyvault

import android.content.Context
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import org.json.JSONArray
import java.nio.ByteBuffer
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

/**
 * Stores pinned credential payloads encrypted with an Android Keystore AES key.
 * Plaintext values never remain in SharedPreferences.
 */
object SecurePinStore {
    private const val PREFS = "KeyVaultPrefs"
    private const val KEY_ENCRYPTED_PINS = "pinned_targets_encrypted"
    private const val KEY_LEGACY_ARRAY = "pinned_targets_json"
    private const val KEY_LEGACY_SINGLE = "pinned_target_json"
    private const val KEY_SESSION = "vault_session_unlocked"
    private const val KEYSTORE_ALIAS = "vaulet_pinned_secrets_aes"
    private const val GCM_TAG_BITS = 128

    fun setSessionUnlocked(context: Context, unlocked: Boolean) {
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
            .edit()
            .putBoolean(KEY_SESSION, unlocked)
            .apply()
    }

    fun isSessionUnlocked(context: Context): Boolean {
        return context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
            .getBoolean(KEY_SESSION, false)
    }

    fun savePinsJson(context: Context, jsonArray: String) {
        val prefs = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        val encrypted = encrypt(jsonArray.toByteArray(Charsets.UTF_8))
        prefs.edit()
            .putString(KEY_ENCRYPTED_PINS, encrypted)
            .remove(KEY_LEGACY_ARRAY)
            .remove(KEY_LEGACY_SINGLE)
            .apply()
    }

    fun clearPins(context: Context) {
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
            .edit()
            .remove(KEY_ENCRYPTED_PINS)
            .remove(KEY_LEGACY_ARRAY)
            .remove(KEY_LEGACY_SINGLE)
            .apply()
    }

    fun loadPinsJson(context: Context): String {
        val prefs = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        val encrypted = prefs.getString(KEY_ENCRYPTED_PINS, null)
        if (!encrypted.isNullOrEmpty()) {
            return try {
                String(decrypt(encrypted), Charsets.UTF_8)
            } catch (_: Exception) {
                "[]"
            }
        }

        // One-time migration from legacy plaintext prefs, then wipe plaintext.
        val legacyArray = prefs.getString(KEY_LEGACY_ARRAY, null)
        if (!legacyArray.isNullOrEmpty()) {
            savePinsJson(context, legacyArray)
            return legacyArray
        }
        val legacySingle = prefs.getString(KEY_LEGACY_SINGLE, null)
        if (!legacySingle.isNullOrEmpty()) {
            val wrapped = JSONArray().put(
                org.json.JSONObject(legacySingle)
            ).toString()
            savePinsJson(context, wrapped)
            return wrapped
        }
        return "[]"
    }

    private fun getOrCreateKey(): SecretKey {
        val keyStore = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        val existing = keyStore.getKey(KEYSTORE_ALIAS, null) as? SecretKey
        if (existing != null) return existing

        val keyGenerator = KeyGenerator.getInstance(
            KeyProperties.KEY_ALGORITHM_AES,
            "AndroidKeyStore"
        )
        val spec = KeyGenParameterSpec.Builder(
            KEYSTORE_ALIAS,
            KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT
        )
            .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
            .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
            .setKeySize(256)
            .build()
        keyGenerator.init(spec)
        return keyGenerator.generateKey()
    }

    private fun encrypt(plaintext: ByteArray): String {
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.ENCRYPT_MODE, getOrCreateKey())
        val iv = cipher.iv
        val ciphertext = cipher.doFinal(plaintext)
        val packed = ByteBuffer.allocate(1 + iv.size + ciphertext.size)
            .put(iv.size.toByte())
            .put(iv)
            .put(ciphertext)
            .array()
        return Base64.encodeToString(packed, Base64.NO_WRAP)
    }

    private fun decrypt(payload: String): ByteArray {
        val packed = Base64.decode(payload, Base64.NO_WRAP)
        val buffer = ByteBuffer.wrap(packed)
        val ivLen = buffer.get().toInt() and 0xFF
        val iv = ByteArray(ivLen)
        buffer.get(iv)
        val ciphertext = ByteArray(buffer.remaining())
        buffer.get(ciphertext)
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.DECRYPT_MODE, getOrCreateKey(), GCMParameterSpec(GCM_TAG_BITS, iv))
        return cipher.doFinal(ciphertext)
    }
}
