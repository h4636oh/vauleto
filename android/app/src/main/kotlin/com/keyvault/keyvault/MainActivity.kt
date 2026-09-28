package com.keyvault.keyvault

import android.content.ClipData
import android.content.ClipDescription
import android.content.ClipboardManager
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.os.PersistableBundle
import android.util.Base64
import android.view.WindowManager
import android.widget.Toast
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.InputStream

class MainActivity : FlutterFragmentActivity() {
    private val CHANNEL = "com.keyvault.app/native"
    private var sharedMediaData: Map<String, Any>? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // Enforce FLAG_SECURE globally to prevent screenshots and task switcher previews (FR-2.4)
        window.setFlags(
            WindowManager.LayoutParams.FLAG_SECURE,
            WindowManager.LayoutParams.FLAG_SECURE
        )
        handleIncomingIntent(intent)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        handleIncomingIntent(intent)
    }

    private fun handleIncomingIntent(intent: Intent?) {
        if (intent == null) return
        val action = intent.action
        val type = intent.type

        if ((Intent.ACTION_SEND == action || Intent.ACTION_SEND_MULTIPLE == action) && type != null) {
            val uri: Uri? = if (Intent.ACTION_SEND == action) {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                    intent.getParcelableExtra(Intent.EXTRA_STREAM, Uri::class.java)
                } else {
                    @Suppress("DEPRECATION")
                    intent.getParcelableExtra<Uri>(Intent.EXTRA_STREAM)
                }
            } else {
                val list = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                    intent.getParcelableArrayListExtra(Intent.EXTRA_STREAM, Uri::class.java)
                } else {
                    @Suppress("DEPRECATION")
                    intent.getParcelableArrayListExtra<Uri>(Intent.EXTRA_STREAM)
                }
                list?.firstOrNull()
            }

            if (uri != null) {
                try {
                    val inputStream: InputStream? = contentResolver.openInputStream(uri)
                    val bytes = inputStream?.readBytes()
                    inputStream?.close()

                    if (bytes != null && bytes.isNotEmpty()) {
                        val base64 = Base64.encodeToString(bytes, Base64.NO_WRAP)
                        val mime = type.lowercase()
                        val isPdf = mime.contains("pdf")
                        val fileName = if (isPdf) "Shared Document.pdf" else "Shared Photo.jpg"

                        sharedMediaData = mapOf(
                            "name" to fileName,
                            "mimeType" to mime,
                            "base64" to base64,
                            "isPdf" to isPdf
                        )
                    }
                } catch (e: Exception) {
                    e.printStackTrace()
                }
            }
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "copySensitiveText" -> {
                    val label = call.argument<String>("label") ?: "Credential"
                    val text = call.argument<String>("text") ?: ""
                    val timeoutSeconds = call.argument<Int>("timeoutSeconds") ?: 30
                    copyToClipboardSensitive(label, text, timeoutSeconds)
                    result.success(true)
                }
                "updatePinnedTarget" -> {
                    val targetJson = call.argument<String>("targetJson") ?: ""
                    val prefs = getSharedPreferences("KeyVaultPrefs", Context.MODE_PRIVATE)
                    prefs.edit().putString("pinned_target_json", targetJson).apply()
                    result.success(true)
                }
                "updatePinnedTargets" -> {
                    val targetsJson = call.argument<String>("targetsJson") ?: "[]"
                    val prefs = getSharedPreferences("KeyVaultPrefs", Context.MODE_PRIVATE)
                    prefs.edit().putString("pinned_targets_json", targetsJson).apply()
                    result.success(true)
                }
                "getInitialSharedMedia" -> {
                    val data = sharedMediaData
                    sharedMediaData = null
                    result.success(data)
                }
                "launchUrl" -> {
                    val urlStr = call.argument<String>("url") ?: ""
                    if (urlStr.isNotEmpty()) {
                        try {
                            val intent = Intent(Intent.ACTION_VIEW, Uri.parse(urlStr))
                            startActivity(intent)
                            result.success(true)
                        } catch (e: Exception) {
                            result.error("LAUNCH_ERROR", e.message, null)
                        }
                    } else {
                        result.success(false)
                    }
                }
                "openInputMethodSettings" -> {
                    try {
                        val intent = Intent(android.provider.Settings.ACTION_INPUT_METHOD_SETTINGS)
                        intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                        startActivity(intent)
                        result.success(true)
                    } catch (e: Exception) {
                        result.error("SETTINGS_ERROR", e.message, null)
                    }
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun copyToClipboardSensitive(label: String, text: String, timeoutSeconds: Int) {
        val clipboard = getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager
        val clip = ClipData.newPlainText(label, text)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            clip.description.extras = PersistableBundle().apply {
                putBoolean(ClipDescription.EXTRA_IS_SENSITIVE, true)
            }
        }
        clipboard.setPrimaryClip(clip)
        Toast.makeText(this, "Copied to clipboard (auto-clears in ${timeoutSeconds}s)", Toast.LENGTH_SHORT).show()

        // Auto-clear clipboard after timeout
        Handler(Looper.getMainLooper()).postDelayed({
            try {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                    clipboard.clearPrimaryClip()
                } else {
                    clipboard.setPrimaryClip(ClipData.newPlainText("", ""))
                }
            } catch (e: Exception) {
                e.printStackTrace()
            }
        }, timeoutSeconds * 1000L)
    }
}
