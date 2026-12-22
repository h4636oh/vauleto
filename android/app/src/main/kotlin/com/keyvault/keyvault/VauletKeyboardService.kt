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

/**
 * Normal QWERTY IME. As the user types, matching pinned vault labels appear
 * above the keys; tapping one inserts the secret after biometric confirm.
 */
class VauletKeyboardService : InputMethodService() {

    private var containerView: LinearLayout? = null
    private var suggestionsRow: LinearLayout? = null
    private var statusLabel: TextView? = null
    private var shiftEnabled = false
    private var symbolsMode = false

    private val letterRows = listOf(
        listOf("q", "w", "e", "r", "t", "y", "u", "i", "o", "p"),
        listOf("a", "s", "d", "f", "g", "h", "j", "k", "l"),
        listOf("z", "x", "c", "v", "b", "n", "m"),
    )

    private val symbolRows = listOf(
        listOf("1", "2", "3", "4", "5", "6", "7", "8", "9", "0"),
        listOf("@", "#", "$", "%", "&", "*", "-", "+", "(", ")"),
        listOf("!", "\"", "'", ":", ";", "/", "?", ".", ","),
    )

    override fun onCreateInputView(): View {
        val root = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            layoutParams = ViewGroup.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.WRAP_CONTENT
            )
            setBackgroundColor(kbSurface())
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
                view.setPadding(0, 0, 0, insets.systemWindowInsetBottom)
                insets
            }
        }

        containerView = root
        rebuildKeyboard()
        return root
    }

    override fun onStartInputView(info: android.view.inputmethod.EditorInfo?, restarting: Boolean) {
        super.onStartInputView(info, restarting)
        shiftEnabled = false
        symbolsMode = false
        rebuildKeyboard()
        refreshSuggestions()
    }

    override fun onUpdateSelection(
        oldSelStart: Int,
        oldSelEnd: Int,
        newSelStart: Int,
        newSelEnd: Int,
        candidatesStart: Int,
        candidatesEnd: Int,
    ) {
        super.onUpdateSelection(oldSelStart, oldSelEnd, newSelStart, newSelEnd, candidatesStart, candidatesEnd)
        refreshSuggestions()
    }

    private fun rebuildKeyboard() {
        val root = containerView ?: return
        root.removeAllViews()

        val status = TextView(this).apply {
            textSize = 12f
            setTextColor(kbMuted())
            setPadding(dp(14), dp(8), dp(14), dp(4))
        }
        statusLabel = status
        root.addView(status)

        val suggestionsScroll = HorizontalScrollView(this).apply {
            layoutParams = LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT,
                dp(44)
            )
            isHorizontalScrollBarEnabled = false
        }
        val suggestions = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            setPadding(dp(8), dp(2), dp(8), dp(2))
        }
        suggestionsRow = suggestions
        suggestionsScroll.addView(suggestions)
        root.addView(suggestionsScroll)

        val keys = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(dp(4), dp(4), dp(4), dp(8))
        }

        val rows = if (symbolsMode) symbolRows else letterRows
        rows.forEachIndexed { index, row ->
            keys.addView(buildKeyRow(row, isBottomLetters = !symbolsMode && index == rows.lastIndex))
        }
        keys.addView(buildBottomRow())
        root.addView(keys)

        updateStatus()
        refreshSuggestions()
    }

    private fun buildKeyRow(keys: List<String>, isBottomLetters: Boolean): LinearLayout {
        return LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER
            layoutParams = LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT,
                dp(48)
            )
            if (isBottomLetters) {
                addView(specialKey("⇧", weight = 1.3f) {
                    shiftEnabled = !shiftEnabled
                    rebuildKeyboard()
                })
            }
            for (key in keys) {
                val label = if (!symbolsMode && shiftEnabled) key.uppercase() else key
                addView(charKey(label, key))
            }
            if (isBottomLetters) {
                addView(specialKey("⌫", weight = 1.3f) {
                    currentInputConnection?.deleteSurroundingText(1, 0)
                    refreshSuggestions()
                })
            }
        }
    }

    private fun buildBottomRow(): LinearLayout {
        return LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER
            layoutParams = LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT,
                dp(50)
            )
            addView(specialKey(if (symbolsMode) "ABC" else "?123", weight = 1.4f) {
                symbolsMode = !symbolsMode
                shiftEnabled = false
                rebuildKeyboard()
            })
            addView(specialKey(",", weight = 1f) {
                commitChar(",")
            })
            addView(specialKey("space", weight = 4f) {
                commitChar(" ")
            })
            addView(specialKey(".", weight = 1f) {
                commitChar(".")
            })
            addView(specialKey("↵", weight = 1.4f, primary = true) {
                currentInputConnection?.sendKeyEvent(KeyEvent(KeyEvent.ACTION_DOWN, KeyEvent.KEYCODE_ENTER))
                currentInputConnection?.sendKeyEvent(KeyEvent(KeyEvent.ACTION_UP, KeyEvent.KEYCODE_ENTER))
                refreshSuggestions()
            })
        }
    }

    private fun charKey(label: String, base: String): Button {
        return Button(this).apply {
            text = label
            textSize = 17f
            setTextColor(kbOnSurface())
            isAllCaps = false
            layoutParams = LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.MATCH_PARENT, 1f).apply {
                setMargins(dp(2), dp(3), dp(2), dp(3))
            }
            background = keyBg(kbKey())
            setOnClickListener {
                val out = if (!symbolsMode && shiftEnabled) base.uppercase() else base
                commitChar(out)
                if (shiftEnabled && !symbolsMode) {
                    shiftEnabled = false
                    rebuildKeyboard()
                } else {
                    refreshSuggestions()
                }
            }
        }
    }

    private fun specialKey(
        label: String,
        weight: Float = 1f,
        primary: Boolean = false,
        onClick: () -> Unit,
    ): Button {
        return Button(this).apply {
            text = label
            textSize = if (label == "space") 14f else 15f
            setTextColor(if (primary) Color.WHITE else kbOnSurface())
            isAllCaps = false
            layoutParams = LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.MATCH_PARENT, weight).apply {
                setMargins(dp(2), dp(3), dp(2), dp(3))
            }
            background = keyBg(if (primary) kbAccent() else kbSpecial())
            setOnClickListener { onClick() }
        }
    }

    private fun commitChar(text: String) {
        currentInputConnection?.commitText(text, 1)
        refreshSuggestions()
    }

    private fun currentQuery(): String {
        val before = currentInputConnection?.getTextBeforeCursor(80, 0)?.toString().orEmpty()
        if (before.isEmpty()) return ""
        val token = before.split(Regex("\\s+")).lastOrNull().orEmpty()
        return token.trim()
    }

    private fun updateStatus() {
        statusLabel?.text = when {
            !KeyboardCredentialStore.hasPin(this) ->
                "Set a keyboard PIN in Vaulet Settings"
            else ->
                "Type to search vault entries"
        }
    }

    private fun refreshSuggestions() {
        val row = suggestionsRow ?: return
        row.removeAllViews()
        updateStatus()

        if (!KeyboardCredentialStore.hasPin(this)) {
            row.addView(hintChip("Enable keyboard PIN in Settings"))
            return
        }

        val query = currentQuery()
        val items = getKeyboardItems()
        if (items.isEmpty()) {
            row.addView(hintChip("Open Vaulet once to sync entries"))
            return
        }

        val matches = if (query.isEmpty()) {
            emptyList()
        } else {
            items.filter {
                it.label.contains(query, ignoreCase = true) ||
                    it.value.contains(query, ignoreCase = true)
            }.take(8)
        }

        if (query.isEmpty()) {
            row.addView(hintChip("Keep typing…"))
            return
        }
        if (matches.isEmpty()) {
            row.addView(hintChip("No matches for \"$query\""))
            return
        }

        for (item in matches) {
            row.addView(suggestionChip(item, query))
        }
    }

    private fun hintChip(text: String): TextView {
        return TextView(this).apply {
            this.text = text
            textSize = 12f
            setTextColor(kbMuted())
            setPadding(dp(10), dp(8), dp(10), dp(8))
        }
    }

    private fun suggestionChip(item: PinnedItem, query: String): Button {
        return Button(this).apply {
            text = item.label
            textSize = 13f
            setTextColor(kbOnSurface())
            isAllCaps = false
            setTypeface(null, Typeface.BOLD)
            setPadding(dp(12), dp(6), dp(12), dp(6))
            layoutParams = LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.WRAP_CONTENT,
                LinearLayout.LayoutParams.WRAP_CONTENT
            ).apply {
                setMargins(dp(4), 0, dp(4), 0)
            }
            background = GradientDrawable().apply {
                shape = GradientDrawable.RECTANGLE
                cornerRadius = dp(18).toFloat()
                setColor(kbKey())
                setStroke(dp(1), Color.parseColor("#F5F5F0"))
            }
            setOnClickListener { requestAuthThenInsert(item, query) }
        }
    }

    private fun requestAuthThenInsert(item: PinnedItem, query: String) {
        if (!KeyboardCredentialStore.hasPin(this)) {
            Toast.makeText(this, "Set up a keyboard PIN in Vaulet Settings", Toast.LENGTH_LONG).show()
            return
        }
        val deleteLen = query.length
        KeyboardPinActivity.pendingAction = {
            val inputConn = currentInputConnection
            if (inputConn != null) {
                if (deleteLen > 0) {
                    inputConn.deleteSurroundingText(deleteLen, 0)
                }
                inputConn.commitText(item.value, 1)
                Toast.makeText(this@VauletKeyboardService, "Inserted ${item.label}", Toast.LENGTH_SHORT).show()
            }
            refreshSuggestions()
        }
        val intent = Intent(this, KeyboardPinActivity::class.java).apply {
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            putExtra(KeyboardPinActivity.EXTRA_LABEL, item.label)
        }
        startActivity(intent)
    }

    private fun getKeyboardItems(): List<PinnedItem> {
        val list = mutableListOf<PinnedItem>()
        try {
            val array = JSONArray(KeyboardCredentialStore.loadCredentialsJson(this))
            for (i in 0 until array.length()) {
                val obj = array.getJSONObject(i)
                val label = obj.optString("label", "Vaulet")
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

    private fun keyBg(color: Int) = GradientDrawable().apply {
        shape = GradientDrawable.RECTANGLE
        cornerRadius = dp(8).toFloat()
        setColor(color)
    }

    private fun kbSurface() = Color.parseColor("#121212")
    private fun kbKey() = Color.parseColor("#2A2A2A")
    private fun kbSpecial() = Color.parseColor("#1E1E1E")
    private fun kbAccent() = Color.parseColor("#3A3A3A")
    private fun kbOnSurface() = Color.parseColor("#F5F5F0")
    private fun kbMuted() = Color.parseColor("#A8A89E")

    private fun dp(value: Int): Int = (value * resources.displayMetrics.density).toInt()
}
