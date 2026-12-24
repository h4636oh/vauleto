package com.h4636oh.vauleto

import android.content.Context
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import java.nio.ByteBuffer
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

/**
 * Small encrypted blobs (reminders) that background work can read, sealed
 * with AES-GCM under a Keystore key that needs no user auth.
 *
 * (Object, file and key names kept for storage compatibility with earlier
 * builds, which also kept autofill data here; see [purgeRemovedFeatureData].)
 */
object KeyboardCredentialStore {
    // Old "vaulet" names below are stored on devices: renaming would lose data.
    private const val PREFS = "VauletKeyboardPrefs"
    private const val AES_ALIAS = "vaulet_keyboard_creds_aes"
    private const val GCM_TAG_BITS = 128

    // Left behind by features that no longer exist (autofill, Quick Settings
    // tile, home-screen widget).
    private val REMOVED_KEYS = listOf("keyboard_credentials_encrypted", "autofill_labels", "autofill_values")
    private val REMOVED_ALIASES = listOf("vaulet_autofill_values_rsa", "vaulet_pinned_secrets_aes")
    private val REMOVED_PREFS = listOf("VauletoPrefs", "KeyVaultPrefs")

    private fun prefs(context: Context) = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)

    fun putEncrypted(context: Context, key: String, value: String) {
        prefs(context).edit().putString("blob_$key", aesEncrypt(value.toByteArray(Charsets.UTF_8))).apply()
    }

    fun getEncrypted(context: Context, key: String): String? =
        prefs(context).getString("blob_$key", null)?.let { decryptOrNull(it) }

    /**
     * Wipes document fields, pinned values and widget titles that earlier
     * builds stored for autofill, the Quick Settings tile and the widget.
     * Cheap when there is nothing left, so it runs on every launch.
     */
    fun purgeRemovedFeatureData(context: Context) {
        try {
            val p = prefs(context)
            if (REMOVED_KEYS.any { p.contains(it) }) {
                p.edit().apply { REMOVED_KEYS.forEach { remove(it) } }.apply()
            }
            for (name in REMOVED_PREFS) {
                val old = context.getSharedPreferences(name, Context.MODE_PRIVATE)
                if (old.all.isNotEmpty()) old.edit().clear().commit()
                context.deleteSharedPreferences(name)
            }
            val ks = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
            for (alias in REMOVED_ALIASES) {
                if (ks.containsAlias(alias)) ks.deleteEntry(alias)
            }
        } catch (_: Exception) {
            // Best effort: never block app start on cleanup.
        }
    }

    private fun decryptOrNull(payload: String): String? = try {
        String(aesDecrypt(payload), Charsets.UTF_8)
    } catch (_: Exception) {
        null
    }

    private fun aesKey(): SecretKey {
        val keyStore = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        (keyStore.getKey(AES_ALIAS, null) as? SecretKey)?.let { return it }
        val keyGenerator = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore")
        keyGenerator.init(
            KeyGenParameterSpec.Builder(AES_ALIAS, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                .setKeySize(256)
                .build()
        )
        return keyGenerator.generateKey()
    }

    private fun aesEncrypt(plaintext: ByteArray): String {
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.ENCRYPT_MODE, aesKey())
        val iv = cipher.iv
        val ciphertext = cipher.doFinal(plaintext)
        val packed = ByteBuffer.allocate(1 + iv.size + ciphertext.size)
            .put(iv.size.toByte())
            .put(iv)
            .put(ciphertext)
            .array()
        return Base64.encodeToString(packed, Base64.NO_WRAP)
    }

    private fun aesDecrypt(payload: String): ByteArray {
        val buffer = ByteBuffer.wrap(Base64.decode(payload, Base64.NO_WRAP))
        val iv = ByteArray(buffer.get().toInt() and 0xFF)
        buffer.get(iv)
        val ciphertext = ByteArray(buffer.remaining())
        buffer.get(ciphertext)
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.DECRYPT_MODE, aesKey(), GCMParameterSpec(GCM_TAG_BITS, iv))
        return cipher.doFinal(ciphertext)
    }
}
