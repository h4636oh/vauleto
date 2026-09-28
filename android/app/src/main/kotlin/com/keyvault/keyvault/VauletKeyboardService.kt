package com.keyvault.keyvault

import android.app.KeyguardManager
import android.content.Context
import android.content.Intent
import android.graphics.Color
import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
import android.inputmethodservice.InputMethodService
import android.os.Build
import android.view.Gravity
import android.view.KeyEvent
import android.view.View
import android.view.ViewGroup
import android.widget.Button
import android.widget.HorizontalScrollView
import android.widget.LinearLayout
import android.widget.ScrollView
import android.widget.TextView
import android.widget.Toast
import org.json.JSONArray
import org.json.JSONObject

class VauletKeyboardService : InputMethodService() {

    private var isUnlocked = false
    private var containerView: LinearLayout? = null

    override fun onCreateInputView(): View {
        val root = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            layoutParams = ViewGroup.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                dpToPx(240)
            )
            setBackgroundColor(Color.parseColor("#121318"))
        }
        containerView = root
        renderKeyboardContent()
        return root
    }

    override fun onStartInputView(info: android.view.inputmethod.EditorInfo?, restarting: Boolean) {
        super.onStartInputView(info, restarting)
        renderKeyboardContent()
    }

    override fun onFinishInputView(finishingInput: Boolean) {
        super.onFinishInputView(finishingInput)
        // Auto-lock keyboard when input session ends for security
        isUnlocked = false
    }

    private fun renderKeyboardContent() {
        val root = containerView ?: return
        root.removeAllViews()

        if (!isUnlocked) {
            root.addView(buildLockedView())
        } else {
            root.addView(buildUnlockedView())
        }
    }

    private fun buildLockedView(): View {
        val layout = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            gravity = Gravity.CENTER
            setPadding(dpToPx(16), dpToPx(16), dpToPx(16), dpToPx(16))
            layoutParams = LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT,
                LinearLayout.LayoutParams.MATCH_PARENT
            )
        }

        val title = TextView(this).apply {
            text = "Vaulet Keyboard (Locked)"
            textSize = 16f
            setTextColor(Color.WHITE)
            setTypeface(null, Typeface.BOLD)
            gravity = Gravity.CENTER
        }

        val subtitle = TextView(this).apply {
            text = "Biometric or device security unlock required to view credentials"
            textSize = 12f
            setTextColor(Color.parseColor("#9E9E9E"))
            gravity = Gravity.CENTER
            setPadding(0, dpToPx(4), 0, dpToPx(16))
        }

        val unlockBtn = Button(this).apply {
            text = "Unlock with Biometrics"
            setTextColor(Color.WHITE)
            textSize = 14f
            setTypeface(null, Typeface.BOLD)
            setPadding(dpToPx(24), dpToPx(10), dpToPx(24), dpToPx(10))
            background = GradientDrawable().apply {
                shape = GradientDrawable.RECTANGLE
                cornerRadius = dpToPx(12).toFloat()
                setColor(Color.parseColor("#635BFF"))
            }
            setOnClickListener {
                authenticateUser()
            }
        }

        layout.addView(title)
        layout.addView(subtitle)
        layout.addView(unlockBtn)

        return layout
    }

    private fun buildUnlockedView(): View {
        val layout = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(dpToPx(8), dpToPx(8), dpToPx(8), dpToPx(8))
            layoutParams = LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT,
                LinearLayout.LayoutParams.MATCH_PARENT
            )
        }

        // Header Row: Title, Lock, Switch Keyboard
        val headerRow = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            setPadding(dpToPx(8), 0, dpToPx(8), dpToPx(6))
        }

        val headerTitle = TextView(this).apply {
            text = "Vaulet Credentials"
            textSize = 14f
            setTextColor(Color.parseColor("#635BFF"))
            setTypeface(null, Typeface.BOLD)
            layoutParams = LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1f)
        }

        val lockBtn = Button(this).apply {
            text = "🔒 Lock"
            textSize = 12f
            setTextColor(Color.parseColor("#FF5252"))
            setBackgroundColor(Color.TRANSPARENT)
            setOnClickListener {
                isUnlocked = false
                renderKeyboardContent()
            }
        }

        val switchBtn = Button(this).apply {
            text = "🌐 Switch"
            textSize = 12f
            setTextColor(Color.WHITE)
            setBackgroundColor(Color.TRANSPARENT)
            setOnClickListener {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                    switchToNextInputMethod(false)
                } else {
                    @Suppress("DEPRECATION")
                    switchToNextInputMethod(false)
                }
            }
        }

        headerRow.addView(headerTitle)
        headerRow.addView(lockBtn)
        headerRow.addView(switchBtn)
        layout.addView(headerRow)

        // Middle: Pinned Credentials Container
        val items = getPinnedItems()
        if (items.isEmpty()) {
            val emptyTxt = TextView(this).apply {
                text = "No credentials pinned. Pin credentials inside Vaulet app to paste them here."
                textSize = 12f
                setTextColor(Color.parseColor("#8E8E93"))
                gravity = Gravity.CENTER
                setPadding(dpToPx(16), dpToPx(16), dpToPx(16), dpToPx(16))
                layoutParams = LinearLayout.LayoutParams(
                    LinearLayout.LayoutParams.MATCH_PARENT,
                    0,
                    1f
                )
            }
            layout.addView(emptyTxt)
        } else {
            val scroll = HorizontalScrollView(this).apply {
                layoutParams = LinearLayout.LayoutParams(
                    LinearLayout.LayoutParams.MATCH_PARENT,
                    0,
                    1f
                )
            }
            val chipRow = LinearLayout(this).apply {
                orientation = LinearLayout.HORIZONTAL
                gravity = Gravity.CENTER_VERTICAL
                setPadding(dpToPx(4), dpToPx(4), dpToPx(4), dpToPx(4))
            }

            for (item in items) {
                val chip = Button(this).apply {
                    text = item.label
                    textSize = 13f
                    setTextColor(Color.WHITE)
                    setTypeface(null, Typeface.BOLD)
                    setPadding(dpToPx(14), dpToPx(8), dpToPx(14), dpToPx(8))
                    layoutParams = LinearLayout.LayoutParams(
                        LinearLayout.LayoutParams.WRAP_CONTENT,
                        LinearLayout.LayoutParams.WRAP_CONTENT
                    ).apply {
                        setMargins(dpToPx(4), dpToPx(4), dpToPx(4), dpToPx(4))
                    }
                    background = GradientDrawable().apply {
                        shape = GradientDrawable.RECTANGLE
                        cornerRadius = dpToPx(16).toFloat()
                        setColor(Color.parseColor("#2C2C2E"))
                        setStroke(dpToPx(1), Color.parseColor("#3A3A3C"))
                    }
                    setOnClickListener {
                        val inputConn = currentInputConnection
                        if (inputConn != null) {
                            inputConn.commitText(item.value, 1)
                            Toast.makeText(this@VauletKeyboardService, "Inserted ${item.label}", Toast.LENGTH_SHORT).show()
                        }
                    }
                }
                chipRow.addView(chip)
            }
            scroll.addView(chipRow)
            layout.addView(scroll)
        }

        // Bottom Row: Standard Action Keys (Backspace, Space, Enter)
        val keyRow = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER
            setPadding(dpToPx(4), dpToPx(4), dpToPx(4), dpToPx(4))
        }

        val backspaceBtn = Button(this).apply {
            text = "⌫"
            textSize = 16f
            setTextColor(Color.WHITE)
            layoutParams = LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1f).apply {
                setMargins(dpToPx(2), 0, dpToPx(2), 0)
            }
            background = GradientDrawable().apply {
                shape = GradientDrawable.RECTANGLE
                cornerRadius = dpToPx(10).toFloat()
                setColor(Color.parseColor("#3A3A3C"))
            }
            setOnClickListener {
                currentInputConnection?.deleteSurroundingText(1, 0)
            }
        }

        val spaceBtn = Button(this).apply {
            text = "Space"
            textSize = 13f
            setTextColor(Color.WHITE)
            layoutParams = LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 2f).apply {
                setMargins(dpToPx(2), 0, dpToPx(2), 0)
            }
            background = GradientDrawable().apply {
                shape = GradientDrawable.RECTANGLE
                cornerRadius = dpToPx(10).toFloat()
                setColor(Color.parseColor("#3A3A3C"))
            }
            setOnClickListener {
                currentInputConnection?.commitText(" ", 1)
            }
        }

        val enterBtn = Button(this).apply {
            text = "↵ Enter"
            textSize = 13f
            setTextColor(Color.WHITE)
            setTypeface(null, Typeface.BOLD)
            layoutParams = LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1f).apply {
                setMargins(dpToPx(2), 0, dpToPx(2), 0)
            }
            background = GradientDrawable().apply {
                shape = GradientDrawable.RECTANGLE
                cornerRadius = dpToPx(10).toFloat()
                setColor(Color.parseColor("#635BFF"))
            }
            setOnClickListener {
                currentInputConnection?.sendKeyEvent(KeyEvent(KeyEvent.ACTION_DOWN, KeyEvent.KEYCODE_ENTER))
                currentInputConnection?.sendKeyEvent(KeyEvent(KeyEvent.ACTION_UP, KeyEvent.KEYCODE_ENTER))
            }
        }

        keyRow.addView(backspaceBtn)
        keyRow.addView(spaceBtn)
        keyRow.addView(enterBtn)
        layout.addView(keyRow)

        return layout
    }

    private fun authenticateUser() {
        val keyguardManager = getSystemService(Context.KEYGUARD_SERVICE) as KeyguardManager
        if (!keyguardManager.isKeyguardSecure) {
            // If device has no screen lock, bypass unlock
            isUnlocked = true
            renderKeyboardContent()
            return
        }

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.LOLLIPOP) {
            val intent = keyguardManager.createConfirmDeviceCredentialIntent(
                "Unlock Vaulet Keyboard",
                "Authenticate using pattern, PIN, password or biometrics to access vault credentials"
            )
            if (intent != null) {
                intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                startActivity(intent)
                // Mark unlocked for current session once user completes authentication flow
                isUnlocked = true
                renderKeyboardContent()
            } else {
                isUnlocked = true
                renderKeyboardContent()
            }
        } else {
            isUnlocked = true
            renderKeyboardContent()
        }
    }

    private fun getPinnedItems(): List<PinnedItem> {
        val prefs = getSharedPreferences("KeyVaultPrefs", Context.MODE_PRIVATE)
        val targetsJsonStr = prefs.getString("pinned_targets_json", null)
        val list = mutableListOf<PinnedItem>()

        if (!targetsJsonStr.isNullOrEmpty()) {
            try {
                val array = JSONArray(targetsJsonStr)
                for (i in 0 until array.length()) {
                    val obj = array.getJSONObject(i)
                    val label = obj.optString("label", "Vaulet Secret")
                    val value = obj.optString("value", "")
                    if (value.isNotEmpty()) {
                        list.add(PinnedItem(label, value))
                    }
                }
            } catch (e: Exception) {
                e.printStackTrace()
            }
        }

        if (list.isEmpty()) {
            val legacyJsonStr = prefs.getString("pinned_target_json", null)
            if (!legacyJsonStr.isNullOrEmpty()) {
                try {
                    val json = JSONObject(legacyJsonStr)
                    val label = json.optString("label", "Vaulet Secret")
                    val value = json.optString("value", "")
                    if (value.isNotEmpty()) {
                        list.add(PinnedItem(label, value))
                    }
                } catch (e: Exception) {
                    e.printStackTrace()
                }
            }
        }

        return list
    }

    private fun dpToPx(dp: Int): Int {
        return (dp * resources.displayMetrics.density).toInt()
    }
}
