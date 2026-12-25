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
import android.os.SystemClock
import android.util.Base64
import android.view.WindowManager
import android.widget.Toast
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.InputStream
import java.security.MessageDigest

class MainActivity : FlutterFragmentActivity() {
    private val CHANNEL = "com.h4636oh.vauleto/native"
    private var sharedMediaData: Map<String, Any>? = null
    private var pendingLaunchAction: Map<String, Any?>? = null

    /// The secret last copied with copySensitiveText, until it is cleared:
    /// when to clear it (elapsedRealtime) and how to recognise it.
    private var clipDeadline = 0L
    private var clipTimestamp = 0L
    private var clipLabel: String? = null
    private var clipDigest: ByteArray? = null
    private val clipHandler = Handler(Looper.getMainLooper())
    private val clipClear = Runnable { clearSensitiveClipIfOurs() }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
        publishAppShortcuts()
        handleIncomingIntent(intent)
        Thread { KeyboardCredentialStore.purgeRemovedFeatureData(applicationContext) }.start()
    }

    override fun onDestroy() {
        LinkNetwork.release()
        // The link server lives in this activity's Flutter engine, which ends
        // with it: "Use while locked" cannot go on (see LinkService).
        if (!isChangingConfigurations) LinkService.stop(applicationContext)
        super.onDestroy()
    }

    override fun onResume() {
        super.onResume()
        window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
    }

    override fun onWindowFocusChanged(hasFocus: Boolean) {
        super.onWindowFocusChanged(hasFocus)
        // Back in front after the clear time passed (the delayed clear may
        // not have run, or could not see the clipboard from the background).
        // Checked on focus, not onResume: Android 10+ only lets the focused
        // app read the clipboard, so it can tell whether the clip is ours.
        if (hasFocus && clipDeadline != 0L && SystemClock.elapsedRealtime() >= clipDeadline) {
            clearSensitiveClipIfOurs()
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        handleIncomingIntent(intent)
    }

    private fun handleIncomingIntent(intent: Intent?) {
        if (intent == null) return

        // App shortcut and reminder-notification "open" extras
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

            if (uri != null && isForeignContentUri(uri)) {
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

    /// Only content:// URIs served by another app may be read for a share:
    /// a file:// URI or one of this app's own providers would be opened with
    /// this app's permissions (its private files).
    private fun isForeignContentUri(uri: Uri): Boolean {
        if (uri.scheme?.lowercase() != "content") return false
        val authority = uri.authority ?: return false
        if (authority == packageName || authority.startsWith("$packageName.")) return false
        return try {
            val owner = packageManager.resolveContentProvider(authority, 0)?.packageName
            owner != packageName
        } catch (e: Exception) {
            false
        }
    }

    /// Whether [file] is inside cache/share/, the only folder the
    /// FileProvider serves (res/xml/file_paths.xml).
    private fun isInShareCache(file: File): Boolean = try {
        val dir = File(cacheDir, "share").canonicalFile
        file.canonicalFile.toPath().startsWith(dir.toPath())
    } catch (e: Exception) {
        false
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        CrashLog.register(flutterEngine.dartExecutor.binaryMessenger, this)
        KeyGuard.register(flutterEngine.dartExecutor.binaryMessenger, this)
        DisplayControl.register(flutterEngine.dartExecutor.binaryMessenger, this)
        BackupFolder.register(flutterEngine.dartExecutor.binaryMessenger, this)
        LinkNetwork.register(flutterEngine.dartExecutor.binaryMessenger, this)
        LinkEscrowStore.register(flutterEngine.dartExecutor.binaryMessenger, this)
        QrScanner.register(flutterEngine.dartExecutor.binaryMessenger, this)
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
                "syncReminders" -> {
                    ReminderWorker.sync(this, call.argument<String>("json") ?: "[]")
                    result.success(true)
                }
                "sdkInt" -> result.success(android.os.Build.VERSION.SDK_INT)
                "requestNotificationPermission" -> {
                    if (!ReminderWorker.canNotify(this) && android.os.Build.VERSION.SDK_INT >= 33) {
                        androidx.core.app.ActivityCompat.requestPermissions(
                            this, arrayOf(android.Manifest.permission.POST_NOTIFICATIONS), 77,
                        )
                    }
                    result.success(ReminderWorker.canNotify(this))
                }
                "getLaunchAction" -> {
                    val data = pendingLaunchAction
                    pendingLaunchAction = null
                    result.success(data)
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
                "pdfPageCount" -> {
                    val bytes = call.argument<ByteArray>("bytes")
                    if (bytes == null) {
                        result.success(0)
                        return@setMethodCallHandler
                    }
                    val main = Handler(Looper.getMainLooper())
                    PdfPages.executor.execute {
                        val count = try {
                            PdfPages.pageCount(cacheDir, bytes)
                        } catch (e: Throwable) {
                            0
                        }
                        main.post { result.success(count) }
                    }
                }
                "renderPdfPages" -> {
                    // Pages [from, from + count) of the PDF, plus its page count.
                    val bytes = call.argument<ByteArray>("bytes")
                    val width = call.argument<Int>("width") ?: 1080
                    val from = call.argument<Int>("from") ?: 0
                    val count = call.argument<Int>("count") ?: 20
                    val empty = mapOf("pageCount" to 0, "pages" to emptyList<ByteArray>(), "aspects" to emptyList<Double>())
                    if (bytes == null) {
                        result.success(empty)
                        return@setMethodCallHandler
                    }
                    val main = Handler(Looper.getMainLooper())
                    PdfPages.executor.execute {
                        val reply = try {
                            val r = PdfPages.render(cacheDir, bytes, width, from, count)
                            mapOf("pageCount" to r.pageCount, "pages" to r.pages, "aspects" to r.aspects)
                        } catch (e: Throwable) {
                            empty
                        }
                        main.post { result.success(reply) }
                    }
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
                        if (!isInShareCache(file)) {
                            result.error("OPEN_ERROR", "Not a shareable file", null)
                            return@setMethodCallHandler
                        }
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

    private fun publishAppShortcuts() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.N_MR1) return
        try {
            val shortcutManager = getSystemService(ShortcutManager::class.java) ?: return
            // Each shortcut has its own glyph (drawable/ic_action_*), on the
            // same colours as the scan widget.
            fun shortcut(id: String, shortLabel: String, action: String, rank: Int, iconRes: Int): ShortcutInfo {
                val intent = Intent(this, MainActivity::class.java).apply {
                    this.action = Intent.ACTION_VIEW
                    putExtra(EXTRA_VAULETO_ACTION, action)
                    flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP or
                        Intent.FLAG_ACTIVITY_SINGLE_TOP
                }
                return ShortcutInfo.Builder(this, id)
                    .setShortLabel(shortLabel)
                    .setLongLabel(shortLabel)
                    .setIcon(Icon.createWithResource(this, iconRes))
                    .setRank(rank)
                    .setIntent(intent)
                    .build()
            }

            shortcutManager.dynamicShortcuts = listOf(
                shortcut("new_entry", "New Entry", ACTION_NEW, 0, R.drawable.ic_shortcut_new),
                shortcut("scan", "Scan", ACTION_SCAN, 1, R.drawable.ic_shortcut_scan),
                shortcut("search", "Search", ACTION_SEARCH, 2, R.drawable.ic_shortcut_search),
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
        // Android 13+ shows its own copy confirmation.
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) {
            Toast.makeText(this, "Copied (clears in ${timeoutSeconds}s)", Toast.LENGTH_SHORT).show()
        }

        // Remember how to recognise our clip later (the text only as a hash).
        clipLabel = label
        clipDigest = sha256(text)
        clipTimestamp = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            try {
                clipboard.primaryClipDescription?.timestamp ?: 0L
            } catch (e: Exception) {
                0L
            }
        } else {
            0L
        }
        clipDeadline = SystemClock.elapsedRealtime() + timeoutSeconds * 1000L
        clipHandler.removeCallbacks(clipClear)
        clipHandler.postDelayed(clipClear, timeoutSeconds * 1000L)
    }

    /// Clears the clipboard if it still holds the secret we copied, or if we
    /// cannot tell: from the background Android 10+ hides the clipboard, and
    /// a secret left behind is worse than clearing someone else's clip.
    private fun clearSensitiveClipIfOurs() {
        if (clipDeadline == 0L) return
        val clipboard = getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager
        try {
            if (clipStillOurs(clipboard) != false) {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                    clipboard.clearPrimaryClip()
                } else {
                    clipboard.setPrimaryClip(ClipData.newPlainText("", ""))
                }
            }
        } catch (e: Exception) {
            e.printStackTrace()
        }
        clipHandler.removeCallbacks(clipClear)
        clipDeadline = 0L
        clipTimestamp = 0L
        clipLabel = null
        clipDigest = null
    }

    /// true: our clip; false: something copied since; null: can't tell.
    private fun clipStillOurs(clipboard: ClipboardManager): Boolean? {
        val description = clipboard.primaryClipDescription ?: return null
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O && clipTimestamp != 0L) {
            return description.timestamp == clipTimestamp
        }
        if (description.label?.toString() != clipLabel) return false
        val clip = clipboard.primaryClip ?: return null
        if (clip.itemCount == 0) return false
        val digest = clipDigest ?: return null
        return MessageDigest.isEqual(sha256(clip.getItemAt(0).coerceToText(this).toString()), digest)
    }

    private fun sha256(text: String): ByteArray =
        MessageDigest.getInstance("SHA-256").digest(text.toByteArray(Charsets.UTF_8))

    companion object {
        const val EXTRA_VAULETO_ACTION = "vauleto_action"
        const val EXTRA_ENTRY_ID = "entry_id"
        const val ACTION_NEW = "new"
        const val ACTION_SCAN = "scan"
        const val ACTION_SEARCH = "search"
        const val ACTION_OPEN = "open"
    }
}
