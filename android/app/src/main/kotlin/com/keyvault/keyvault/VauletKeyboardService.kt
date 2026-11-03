package com.keyvault.keyvault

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
import android.view.WindowInsets
import android.widget.Button
import android.widget.HorizontalScrollView
import android.widget.LinearLayout
import android.widget.TextView
import android.widget.Toast
import org.json.JSONArray
import org.json.JSONObject

class VauletKeyboardService : InputMethodService() {

    private var containerView: LinearLayout? = null

    override fun onCreateInputView(): View {
        val root = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            layoutParams = ViewGroup.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.WRAP_CONTENT
            )
            setBackgroundColor(getM3SurfaceColor())
        }

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            root.setOnApplyWindowInsetsListener { view, insets ->
                val navInsets = insets.getInsets(WindowInsets.Type.navigationBars())
                view.setPadding(0, 0, 0, navInsets.bottom)
                insets
            }
        } else if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.KITKAT_WATCH) {
            @Suppress("DEPRECATION")
            root.setOnApplyWindowInsetsListener { view, insets ->
                val bottomPadding = insets.systemWindowInsetBottom
                view.setPadding(0, 0, 0, bottomPadding)
                insets
            }
        }

        containerView = root
        renderKeyboardContent()
        return root
    }

    override fun onStartInputView(info: android.view.inputmethod.EditorInfo?, restarting: Boolean) {
        super.onStartInputView(info, restarting)
        renderKeyboardContent()
    }

    private fun renderKeyboardContent() {
        val root = containerView ?: return
        root.removeAllViews()
        root.addView(buildKeyboardView())
    }

    private fun buildKeyboardView(): View {
        val layout = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(dpToPx(8), dpToPx(8), dpToPx(8), dpToPx(8))
            layoutParams = LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT,
                dpToPx(240)
            )
        }

        val headerRow = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            setPadding(dpToPx(8), dpToPx(2), dpToPx(8), dpToPx(6))
        }

        val sessionOk = SecurePinStore.isSessionUnlocked(this)
        val headerTitle = TextView(this).apply {
            text = if (sessionOk) "Vaulet Pinned Credentials" else "Vaulet Locked — unlock app first"
            textSize = 13f
            setTextColor(getM3PrimaryColor())
            setTypeface(null, Typeface.BOLD)
            layoutParams = LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1f)
        }

        val switchBtn = Button(this).apply {
            text = "Switch"
            textSize = 12f
            setTextColor(getM3OnSurfaceColor())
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
        headerRow.addView(switchBtn)
        layout.addView(headerRow)

        val items = if (sessionOk) getPinnedItems() else emptyList()
        if (!sessionOk) {
            val lockedTxt = TextView(this).apply {
                text = "Unlock Vaulet with biometrics, then return here to insert pinned values."
                textSize = 12f
                setTextColor(getM3OnSurfaceVariantColor())
                gravity = Gravity.CENTER
                setPadding(dpToPx(16), dpToPx(12), dpToPx(16), dpToPx(12))
                layoutParams = LinearLayout.LayoutParams(
                    LinearLayout.LayoutParams.MATCH_PARENT,
                    0,
                    1f
                )
            }
            layout.addView(lockedTxt)
        } else if (items.isEmpty()) {
            val emptyTxt = TextView(this).apply {
                text = "No credentials pinned. Pin credentials inside Vaulet app to paste them here."
                textSize = 12f
                setTextColor(getM3OnSurfaceVariantColor())
                gravity = Gravity.CENTER
                setPadding(dpToPx(16), dpToPx(12), dpToPx(16), dpToPx(12))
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
                    setTextColor(getM3OnSurfaceColor())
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
                        setColor(getM3ContainerColor())
                        setStroke(dpToPx(1), Color.parseColor("#49454F"))
                    }
                    setOnClickListener {
                        requestAuthThenInsert(item)
                    }
                }
                chipRow.addView(chip)
            }
            scroll.addView(chipRow)
            layout.addView(scroll)
        }

        val keyRow = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER
            setPadding(dpToPx(4), dpToPx(4), dpToPx(4), dpToPx(4))
        }

        val backspaceBtn = actionKey("Del") {
            currentInputConnection?.deleteSurroundingText(1, 0)
        }
        val spaceBtn = actionKey("Space", weight = 2f) {
            currentInputConnection?.commitText(" ", 1)
        }
        val enterBtn = actionKey("Enter", primary = true) {
            currentInputConnection?.sendKeyEvent(KeyEvent(KeyEvent.ACTION_DOWN, KeyEvent.KEYCODE_ENTER))
            currentInputConnection?.sendKeyEvent(KeyEvent(KeyEvent.ACTION_UP, KeyEvent.KEYCODE_ENTER))
        }

        keyRow.addView(backspaceBtn)
        keyRow.addView(spaceBtn)
        keyRow.addView(enterBtn)
        layout.addView(keyRow)

        return layout
    }

    private fun requestAuthThenInsert(item: PinnedItem) {
        if (!SecurePinStore.isSessionUnlocked(this)) {
            Toast.makeText(this, "Unlock Vaulet first", Toast.LENGTH_SHORT).show()
            return
        }
        PinAuthActivity.pendingAction = {
            val inputConn = currentInputConnection
            if (inputConn != null) {
                inputConn.commitText(item.value, 1)
                Toast.makeText(this@VauletKeyboardService, "Inserted ${item.label}", Toast.LENGTH_SHORT).show()
            }
        }
        val intent = Intent(this, PinAuthActivity::class.java).apply {
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            putExtra(PinAuthActivity.EXTRA_LABEL, item.label)
        }
        startActivity(intent)
    }

    private fun actionKey(
        label: String,
        weight: Float = 1f,
        primary: Boolean = false,
        onClick: () -> Unit,
    ): Button {
        return Button(this).apply {
            text = label
            textSize = 13f
            setTextColor(if (primary) Color.WHITE else getM3OnSurfaceColor())
            if (primary) setTypeface(null, Typeface.BOLD)
            layoutParams = LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, weight).apply {
                setMargins(dpToPx(2), 0, dpToPx(2), 0)
            }
            background = GradientDrawable().apply {
                shape = GradientDrawable.RECTANGLE
                cornerRadius = dpToPx(12).toFloat()
                setColor(if (primary) getM3PrimaryColor() else getM3ContainerColor())
            }
            setOnClickListener { onClick() }
        }
    }

    private fun getPinnedItems(): List<PinnedItem> {
        val list = mutableListOf<PinnedItem>()
        try {
            val array = JSONArray(SecurePinStore.loadPinsJson(this))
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
        return list
    }

    private fun getM3PrimaryColor(): Int {
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            try {
                getColor(android.R.color.system_accent1_300)
            } catch (e: Exception) {
                Color.parseColor("#6750A4")
            }
        } else {
            Color.parseColor("#6750A4")
        }
    }

    private fun getM3SurfaceColor(): Int {
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            try {
                getColor(android.R.color.system_neutral1_900)
            } catch (e: Exception) {
                Color.parseColor("#1C1B1F")
            }
        } else {
            Color.parseColor("#1C1B1F")
        }
    }

    private fun getM3ContainerColor(): Int {
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            try {
                getColor(android.R.color.system_neutral1_800)
            } catch (e: Exception) {
                Color.parseColor("#2B2930")
            }
        } else {
            Color.parseColor("#2B2930")
        }
    }

    private fun getM3OnSurfaceColor(): Int {
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            try {
                getColor(android.R.color.system_neutral1_10)
            } catch (e: Exception) {
                Color.WHITE
            }
        } else {
            Color.WHITE
        }
    }

    private fun getM3OnSurfaceVariantColor(): Int {
        return Color.parseColor("#CAC4D0")
    }

    private fun dpToPx(dp: Int): Int {
        return (dp * resources.displayMetrics.density).toInt()
    }
}
