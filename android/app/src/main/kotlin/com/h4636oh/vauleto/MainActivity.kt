package com.h4636oh.vauleto

import android.content.ClipData
import android.content.ClipDescription
import android.content.ClipboardManager
import android.content.Context
import android.content.Intent
import android.content.pm.ShortcutInfo
import android.content.pm.ShortcutManager
import android.graphics.drawable.Icon
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.os.PersistableBundle
import android.util.Base64
import android.view.WindowManager
import android.widget.Toast
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.InputStream

class MainActivity : FlutterFragmentActivity() {
    private val CHANNEL = "com.h4636oh.vauleto/native"
    private var sharedMediaData: Map<String, Any>? = null
    private var pendingLaunchAction: Map<String, Any?>? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
        publishAppShortcuts()
        handleIncomingIntent(intent)
    }

    override fun onResume() {
        super.onResume()
        window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        handleIncomingIntent(intent)
    }

    private fun handleIncomingIntent(intent: Intent?) {
        if (intent == null) return

        // App shortcuts / widget / tile "open" extras
        val vauletoAction = intent.getStringExtra(EXTRA_VAULETO_ACTION)
        if (!vauletoAction.isNullOrEmpty()) {
            val entryId = intent.getStringExtra(EXTRA_ENTRY_ID)
            pendingLaunchAction = buildMap {
                put("action", vauletoAction)
                if (!entryId.isNullOrEmpty()) put("entryId", entryId)
            }
            // Consume so recreation / re-delivery doesn't replay forever
            intent.removeExtra(EXTRA_VAULETO_ACTION)
            intent.removeExtra(EXTRA_ENTRY_ID)
        }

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

                    // Cap shared ingest to avoid OOM on huge files
                    if (bytes != null && bytes.isNotEmpty() && bytes.size <= 15 * 1024 * 1024) {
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
        publishAppShortcuts()
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "copySensitiveText" -> {
                    val label = call.argument<String>("label") ?: "Credential"
                    val text = call.argument<String>("text") ?: ""
                    val timeoutSeconds = call.argument<Int>("timeoutSeconds") ?: 30
                    copyToClipboardSensitive(label, text, timeoutSeconds)
                    result.success(true)
                }
                "updatePinnedTargets" -> {
                    val targetsJson = call.argument<String>("targetsJson") ?: "[]"
                    SecurePinStore.savePinsJson(this, targetsJson)
                    result.success(true)
                }
                "syncKeyboardCredentials" -> {
                    val credentialsJson = call.argument<String>("credentialsJson") ?: "[]"
                    KeyboardCredentialStore.saveCredentialsJson(this, credentialsJson)
                    result.success(true)
                }
                "syncReminders" -> {
                    ReminderWorker.sync(this, call.argument<String>("json") ?: "[]")
                    result.success(true)
                }
                "requestNotificationPermission" -> {
                    if (!ReminderWorker.canNotify(this) && android.os.Build.VERSION.SDK_INT >= 33) {
                        androidx.core.app.ActivityCompat.requestPermissions(
                            this, arrayOf(android.Manifest.permission.POST_NOTIFICATIONS), 77,
                        )
                    }
                    result.success(ReminderWorker.canNotify(this))
                }
                "isAutofillEnabled" -> {
                    result.success(isAutofillEnabled())
                }
                "openAutofillSettings" -> {
                    result.success(openAutofillSettings())
                }
                "setVaultSessionUnlocked" -> {
                    val unlocked = call.argument<Boolean>("unlocked") ?: false
                    SecurePinStore.setSessionUnlocked(this, unlocked)
                    if (!unlocked && Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                        AutofillAuthActivity.resetGrace()
                    }
                    result.success(true)
                }
                "getLaunchAction" -> {
                    val data = pendingLaunchAction
                    pendingLaunchAction = null
                    result.success(data)
                }
                "updateWidgetFavorites" -> {
                    val favoritesJson = call.argument<String>("favoritesJson") ?: "[]"
                    VauletoFavoritesWidget.saveFavoritesJson(this, favoritesJson)
                    VauletoFavoritesWidget.refreshAll(this)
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
                "renderPdfPages" -> {
                    val bytes = call.argument<ByteArray>("bytes")
                    val width = call.argument<Int>("width") ?: 1080
                    val maxPages = call.argument<Int>("maxPages") ?: 20
                    if (bytes == null) {
                        result.success(emptyList<ByteArray>())
                        return@setMethodCallHandler
                    }
                    val main = Handler(Looper.getMainLooper())
                    Thread {
                        val pages = try {
                            PdfPages.render(cacheDir, bytes, width, maxPages)
                        } catch (e: Exception) {
                            emptyList()
                        }
                        main.post { result.success(pages) }
                    }.start()
                }
                "openExternalFile" -> {
                    val path = call.argument<String>("path") ?: ""
                    val mimeType = call.argument<String>("mimeType") ?: "*/*"
                    if (path.isEmpty()) {
                        result.success(false)
                        return@setMethodCallHandler
                    }
                    try {
                        val file = File(path)
                        if (!file.exists()) {
                            result.error("OPEN_ERROR", "File not found", null)
                            return@setMethodCallHandler
                        }
                        val uri = FileProvider.getUriForFile(
                            this,
                            "${applicationContext.packageName}.fileprovider",
                            file
                        )
                        val intent = Intent(Intent.ACTION_VIEW).apply {
                            setDataAndType(uri, mimeType)
                            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                        }
                        startActivity(Intent.createChooser(intent, "Open with"))
                        result.success(true)
                    } catch (e: Exception) {
                        result.error("OPEN_ERROR", e.message, null)
                    }
                }

                else -> result.notImplemented()
            }
        }
    }

    private fun isAutofillEnabled(): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return false
        val manager = getSystemService(android.view.autofill.AutofillManager::class.java) ?: return false
        return try {
            manager.hasEnabledAutofillServices()
        } catch (_: Exception) {
            false
        }
    }

    /** Opens the system "Autofill service" picker with Vauleto preselected where supported. */
    private fun openAutofillSettings(): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return false
        val direct = Intent(android.provider.Settings.ACTION_REQUEST_SET_AUTOFILL_SERVICE)
            .setData(Uri.parse("package:$packageName"))
        return try {
            startActivity(direct)
            true
        } catch (_: Exception) {
            try {
                startActivity(Intent(android.provider.Settings.ACTION_SETTINGS))
                true
            } catch (_: Exception) {
                false
            }
        }
    }

    private fun publishAppShortcuts() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.N_MR1) return
        try {
            val shortcutManager = getSystemService(ShortcutManager::class.java) ?: return
            val icon = Icon.createWithResource(this, R.mipmap.ic_launcher)

            fun shortcut(id: String, shortLabel: String, action: String, rank: Int): ShortcutInfo {
                val intent = Intent(this, MainActivity::class.java).apply {
                    this.action = Intent.ACTION_VIEW
                    putExtra(EXTRA_VAULETO_ACTION, action)
                    flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP or
                        Intent.FLAG_ACTIVITY_SINGLE_TOP
                }
                return ShortcutInfo.Builder(this, id)
                    .setShortLabel(shortLabel)
                    .setLongLabel(shortLabel)
                    .setIcon(icon)
                    .setRank(rank)
                    .setIntent(intent)
                    .build()
            }

            shortcutManager.dynamicShortcuts = listOf(
                shortcut("new_entry", "New Entry", ACTION_NEW, 0),
                shortcut("scan", "Scan", ACTION_SCAN, 1),
                shortcut("search", "Search", ACTION_SEARCH, 2),
            )
        } catch (e: Exception) {
            e.printStackTrace()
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

        // Auto-clear only if clipboard still holds this secret
        Handler(Looper.getMainLooper()).postDelayed({
            try {
                val current = clipboard.primaryClip
                val stillOurs = current != null &&
                    current.itemCount > 0 &&
                    current.getItemAt(0).coerceToText(this).toString() == text
                if (stillOurs) {
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                        clipboard.clearPrimaryClip()
                    } else {
                        clipboard.setPrimaryClip(ClipData.newPlainText("", ""))
                    }
                }
            } catch (e: Exception) {
                e.printStackTrace()
            }
        }, timeoutSeconds * 1000L)
    }

    companion object {
        const val EXTRA_VAULETO_ACTION = "vauleto_action"
        const val EXTRA_ENTRY_ID = "entry_id"
        const val ACTION_NEW = "new"
        const val ACTION_SCAN = "scan"
        const val ACTION_SEARCH = "search"
        const val ACTION_OPEN = "open"
    }
}
