package com.h4636oh.vauleto

import android.app.Activity
import android.content.ContentResolver
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.provider.DocumentsContract
import androidx.activity.result.ActivityResultLauncher
import androidx.activity.result.contract.ActivityResultContracts
import androidx.fragment.app.FragmentActivity
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicInteger

/**
 * A folder the user picked with the Storage Access Framework (local storage,
 * SD card, USB drive, or any cloud app that offers folders), where automatic
 * backups are written. Access survives restarts through a persisted URI
 * permission. The app itself never needs storage permissions.
 *
 * Channel methods (all file work runs on a background thread):
 * - pickFolder → {uri, name} or null if cancelled
 * - checkAccess(uri) → Boolean: permission still held and folder reachable
 * - folderName(uri) → String?
 * - writeFile(uri, name, data: String|ByteArray, mimeType?) → true; replaces a file of that name
 * - listFiles(uri) → List<String> of file names directly in the folder
 * - deleteFile(uri, name) → Boolean (false if there was no such file)
 * - releaseFolder(uri) → true; gives up the persisted permission
 */
object BackupFolder {
    private const val CHANNEL = "com.h4636oh.vauleto/backup_folder"

    private val io: ExecutorService = Executors.newSingleThreadExecutor { r ->
        Thread(r, "backup-folder").apply { isDaemon = true }
    }
    private val main = Handler(Looper.getMainLooper())
    private val launchCount = AtomicInteger(0)

    /** The folder picker in progress, if any (one at a time). */
    private var pendingPick: MethodChannel.Result? = null
    private var pendingLauncher: ActivityResultLauncher<Intent>? = null

    fun register(messenger: BinaryMessenger, activity: FragmentActivity) {
        // An activity recreated with a new engine registers again; a picker
        // left open by the previous one can no longer answer.
        pendingLauncher?.unregister()
        pendingLauncher = null
        pendingPick?.error("cancelled", "Activity was recreated", null)
        pendingPick = null

        val appContext = activity.applicationContext
        MethodChannel(messenger, CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "pickFolder" -> pickFolder(activity, result)
                "checkAccess" -> {
                    val uri = call.argument<String>("uri")
                    if (uri == null) return@setMethodCallHandler result.success(false)
                    background(result) { checkAccess(appContext, Uri.parse(uri)) }
                }
                "folderName" -> {
                    val uri = call.argument<String>("uri")
                    if (uri == null) return@setMethodCallHandler result.success(null)
                    background(result) { folderName(appContext.contentResolver, Uri.parse(uri)) }
                }
                "writeFile" -> {
                    val uri = call.argument<String>("uri")
                    val name = call.argument<String>("name")
                    val raw: Any? = call.argument<Any>("data")
                    val mime = call.argument<String>("mimeType") ?: "application/octet-stream"
                    if (uri == null || name.isNullOrBlank() || raw == null || name.contains('/')) {
                        return@setMethodCallHandler result.error("bad_args", "uri, name and data are required", null)
                    }
                    background(result) {
                        val bytes = when (raw) {
                            is ByteArray -> raw
                            is String -> raw.toByteArray(Charsets.UTF_8)
                            else -> throw IllegalArgumentException("data must be a String or bytes")
                        }
                        writeFile(appContext.contentResolver, Uri.parse(uri), name, mime, bytes)
                        true
                    }
                }
                "listFiles" -> {
                    val uri = call.argument<String>("uri")
                    if (uri == null) return@setMethodCallHandler result.error("bad_args", "uri is required", null)
                    background(result) {
                        listChildren(appContext.contentResolver, Uri.parse(uri)).map { it.second }
                    }
                }
                "deleteFile" -> {
                    val uri = call.argument<String>("uri")
                    val name = call.argument<String>("name")
                    if (uri == null || name.isNullOrBlank()) {
                        return@setMethodCallHandler result.error("bad_args", "uri and name are required", null)
                    }
                    background(result) {
                        val tree = Uri.parse(uri)
                        val doc = findChild(appContext.contentResolver, tree, name)
                        doc != null && DocumentsContract.deleteDocument(appContext.contentResolver, doc)
                    }
                }
                "releaseFolder" -> {
                    val uri = call.argument<String>("uri")
                    if (uri != null) {
                        try {
                            appContext.contentResolver.releasePersistableUriPermission(
                                Uri.parse(uri),
                                Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION,
                            )
                        } catch (_: Exception) {
                            // Not held (any more): nothing to release.
                        }
                    }
                    result.success(true)
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun pickFolder(activity: FragmentActivity, result: MethodChannel.Result) {
        if (pendingPick != null) {
            result.error("busy", "A folder picker is already open", null)
            return
        }
        val appContext = activity.applicationContext
        // The registry's un-owned register() may be called at any time (the
        // lifecycle-owner variant must be called before STARTED); it is
        // unregistered as soon as the result arrives.
        val key = "vauleto_backup_folder_${launchCount.incrementAndGet()}"
        val launcher = activity.activityResultRegistry.register(
            key,
            ActivityResultContracts.StartActivityForResult(),
        ) { res ->
            pendingLauncher?.unregister()
            pendingLauncher = null
            val reply = pendingPick ?: return@register
            pendingPick = null
            val tree = res.data?.data
            if (res.resultCode != Activity.RESULT_OK || tree == null) {
                reply.success(null)
                return@register
            }
            try {
                appContext.contentResolver.takePersistableUriPermission(
                    tree,
                    Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION,
                )
            } catch (e: Exception) {
                reply.error("no_permission", "This folder can't be kept: ${e.message}", null)
                return@register
            }
            background(reply) {
                mapOf(
                    "uri" to tree.toString(),
                    "name" to (folderName(appContext.contentResolver, tree) ?: tree.lastPathSegment ?: "Folder"),
                )
            }
        }
        pendingPick = result
        pendingLauncher = launcher
        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT_TREE).apply {
            addFlags(
                Intent.FLAG_GRANT_READ_URI_PERMISSION or
                    Intent.FLAG_GRANT_WRITE_URI_PERMISSION or
                    Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION or
                    Intent.FLAG_GRANT_PREFIX_URI_PERMISSION,
            )
        }
        try {
            launcher.launch(intent)
        } catch (e: Exception) {
            launcher.unregister()
            pendingLauncher = null
            pendingPick = null
            result.error("no_picker", "No folder picker available: ${e.message}", null)
        }
    }

    /** Runs [block] on the IO thread and replies on the main thread. */
    private fun background(result: MethodChannel.Result, block: () -> Any?) {
        io.execute {
            try {
                val value = block()
                main.post { result.success(value) }
            } catch (e: SecurityException) {
                main.post { result.error("no_permission", e.message ?: "Folder access was revoked", null) }
            } catch (e: Throwable) {
                main.post { result.error("io_error", e.message ?: e.javaClass.simpleName, null) }
            }
        }
    }

    private fun rootDocument(tree: Uri): Uri =
        DocumentsContract.buildDocumentUriUsingTree(tree, DocumentsContract.getTreeDocumentId(tree))

    private fun checkAccess(context: Context, tree: Uri): Boolean {
        val held = context.contentResolver.persistedUriPermissions.any {
            it.uri == tree && it.isWritePermission
        }
        if (!held) return false
        return try {
            context.contentResolver.query(
                rootDocument(tree),
                arrayOf(DocumentsContract.Document.COLUMN_DOCUMENT_ID),
                null, null, null,
            )?.use { it.moveToFirst() } ?: false
        } catch (_: Exception) {
            false
        }
    }

    private fun folderName(resolver: ContentResolver, tree: Uri): String? = try {
        resolver.query(
            rootDocument(tree),
            arrayOf(DocumentsContract.Document.COLUMN_DISPLAY_NAME),
            null, null, null,
        )?.use { c -> if (c.moveToFirst()) c.getString(0) else null }
    } catch (_: Exception) {
        null
    }

    /** (document uri, display name) of the files directly in the folder. */
    private fun listChildren(resolver: ContentResolver, tree: Uri): List<Pair<Uri, String>> {
        val children = DocumentsContract.buildChildDocumentsUriUsingTree(
            tree, DocumentsContract.getTreeDocumentId(tree),
        )
        val out = mutableListOf<Pair<Uri, String>>()
        val cursor = resolver.query(
            children,
            arrayOf(
                DocumentsContract.Document.COLUMN_DOCUMENT_ID,
                DocumentsContract.Document.COLUMN_DISPLAY_NAME,
                DocumentsContract.Document.COLUMN_MIME_TYPE,
            ),
            null, null, null,
        ) ?: throw IllegalStateException("The folder can't be read (storage offline?)")
        cursor.use { c ->
            while (c.moveToNext()) {
                val id = c.getString(0) ?: continue
                val name = c.getString(1) ?: continue
                if (c.getString(2) == DocumentsContract.Document.MIME_TYPE_DIR) continue
                out.add(DocumentsContract.buildDocumentUriUsingTree(tree, id) to name)
            }
        }
        return out
    }

    private fun findChild(resolver: ContentResolver, tree: Uri, name: String): Uri? =
        listChildren(resolver, tree).firstOrNull { it.second == name }?.first

    private fun writeFile(resolver: ContentResolver, tree: Uri, name: String, mime: String, bytes: ByteArray) {
        val existing = findChild(resolver, tree, name)
        if (existing != null) {
            // Replace in place; "wt" truncates. Providers that don't support
            // it get the old file deleted and a new one created instead.
            val replaced = try {
                resolver.openOutputStream(existing, "wt")?.use { it.write(bytes); it.flush() } != null
            } catch (_: Exception) {
                false
            }
            if (replaced) return
            DocumentsContract.deleteDocument(resolver, existing)
        }
        val created = DocumentsContract.createDocument(resolver, rootDocument(tree), mime, name)
            ?: throw IllegalStateException("The folder refused a new file")
        try {
            val stream = resolver.openOutputStream(created, "w")
                ?: throw IllegalStateException("The new file can't be opened")
            stream.use { it.write(bytes); it.flush() }
        } catch (e: Exception) {
            // Don't leave a half-written backup behind.
            try {
                DocumentsContract.deleteDocument(resolver, created)
            } catch (_: Exception) {
            }
            throw e
        }
    }
}
