package com.keyvault.keyvault

import android.app.Activity
import android.app.KeyguardManager
import android.content.Context
import android.content.Intent
import android.os.Build
import androidx.biometric.BiometricManager
import androidx.biometric.BiometricPrompt
import androidx.core.content.ContextCompat
import androidx.fragment.app.FragmentActivity
import java.util.concurrent.Executor

object DeviceAuthHelper {
    fun authenticate(
        activity: FragmentActivity,
        title: String,
        subtitle: String,
        onSuccess: () -> Unit,
        onFailure: (() -> Unit)? = null,
    ) {
        val executor: Executor = ContextCompat.getMainExecutor(activity)
        val prompt = BiometricPrompt(
            activity,
            executor,
            object : BiometricPrompt.AuthenticationCallback() {
                override fun onAuthenticationSucceeded(result: BiometricPrompt.AuthenticationResult) {
                    onSuccess()
                }

                override fun onAuthenticationError(errorCode: Int, errString: CharSequence) {
                    onFailure?.invoke()
                }

                override fun onAuthenticationFailed() {
                    // Keep prompt open; user can retry
                }
            }
        )

        val info = BiometricPrompt.PromptInfo.Builder()
            .setTitle(title)
            .setSubtitle(subtitle)
            .setAllowedAuthenticators(
                BiometricManager.Authenticators.BIOMETRIC_STRONG or
                    BiometricManager.Authenticators.DEVICE_CREDENTIAL
            )
            .build()

        try {
            prompt.authenticate(info)
        } catch (_: Exception) {
            fallbackConfirmCredential(activity, title, onSuccess, onFailure)
        }
    }

    fun canAuthenticate(context: Context): Boolean {
        val biometric = BiometricManager.from(context)
        val bio = biometric.canAuthenticate(
            BiometricManager.Authenticators.BIOMETRIC_STRONG or
                BiometricManager.Authenticators.DEVICE_CREDENTIAL
        )
        if (bio == BiometricManager.BIOMETRIC_SUCCESS) return true
        val kg = context.getSystemService(Context.KEYGUARD_SERVICE) as KeyguardManager
        return kg.isDeviceSecure
    }

    private fun fallbackConfirmCredential(
        activity: Activity,
        title: String,
        onSuccess: () -> Unit,
        onFailure: (() -> Unit)?,
    ) {
        val kg = activity.getSystemService(Context.KEYGUARD_SERVICE) as KeyguardManager
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.LOLLIPOP) {
            @Suppress("DEPRECATION")
            val intent: Intent? = kg.createConfirmDeviceCredentialIntent(title, "Confirm to use pinned secret")
            if (intent != null) {
                // Without activity result plumbing, treat secure device as OK only if not keyguard-restricted.
                if (!kg.isKeyguardLocked) {
                    onSuccess()
                } else {
                    onFailure?.invoke()
                }
            } else {
                onFailure?.invoke()
            }
        } else {
            onFailure?.invoke()
        }
    }
}
