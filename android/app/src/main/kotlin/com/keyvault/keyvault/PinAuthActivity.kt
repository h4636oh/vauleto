package com.keyvault.keyvault

import android.os.Bundle
import android.widget.Toast
import androidx.fragment.app.FragmentActivity

/**
 * Transparent host for biometric / device-credential confirmation before
 * using a pinned secret from the IME or Quick Settings tile.
 */
class PinAuthActivity : FragmentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)

        if (!SecurePinStore.isSessionUnlocked(this)) {
            Toast.makeText(this, "Unlock Vauleto first", Toast.LENGTH_SHORT).show()
            finish()
            return
        }

        val label = intent.getStringExtra(EXTRA_LABEL) ?: "secret"
        DeviceAuthHelper.authenticate(
            activity = this,
            title = "Confirm to use pinned secret",
            subtitle = label,
            onSuccess = {
                pendingAction?.invoke()
                pendingAction = null
                finish()
            },
            onFailure = {
                Toast.makeText(this, "Authentication required", Toast.LENGTH_SHORT).show()
                pendingAction = null
                finish()
            }
        )
    }

    companion object {
        const val EXTRA_LABEL = "label"
        @Volatile
        var pendingAction: (() -> Unit)? = null
    }
}
