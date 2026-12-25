package com.h4636oh.vauleto

import android.content.Context
import android.os.Build
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import org.json.JSONObject
import java.io.File
import java.io.FileOutputStream

/// Android side of the error log (lib/services/error_log.dart):
/// * an uncaught exception handler that appends the crash (type, message,
///   stack of code locations) to files/error_log_native.jsonl before the app
///   dies, then hands over to the previous handler. The Dart side cleans the
///   message, moves it into the log and deletes this file at the next start;
/// * `deviceInfo` (Android version, phone model) for the shared log's header.
object CrashLog {
    private const val CHANNEL = "com.h4636oh.vauleto/error_log"
    private const val FILE = "error_log_native.jsonl"

    /// Stops a crash loop from filling storage before the app is opened again.
    private const val MAX_FILE_BYTES = 64 * 1024L

    @Volatile
    private var installed = false

    fun register(messenger: BinaryMessenger, context: Context) {
        install(context.applicationContext)
        MethodChannel(messenger, CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "deviceInfo" -> result.success(
                    mapOf(
                        "release" to Build.VERSION.RELEASE,
                        "sdk" to Build.VERSION.SDK_INT,
                        "manufacturer" to Build.MANUFACTURER,
                        "model" to Build.MODEL,
                    ),
                )
                else -> result.notImplemented()
            }
        }
    }

    private fun install(app: Context) {
        synchronized(this) {
            if (installed) return
            installed = true
        }
        val previous = Thread.getDefaultUncaughtExceptionHandler()
        Thread.setDefaultUncaughtExceptionHandler { thread, error ->
            try {
                write(app, error)
            } catch (_: Throwable) {
            }
            previous?.uncaughtException(thread, error)
        }
    }

    private fun write(app: Context, error: Throwable) {
        val file = File(app.filesDir, FILE)
        if (file.length() > MAX_FILE_BYTES) return
        val stack = StringBuilder()
        var t: Throwable? = error
        var depth = 0
        while (t != null && depth < 4) {
            if (depth > 0) stack.append("Caused by: ").append(t.javaClass.name).append('\n')
            for (frame in t.stackTrace.take(25)) stack.append("at ").append(frame.toString()).append('\n')
            t = t.cause
            depth++
        }
        val version = try {
            app.packageManager.getPackageInfo(app.packageName, 0).versionName ?: ""
        } catch (_: Exception) {
            ""
        }
        val json = JSONObject()
            .put("time", System.currentTimeMillis())
            .put("type", error.javaClass.name)
            // Cleaned on the Dart side before it is kept or shown.
            .put("message", (error.message ?: "").take(1000))
            .put("stack", stack.toString())
            .put("version", version)
        FileOutputStream(file, true).use { it.write((json.toString() + "\n").toByteArray()) }
    }
}
