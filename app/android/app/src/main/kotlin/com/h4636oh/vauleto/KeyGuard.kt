package com.h4636oh.vauleto

import android.os.Build
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyPermanentlyInvalidatedException
import android.security.keystore.KeyProperties
import android.security.keystore.UserNotAuthenticatedException
import androidx.biometric.BiometricManager.Authenticators
import androidx.biometric.BiometricPrompt
import androidx.core.content.ContextCompat
import androidx.fragment.app.FragmentActivity
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

/**
 * Wraps the vault's database key with an Android Keystore key that needs the
 * owner to prove who they are (fingerprint or device PIN). Without that
 * proof the database key can't be recovered, even by code running as this
 * app.
 *
 * Two kinds of wrapping key:
 *
 * - Per use (Android 11+, alias v2): the key works only for the one cipher
 *   operation that Vauleto's own unlock prompt was shown for (a
 *   BiometricPrompt CryptoObject). Unlocking the phone, or any other prompt,
 *   does not open it. This is the normal key on Android 11+.
 * - Time window (alias v1): works for [AUTH_SECONDS] after any successful
 *   fingerprint or screen-lock check. Used below Android 11, where a per-use
 *   key can't offer the PIN as a fallback; on Android 11+ only kept as a
 *   fallback copy until the per-use copy has opened once (see
 *   CryptoService._loadOrCreateKey).
 *
 * Both survive new fingerprints being enrolled, but Android deletes them if
 * the device's screen lock is removed: the vault can then only be brought
 * back from a backup.
 */
object KeyGuard {
    private const val CHANNEL = "com.h4636oh.vauleto/keyguard"
    private const val ALIAS = "vauleto_db_key_wrap_v1"
    private const val ALIAS_PER_USE = "vauleto_db_key_wrap_v2"
    private const val AUTH_SECONDS = 30
    private const val IV_BYTES = 12

    private val perUseSupported get() = Build.VERSION.SDK_INT >= Build.VERSION_CODES.R

    fun register(messenger: BinaryMessenger, activity: FragmentActivity) {
        MethodChannel(messenger, CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "perUse" -> result.success(perUseSupported)
                "wrap", "unwrap" -> {
                    val data = call.argument<ByteArray>("data")
                        ?: return@setMethodCallHandler result.error("bad_args", "missing data", null)
                    run(activity, call.method == "wrap", data, allowPrompt = true, result)
                }
                "unwrapPerUse" -> {
                    val blob = call.argument<ByteArray>("data")
                        ?: return@setMethodCallHandler result.error("bad_args", "missing data", null)
                    unwrapPerUse(activity, blob, result)
                }
                "wrapPerUse" -> wrapPerUse(
                    activity,
                    plain = call.argument<ByteArray>("data"),
                    legacyBlob = call.argument<ByteArray>("legacy"),
                    result = result,
                )
                "dropTimeWindowKey" -> {
                    try {
                        keyStore().deleteEntry(ALIAS)
                        result.success(null)
                    } catch (e: Exception) {
                        result.error("keyguard_failed", "${e.javaClass.simpleName}: ${e.message}", null)
                    }
                }
                else -> result.notImplemented()
            }
        }
    }

    // ------------------------------------------------------- time window (v1)

    private fun run(
        activity: FragmentActivity,
        wrap: Boolean,
        data: ByteArray,
        allowPrompt: Boolean,
        result: MethodChannel.Result,
    ) {
        try {
            result.success(if (wrap) wrap(data) else unwrap(data))
        } catch (e: UserNotAuthenticatedException) {
            // The unlock prompt's window has passed (or a weak biometric was
            // used): ask once more, with a method strong enough for the key.
            if (allowPrompt && perUseSupported) {
                prompt(activity, null, onOk = { run(activity, wrap, data, allowPrompt = false, result) }) { code, msg ->
                    result.error(code, msg, null)
                }
            } else {
                result.error("auth_required", e.message, null)
            }
        } catch (e: Exception) {
            result.error("keyguard_failed", "${e.javaClass.simpleName}: ${e.message}", null)
        }
    }

    private fun wrap(plain: ByteArray): ByteArray {
        val cipher = Cipher.getInstance(TRANSFORMATION)
        cipher.init(Cipher.ENCRYPT_MODE, timeWindowKey(createIfMissing = true))
        return cipher.iv + cipher.doFinal(plain)
    }

    private fun unwrap(blob: ByteArray): ByteArray {
        val cipher = Cipher.getInstance(TRANSFORMATION)
        cipher.init(Cipher.DECRYPT_MODE, timeWindowKey(createIfMissing = false), GCMParameterSpec(128, blob.copyOfRange(0, IV_BYTES)))
        return cipher.doFinal(blob, IV_BYTES, blob.size - IV_BYTES)
    }

    private fun timeWindowKey(createIfMissing: Boolean): SecretKey {
        (keyStore().getKey(ALIAS, null) as? SecretKey)?.let { return it }
        if (!createIfMissing) throw IllegalStateException("wrapping key is gone")
        val spec = KeyGenParameterSpec.Builder(ALIAS, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
            .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
            .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
            .setKeySize(256)
            .setUserAuthenticationRequired(true)
            .setInvalidatedByBiometricEnrollment(false)
            .apply {
                if (perUseSupported) {
                    setUserAuthenticationParameters(
                        AUTH_SECONDS,
                        KeyProperties.AUTH_BIOMETRIC_STRONG or KeyProperties.AUTH_DEVICE_CREDENTIAL,
                    )
                } else {
                    @Suppress("DEPRECATION")
                    setUserAuthenticationValidityDurationSeconds(AUTH_SECONDS)
                }
            }
            .build()
        return generate(spec)
    }

    // ---------------------------------------------------------- per use (v2)

    /** One prompt, bound to decrypting [blob]: returns the database key. */
    private fun unwrapPerUse(activity: FragmentActivity, blob: ByteArray, result: MethodChannel.Result) {
        if (!perUseSupported) return result.error("unsupported", "needs Android 11", null)
        val cipher = try {
            val key = keyStore().getKey(ALIAS_PER_USE, null) as? SecretKey
                ?: return result.error("key_gone", "per-use wrapping key is gone", null)
            Cipher.getInstance(TRANSFORMATION).apply {
                init(Cipher.DECRYPT_MODE, key, GCMParameterSpec(128, blob.copyOfRange(0, IV_BYTES)))
            }
        } catch (e: KeyPermanentlyInvalidatedException) {
            return result.error("key_gone", "per-use wrapping key was invalidated", null)
        } catch (e: Exception) {
            return result.error("keyguard_failed", "${e.javaClass.simpleName}: ${e.message}", null)
        }
        prompt(activity, cipher, onOk = { authorised ->
            try {
                result.success(authorised!!.doFinal(blob, IV_BYTES, blob.size - IV_BYTES))
            } catch (e: Exception) {
                result.error("keyguard_failed", "${e.javaClass.simpleName}: ${e.message}", null)
            }
        }) { code, msg -> result.error(code, msg, null) }
    }

    /**
     * One prompt, bound to encrypting with a fresh per-use key. The database
     * key is [plain], or else [legacyBlob] opened with the time-window key
     * (the same prompt counts for that key's window). Returns
     * `{key, perUse, timeWindow}`: the database key, its per-use wrapped copy,
     * and a time-window copy kept as a fallback until the per-use one has
     * opened once.
     */
    private fun wrapPerUse(
        activity: FragmentActivity,
        plain: ByteArray?,
        legacyBlob: ByteArray?,
        result: MethodChannel.Result,
    ) {
        if (!perUseSupported) return result.error("unsupported", "needs Android 11", null)
        if (plain == null && legacyBlob == null) return result.error("bad_args", "missing data", null)
        val cipher = try {
            // A new key each time: an old one that failed may be broken.
            keyStore().deleteEntry(ALIAS_PER_USE)
            Cipher.getInstance(TRANSFORMATION).apply { init(Cipher.ENCRYPT_MODE, newPerUseKey()) }
        } catch (e: Exception) {
            return result.error("keyguard_failed", "${e.javaClass.simpleName}: ${e.message}", null)
        }
        prompt(activity, cipher, onOk = { authorised ->
            try {
                val key = try {
                    plain ?: unwrap(legacyBlob!!)
                } catch (e: UserNotAuthenticatedException) {
                    // This phone didn't count the bound prompt for the old
                    // key's window: the caller opens it with its own prompt
                    // and comes back with the key.
                    return@prompt result.error("legacy_needs_auth", e.message, null)
                }
                val perUse = authorised!!.iv + authorised.doFinal(key)
                // The fallback copy is best effort: without it the per-use
                // copy is simply used from the next unlock on.
                val timeWindow = legacyBlob ?: try {
                    wrap(key)
                } catch (e: Exception) {
                    null
                }
                result.success(mapOf("key" to key, "perUse" to perUse, "timeWindow" to timeWindow))
            } catch (e: Exception) {
                result.error("keyguard_failed", "${e.javaClass.simpleName}: ${e.message}", null)
            }
        }) { code, msg -> result.error(code, msg, null) }
    }

    private fun newPerUseKey(): SecretKey {
        val spec = KeyGenParameterSpec.Builder(ALIAS_PER_USE, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
            .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
            .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
            .setKeySize(256)
            .setUserAuthenticationRequired(true)
            .setInvalidatedByBiometricEnrollment(false)
            // 0 seconds: every use needs its own prompt, bound to that use.
            .setUserAuthenticationParameters(0, KeyProperties.AUTH_BIOMETRIC_STRONG or KeyProperties.AUTH_DEVICE_CREDENTIAL)
            .build()
        return generate(spec)
    }

    // ------------------------------------------------------------------ shared

    private const val TRANSFORMATION = "AES/GCM/NoPadding"

    private fun keyStore(): KeyStore = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }

    private fun generate(spec: KeyGenParameterSpec): SecretKey =
        KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore")
            .apply { init(spec) }
            .generateKey()

    /**
     * Vauleto's unlock prompt. With [cipher], the prompt is bound to it and
     * [onOk] gets the now usable cipher. [onFail] gets `auth_canceled` when
     * the person backed out, `auth_failed` otherwise.
     */
    private fun prompt(
        activity: FragmentActivity,
        cipher: Cipher?,
        onOk: (Cipher?) -> Unit,
        onFail: (String, String) -> Unit,
    ) {
        val info = BiometricPrompt.PromptInfo.Builder()
            .setTitle("Unlock Vauleto")
            .setAllowedAuthenticators(Authenticators.BIOMETRIC_STRONG or Authenticators.DEVICE_CREDENTIAL)
            .build()
        val prompt = BiometricPrompt(
            activity,
            ContextCompat.getMainExecutor(activity),
            object : BiometricPrompt.AuthenticationCallback() {
                override fun onAuthenticationSucceeded(r: BiometricPrompt.AuthenticationResult) =
                    onOk(r.cryptoObject?.cipher)

                override fun onAuthenticationError(code: Int, msg: CharSequence) {
                    val canceled = code == BiometricPrompt.ERROR_USER_CANCELED ||
                        code == BiometricPrompt.ERROR_NEGATIVE_BUTTON ||
                        code == BiometricPrompt.ERROR_CANCELED
                    onFail(if (canceled) "auth_canceled" else "auth_failed", msg.toString())
                }
            },
        )
        if (cipher == null) prompt.authenticate(info) else prompt.authenticate(info, BiometricPrompt.CryptoObject(cipher))
    }
}
