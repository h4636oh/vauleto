package com.keyvault.keyvault

import android.app.Activity
import android.app.KeyguardManager
import android.content.Context
import android.content.Intent
import android.graphics.Color
import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
import android.os.Build
import android.os.Bundle
import android.os.SystemClock
import android.service.autofill.Dataset
import android.text.Editable
import android.text.TextWatcher
import android.view.Gravity
import android.view.View
import android.view.ViewGroup
import android.view.WindowManager
import android.view.autofill.AutofillId
import android.view.autofill.AutofillManager
import android.view.autofill.AutofillValue
import android.widget.BaseAdapter
import android.widget.EditText
import android.widget.FrameLayout
import android.widget.LinearLayout
import android.widget.ListView
import android.widget.RemoteViews
import android.widget.TextView
import android.widget.Toast
import androidx.annotation.RequiresApi
import androidx.biometric.BiometricManager
import androidx.biometric.BiometricPrompt
import androidx.core.content.ContextCompat
import androidx.fragment.app.FragmentActivity

/**
 * Confirms the user (biometric / screen lock) before a Vauleto value is filled
 * into another app. In search mode it then shows a small searchable picker.
 */
@RequiresApi(Build.VERSION_CODES.O)
class AutofillAuthActivity : FragmentActivity() {

    private var fieldId: AutofillId? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)

        fieldId = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            intent.getParcelableExtra(EXTRA_FIELD_ID, AutofillId::class.java)
        } else {
            @Suppress("DEPRECATION")
            intent.getParcelableExtra(EXTRA_FIELD_ID)
        }
        if (fieldId == null) {
            cancel()
            return
        }
        if (savedInstanceState != null) return

        if (SystemClock.elapsedRealtime() - lastAuthAt < GRACE_MS) {
            onAuthenticated()
        } else {
            authenticate()
        }
    }

    private fun authenticate() {
        val keyguard = getSystemService(Context.KEYGUARD_SERVICE) as KeyguardManager
        if (!keyguard.isDeviceSecure) {
            Toast.makeText(this, "Set a screen lock to use Vauleto suggestions", Toast.LENGTH_LONG).show()
            cancel()
            return
        }

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            val prompt = BiometricPrompt(
                this,
                ContextCompat.getMainExecutor(this),
                object : BiometricPrompt.AuthenticationCallback() {
                    override fun onAuthenticationSucceeded(result: BiometricPrompt.AuthenticationResult) {
                        lastAuthAt = SystemClock.elapsedRealtime()
                        onAuthenticated()
                    }

                    override fun onAuthenticationError(errorCode: Int, errString: CharSequence) {
                        cancel()
                    }
                },
            )
            val info = BiometricPrompt.PromptInfo.Builder()
                .setTitle("Fill from Vauleto")
                .setSubtitle(subtitleText())
                .setAllowedAuthenticators(
                    BiometricManager.Authenticators.BIOMETRIC_STRONG or
                        BiometricManager.Authenticators.DEVICE_CREDENTIAL
                )
                .build()
            prompt.authenticate(info)
        } else {
            @Suppress("DEPRECATION")
            val confirm = keyguard.createConfirmDeviceCredentialIntent("Fill from Vauleto", subtitleText())
            if (confirm == null) {
                cancel()
            } else {
                @Suppress("DEPRECATION")
                startActivityForResult(confirm, REQ_CONFIRM)
            }
        }
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        @Suppress("DEPRECATION")
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode != REQ_CONFIRM) return
        if (resultCode == Activity.RESULT_OK) {
            lastAuthAt = SystemClock.elapsedRealtime()
            onAuthenticated()
        } else {
            cancel()
        }
    }

    private fun subtitleText(): String {
        val label = intent.getStringExtra(EXTRA_LABEL)
        return if (label.isNullOrBlank()) "Confirm it's you" else "Insert “${AutofillItems.shortLabel(label)}”"
    }

    private var retriedAuth = false

    private fun onAuthenticated() {
        try {
            deliverOrPick()
        } catch (_: KeyboardCredentialStore.AuthRequired) {
            // Grace window outlived the key's auth window: ask once more.
            lastAuthAt = 0L
            if (retriedAuth) cancel() else {
                retriedAuth = true
                authenticate()
            }
        } catch (_: Exception) {
            Toast.makeText(this, "Couldn't read Vauleto. Open the app once and try again.", Toast.LENGTH_LONG).show()
            cancel()
        }
    }

    private fun deliverOrPick() {
        if (intent.getStringExtra(EXTRA_MODE) == MODE_ITEM) {
            val item = AutofillItems.find(
                this,
                intent.getStringExtra(EXTRA_ENTRY_ID).orEmpty(),
                intent.getStringExtra(EXTRA_LABEL).orEmpty(),
            )
            if (item == null) {
                Toast.makeText(this, "That field is no longer in Vauleto", Toast.LENGTH_SHORT).show()
                cancel()
            } else {
                deliver(item)
            }
        } else {
            showPicker()
        }
    }

    private fun deliver(item: AutofillItems.Item) {
        val id = fieldId ?: return cancel()
        val presentation = RemoteViews(packageName, android.R.layout.simple_list_item_1).apply {
            setTextViewText(android.R.id.text1, item.label)
        }
        @Suppress("DEPRECATION")
        val dataset = Dataset.Builder(presentation)
            .setValue(id, AutofillValue.forText(item.value))
            .build()
        setResult(Activity.RESULT_OK, Intent().putExtra(AutofillManager.EXTRA_AUTHENTICATION_RESULT, dataset))
        finish()
    }

    private fun cancel() {
        setResult(Activity.RESULT_CANCELED)
        finish()
    }

    // ---- Search picker -------------------------------------------------

    private fun showPicker() {
        val all = AutofillItems.load(this, withValues = true)
        val surface = Color.parseColor("#FFF8F2")
        val onSurface = Color.parseColor("#2B1D1A")
        val muted = Color.parseColor("#7A615B")
        val coral = Color.parseColor("#FA6E5A")
        val cream = Color.parseColor("#FCEDDA")

        val scrim = FrameLayout(this).apply {
            setBackgroundColor(Color.parseColor("#66000000"))
            setOnClickListener { cancel() }
        }
        val card = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(dp(20), dp(18), dp(20), dp(12))
            background = GradientDrawable().apply {
                setColor(surface)
                cornerRadii = floatArrayOf(
                    dp(24).toFloat(), dp(24).toFloat(), dp(24).toFloat(), dp(24).toFloat(), 0f, 0f, 0f, 0f,
                )
            }
            isClickable = true
        }
        scrim.addView(
            card,
            FrameLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                (resources.displayMetrics.heightPixels * 0.62).toInt(),
                Gravity.BOTTOM,
            ),
        )

        card.addView(TextView(this).apply {
            text = "Insert from Vauleto"
            textSize = 18f
            setTypeface(typeface, Typeface.BOLD)
            setTextColor(onSurface)
        })

        val search = EditText(this).apply {
            hint = "Search documents and fields"
            setSingleLine()
            setTextColor(onSurface)
            setHintTextColor(muted)
            setPadding(dp(14), dp(10), dp(14), dp(10))
            background = GradientDrawable().apply {
                setColor(cream)
                cornerRadius = dp(14).toFloat()
            }
            importantForAutofill = View.IMPORTANT_FOR_AUTOFILL_NO_EXCLUDE_DESCENDANTS
        }
        card.addView(
            search,
            LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT).apply {
                topMargin = dp(12)
                bottomMargin = dp(8)
            },
        )

        val adapter = PickerAdapter(all, onSurface, muted, coral)
        val list = ListView(this).apply {
            this.adapter = adapter
            divider = null
            setOnItemClickListener { _, _, position, _ -> deliver(adapter.getItem(position)) }
        }
        card.addView(list, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, 0, 1f))

        val empty = TextView(this).apply {
            text = if (all.isEmpty()) "Open Vauleto once to make your documents available here." else "No matches"
            setTextColor(muted)
            gravity = Gravity.CENTER
            setPadding(0, dp(24), 0, dp(24))
        }
        card.addView(empty)
        list.emptyView = empty

        search.addTextChangedListener(object : TextWatcher {
            override fun beforeTextChanged(s: CharSequence?, start: Int, count: Int, after: Int) {}
            override fun onTextChanged(s: CharSequence?, start: Int, before: Int, count: Int) {}
            override fun afterTextChanged(s: Editable?) {
                adapter.filter(s?.toString().orEmpty())
            }
        })

        setContentView(scrim)
    }

    private inner class PickerAdapter(
        private val all: List<AutofillItems.Item>,
        private val onSurface: Int,
        private val muted: Int,
        private val accent: Int,
    ) : BaseAdapter() {
        private var shown: List<AutofillItems.Item> = all

        fun filter(query: String) {
            val q = query.trim().lowercase()
            shown = if (q.isEmpty()) all else all.filter {
                it.label.lowercase().contains(q) || it.value.lowercase().contains(q)
            }
            notifyDataSetChanged()
        }

        override fun getCount() = shown.size
        override fun getItem(position: Int) = shown[position]
        override fun getItemId(position: Int) = position.toLong()

        override fun getView(position: Int, convertView: View?, parent: ViewGroup?): View {
            val item = shown[position]
            val row = (convertView as? LinearLayout) ?: LinearLayout(this@AutofillAuthActivity).apply {
                orientation = LinearLayout.VERTICAL
                setPadding(dp(4), dp(10), dp(4), dp(10))
                addView(TextView(context).apply {
                    textSize = 12f
                    setTextColor(accent)
                })
                addView(TextView(context).apply {
                    textSize = 16f
                    setTextColor(onSurface)
                    setSingleLine()
                })
                addView(TextView(context).apply {
                    textSize = 13f
                    setTextColor(muted)
                    setSingleLine()
                })
            }
            (row.getChildAt(0) as TextView).text = item.documentTitle
            (row.getChildAt(1) as TextView).text = AutofillItems.shortLabel(item.label)
            (row.getChildAt(2) as TextView).text = mask(item.value)
            return row
        }
    }

    private fun mask(value: String): String {
        val v = value.replace("\n", " ")
        if (v.length <= 4) return "••••"
        return "•".repeat((v.length - 4).coerceAtMost(8)) + v.takeLast(4)
    }

    private fun dp(v: Int) = (v * resources.displayMetrics.density).toInt()

    companion object {
        private const val EXTRA_FIELD_ID = "field_id"
        private const val EXTRA_MODE = "mode"
        private const val EXTRA_LABEL = "label"
        private const val EXTRA_ENTRY_ID = "entry_id"
        private const val MODE_ITEM = "item"
        private const val MODE_SEARCH = "search"
        private const val REQ_CONFIRM = 41
        private const val GRACE_MS = 25_000L

        @Volatile
        private var lastAuthAt = 0L

        fun itemIntent(context: Context, fieldId: AutofillId, item: AutofillItems.Item): Intent =
            Intent(context, AutofillAuthActivity::class.java)
                .putExtra(EXTRA_FIELD_ID, fieldId)
                .putExtra(EXTRA_MODE, MODE_ITEM)
                .putExtra(EXTRA_LABEL, item.label)
                .putExtra(EXTRA_ENTRY_ID, item.entryId)

        fun searchIntent(context: Context, fieldId: AutofillId): Intent =
            Intent(context, AutofillAuthActivity::class.java)
                .putExtra(EXTRA_FIELD_ID, fieldId)
                .putExtra(EXTRA_MODE, MODE_SEARCH)

        /** Forget the grace window (e.g. when the vault is locked). */
        fun resetGrace() {
            lastAuthAt = 0L
        }
    }
}
