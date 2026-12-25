package com.h4636oh.vauleto

import android.os.Build
import android.security.keystore.KeyGenParameterSpec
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
 * Wraps the vault's database key with an Android Keystore key that only
 * works for a short while after the owner proves who they are (fingerprint
 * or device PIN). Without that proof the database key can't be recovered,
 * even by code running as this app.
 *
 * The wrapping key survives new fingerprints being enrolled, but Android
 * deletes it if the device's screen lock is removed: the vault can then
 * only be brought back from a backup.
 */
object KeyGuard {
    private const val CHANNEL = "com.h4636oh.vauleto/keyguard"
    private const val ALIAS = "vauleto_db_key_wrap_v1"
    private const val AUTH_SECONDS = 30
    private const val IV_BYTES = 12

    fun register(messenger: BinaryMessenger, activity: FragmentActivity) {
        MethodChannel(messenger, CHANNEL).setMethodCallHandler { call, result ->
            val data = call.argument<ByteArray>("data")
            if (data == null) {
                result.error("bad_args", "missing data", null)
                return@setMethodCallHandler
            }
            val wrap = when (call.method) {
                "wrap" -> true
                "unwrap" -> false
                else -> {
                    result.notImplemented()
                    return@setMethodCallHandler
                }
            }
            run(activity, wrap, data, allowPrompt = true, result)
        }
    }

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
            if (allowPrompt && Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                prompt(activity, onOk = { run(activity, wrap, data, allowPrompt = false, result) }) {
                    result.error("auth_failed", it, null)
                }
            } else {
                result.error("auth_required", e.message, null)
            }
        } catch (e: Exception) {
            result.error("keyguard_failed", "${e.javaClass.simpleName}: ${e.message}", null)
        }
    }

    private fun wrap(plain: ByteArray): ByteArray {
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.ENCRYPT_MODE, key(createIfMissing = true))
        return cipher.iv + cipher.doFinal(plain)
    }

    private fun unwrap(blob: ByteArray): ByteArray {
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        val iv = blob.copyOfRange(0, IV_BYTES)
        cipher.init(Cipher.DECRYPT_MODE, key(createIfMissing = false), GCMParameterSpec(128, iv))
        return cipher.doFinal(blob, IV_BYTES, blob.size - IV_BYTES)
    }

    private fun key(createIfMissing: Boolean): SecretKey {
        val store = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        (store.getKey(ALIAS, null) as? SecretKey)?.let { return it }
        if (!createIfMissing) throw IllegalStateException("wrapping key is gone")

        val spec = KeyGenParameterSpec.Builder(
            ALIAS,
            KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT,
        )
            .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
            .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
            .setKeySize(256)
            .setUserAuthenticationRequired(true)
            .setInvalidatedByBiometricEnrollment(false)
            .apply {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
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
        return KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore")
            .apply { init(spec) }
            .generateKey()
    }

    private fun prompt(activity: FragmentActivity, onOk: () -> Unit, onFail: (String) -> Unit) {
        val info = BiometricPrompt.PromptInfo.Builder()
            .setTitle("Unlock Vauleto")
            .setAllowedAuthenticators(Authenticators.BIOMETRIC_STRONG or Authenticators.DEVICE_CREDENTIAL)
            .build()
        val prompt = BiometricPrompt(
            activity,
            ContextCompat.getMainExecutor(activity),
            object : BiometricPrompt.AuthenticationCallback() {
                override fun onAuthenticationSucceeded(r: BiometricPrompt.AuthenticationResult) = onOk()
                override fun onAuthenticationError(code: Int, msg: CharSequence) = onFail(msg.toString())
            },
        )
        prompt.authenticate(info)
    }
}
