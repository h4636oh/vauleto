package com.h4636oh.vauleto

import android.content.Context
import android.os.Build
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyPermanentlyInvalidatedException
import android.security.keystore.KeyProperties
import android.security.keystore.UserNotAuthenticatedException
import android.util.Base64
import org.json.JSONArray
import org.json.JSONObject
import java.nio.ByteBuffer
import java.security.KeyFactory
import java.security.KeyPairGenerator
import java.security.KeyStore
import java.security.PrivateKey
import java.security.spec.MGF1ParameterSpec
import java.security.spec.X509EncodedKeySpec
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec
import javax.crypto.spec.OAEPParameterSpec
import javax.crypto.spec.PSource
import javax.crypto.spec.SecretKeySpec

/**
 * Native copy of document fields for autofill, plus small encrypted blobs
 * (reminders) that background work can read.
 *
 * - Labels: AES-GCM with a Keystore key that needs no user auth, so the
 *   autofill service can show chips.
 * - Values: AES-GCM with a fresh key wrapped by a Keystore RSA key that can
 *   only decrypt within [AUTH_VALIDITY_SECONDS] of biometric / screen-lock
 *   confirmation. Writing needs no auth (public key), so the app can sync
 *   at any time.
 *
 * (Object name kept for storage compatibility with earlier builds.)
 */
object KeyboardCredentialStore {
    // Old "vaulet" names below are stored on devices: renaming would lose data.
    private const val PREFS = "VauletKeyboardPrefs"
    private const val KEY_LEGACY_CREDS = "keyboard_credentials_encrypted"
    private const val KEY_LABELS = "autofill_labels"
    private const val KEY_VALUES = "autofill_values"
    private const val AES_ALIAS = "vaulet_keyboard_creds_aes"
    private const val RSA_ALIAS = "vaulet_autofill_values_rsa"
    private const val GCM_TAG_BITS = 128
    const val AUTH_VALIDITY_SECONDS = 30

    private const val RSA_TRANSFORM = "RSA/ECB/OAEPWithSHA-256AndMGF1Padding"
    private val oaep = OAEPParameterSpec("SHA-256", "MGF1", MGF1ParameterSpec.SHA1, PSource.PSpecified.DEFAULT)

    data class Label(val label: String, val entryId: String)

    /** Thrown when values need a fresh biometric / device-credential check. */
    class AuthRequired : Exception()

    private fun prefs(context: Context) = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)

    // ------------------------------------------------------------ sync

    /** [jsonArray]: [{label, value, entryId}] from Flutter. */
    fun saveCredentialsJson(context: Context, jsonArray: String) {
        val input = try { JSONArray(jsonArray) } catch (_: Exception) { JSONArray() }
        val labels = JSONArray()
        val values = JSONArray()
        for (i in 0 until input.length()) {
            val o = input.optJSONObject(i) ?: continue
            val v = o.optString("value")
            // Long free-text notes are not useful as field suggestions.
            if (o.optString("label").isBlank() || v.isBlank() || v.length > 200) continue
            labels.put(JSONObject().put("label", o.optString("label")).put("entryId", o.optString("entryId")))
            values.put(o.optString("value"))
        }
        val sealed = sealValues(values.toString())
        prefs(context).edit()
            .putString(KEY_LABELS, aesEncrypt(labels.toString().toByteArray(Charsets.UTF_8)))
            .putString(KEY_VALUES, sealed)
            .remove(KEY_LEGACY_CREDS)
            .apply()
    }

    fun loadLabels(context: Context): List<Label> {
        val p = prefs(context)
        val raw = p.getString(KEY_LABELS, null)
        val json = if (raw != null) {
            decryptOrNull(raw)
        } else {
            p.getString(KEY_LEGACY_CREDS, null)?.let { decryptOrNull(it) }
        } ?: return emptyList()
        return try {
            val arr = JSONArray(json)
            (0 until arr.length()).mapNotNull { i ->
                arr.optJSONObject(i)?.let { Label(it.optString("label"), it.optString("entryId")) }
            }
        } catch (_: Exception) {
            emptyList()
        }
    }

    /**
     * Values in the same order as [loadLabels]. Call only right after the user
     * confirmed; throws [AuthRequired] if the confirmation window passed.
     */
    fun loadValues(context: Context): List<String> {
        val p = prefs(context)
        val sealed = p.getString(KEY_VALUES, null)
        val json: String = when {
            sealed != null -> openValues(sealed)
            else -> {
                // Build from before values were sealed.
                val legacy = p.getString(KEY_LEGACY_CREDS, null)?.let { decryptOrNull(it) } ?: "[]"
                val arr = JSONArray(legacy)
                JSONArray().apply {
                    for (i in 0 until arr.length()) put(arr.optJSONObject(i)?.optString("value") ?: "")
                }.toString()
            }
        }
        val arr = JSONArray(json)
        return (0 until arr.length()).map { arr.optString(it) }
    }

    // ------------------------------------------- generic small blobs

    fun putEncrypted(context: Context, key: String, value: String) {
        prefs(context).edit().putString("blob_$key", aesEncrypt(value.toByteArray(Charsets.UTF_8))).apply()
    }

    fun getEncrypted(context: Context, key: String): String? =
        prefs(context).getString("blob_$key", null)?.let { decryptOrNull(it) }

    // ----------------------------------------------------- value seal

    private fun sealValues(plain: String): String {
        val publicKey = try { rsaPublicKey() } catch (_: Exception) { null }
            ?: return "v1:" + aesEncrypt(plain.toByteArray(Charsets.UTF_8))

        val dataKey = KeyGenerator.getInstance("AES").apply { init(256) }.generateKey()
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.ENCRYPT_MODE, dataKey)
        val iv = cipher.iv
        val ct = cipher.doFinal(plain.toByteArray(Charsets.UTF_8))

        val rsa = Cipher.getInstance(RSA_TRANSFORM)
        rsa.init(Cipher.ENCRYPT_MODE, publicKey, oaep)
        val wrapped = rsa.doFinal(dataKey.encoded)

        fun b64(b: ByteArray) = Base64.encodeToString(b, Base64.NO_WRAP)
        return "v2:${b64(wrapped)}:${b64(iv)}:${b64(ct)}"
    }

    private fun openValues(sealed: String): String {
        if (sealed.startsWith("v1:")) {
            return String(aesDecrypt(sealed.removePrefix("v1:")), Charsets.UTF_8)
        }
        val parts = sealed.removePrefix("v2:").split(":")
        if (parts.size != 3) return "[]"
        fun d(s: String) = Base64.decode(s, Base64.NO_WRAP)

        val ks = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        val privateKey = ks.getKey(RSA_ALIAS, null) as? PrivateKey ?: return "[]"
        val rsa = Cipher.getInstance(RSA_TRANSFORM)
        try {
            rsa.init(Cipher.DECRYPT_MODE, privateKey, oaep)
        } catch (e: KeyPermanentlyInvalidatedException) {
            ks.deleteEntry(RSA_ALIAS)
            return "[]"
        } catch (e: UserNotAuthenticatedException) {
            throw AuthRequired()
        }
        val rawKey = try {
            rsa.doFinal(d(parts[0]))
        } catch (e: Exception) {
            if (e is UserNotAuthenticatedException || e.cause is UserNotAuthenticatedException) throw AuthRequired()
            throw e
        }
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.DECRYPT_MODE, SecretKeySpec(rawKey, "AES"), GCMParameterSpec(GCM_TAG_BITS, d(parts[1])))
        return String(cipher.doFinal(d(parts[2])), Charsets.UTF_8)
    }

    /** Public half as a plain key so encryption never needs the user. */
    private fun rsaPublicKey(): java.security.PublicKey {
        val ks = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        if (!ks.containsAlias(RSA_ALIAS)) {
            val spec = KeyGenParameterSpec.Builder(
                RSA_ALIAS,
                KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT,
            )
                .setKeySize(2048)
                .setDigests(KeyProperties.DIGEST_SHA256, KeyProperties.DIGEST_SHA1)
                .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_RSA_OAEP)
                .setUserAuthenticationRequired(true)
                .setInvalidatedByBiometricEnrollment(false)
                .apply {
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                        setUserAuthenticationParameters(
                            AUTH_VALIDITY_SECONDS,
                            KeyProperties.AUTH_BIOMETRIC_STRONG or KeyProperties.AUTH_DEVICE_CREDENTIAL,
                        )
                    } else {
                        @Suppress("DEPRECATION")
                        setUserAuthenticationValidityDurationSeconds(AUTH_VALIDITY_SECONDS)
                    }
                }
                .build()
            KeyPairGenerator.getInstance(KeyProperties.KEY_ALGORITHM_RSA, "AndroidKeyStore").apply {
                initialize(spec)
                generateKeyPair()
            }
        }
        val pub = ks.getCertificate(RSA_ALIAS).publicKey
        return KeyFactory.getInstance(pub.algorithm).generatePublic(X509EncodedKeySpec(pub.encoded))
    }

    // ----------------------------------------------- no-auth AES key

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
