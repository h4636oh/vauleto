package com.keyvault.keyvault

import android.app.Activity
import android.os.Bundle
import android.view.View
import android.view.WindowManager
import android.view.inputmethod.EditorInfo
import android.view.inputmethod.InputMethodManager
import android.widget.Button
import android.widget.EditText
import android.widget.TextView
import android.widget.Toast

/**
 * Custom PIN sheet shown before inserting a vault value from the IME.
 */
class KeyboardPinActivity : Activity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)

        if (!KeyboardCredentialStore.hasPin(this)) {
            Toast.makeText(
                this,
                "Set up a keyboard PIN in Vaulet → Settings",
                Toast.LENGTH_LONG
            ).show()
            pendingAction = null
            finish()
            return
        }

        window.addFlags(WindowManager.LayoutParams.FLAG_DIM_BEHIND)
        window.attributes = window.attributes.apply {
            dimAmount = 0.55f
        }

        setContentView(R.layout.activity_keyboard_pin)

        val label = intent.getStringExtra(EXTRA_LABEL) ?: "credential"
        val shortLabel = shortenLabel(label)

        val subtitle = findViewById<TextView>(R.id.pin_subtitle)
        val input = findViewById<EditText>(R.id.pin_input)
        val cancel = findViewById<Button>(R.id.pin_cancel)
        val insert = findViewById<Button>(R.id.pin_insert)
        val scrim = findViewById<View>(R.id.pin_scrim)

        subtitle.text = "Insert “$shortLabel”"

        fun dismiss(cancelAction: Boolean) {
            hideKeyboard(input)
            if (cancelAction) pendingAction = null
            finish()
        }

        fun tryInsert() {
            val pin = input.text?.toString().orEmpty()
            if (KeyboardCredentialStore.verifyPin(this, pin)) {
                hideKeyboard(input)
                pendingAction?.invoke()
                pendingAction = null
                finish()
            } else {
                input.text?.clear()
                Toast.makeText(this, "Incorrect PIN", Toast.LENGTH_SHORT).show()
                input.requestFocus()
            }
        }

        cancel.setOnClickListener { dismiss(cancelAction = true) }
        insert.setOnClickListener { tryInsert() }
        scrim.setOnClickListener { dismiss(cancelAction = true) }
        findViewById<View>(R.id.pin_card).setOnClickListener { /* absorb taps */ }

        input.setOnEditorActionListener { _, actionId, _ ->
            if (actionId == EditorInfo.IME_ACTION_DONE) {
                tryInsert()
                true
            } else {
                false
            }
        }

        input.post {
            input.requestFocus()
            val imm = getSystemService(INPUT_METHOD_SERVICE) as InputMethodManager
            imm.showSoftInput(input, InputMethodManager.SHOW_IMPLICIT)
        }
    }

    private fun shortenLabel(label: String): String {
        val trimmed = label.trim()
        if (trimmed.length <= 42) return trimmed
        return trimmed.take(39) + "…"
    }

    private fun hideKeyboard(view: View) {
        val imm = getSystemService(INPUT_METHOD_SERVICE) as InputMethodManager
        imm.hideSoftInputFromWindow(view.windowToken, 0)
    }

    @Deprecated("Deprecated in Java")
    override fun onBackPressed() {
        pendingAction = null
        super.onBackPressed()
    }

    companion object {
        const val EXTRA_LABEL = "label"
        @Volatile
        var pendingAction: (() -> Unit)? = null
    }
}
