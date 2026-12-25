package com.h4636oh.vauleto

import android.content.Context
import android.net.wifi.WifiManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/**
 * Browser link: holds the Wi-Fi multicast lock while the link's mDNS
 * responder runs (lib/link/link_mdns.dart). Without it many Wi-Fi drivers
 * drop the multicast questions of the paired browser's computer. The lock is
 * not reference counted, so acquire/release are idempotent; it is released
 * when the link stops (vault locked or switched off) and when the activity
 * is destroyed.
 *
 * Also drives [LinkService] ("Use while locked"): start/stop, the access
 * notifications and a CPU wake lock while a locked-mode browser is active.
 * When the service's Stop is tapped (or Vauleto is closed from Recents)
 * Dart is told through "stopRequested".
 *
 * "deviceName" gives the phone's friendly name for the paired browsers
 * ("Connected to Pixel 8").
 */
object LinkNetwork {
    private const val CHANNEL = "com.h4636oh.vauleto/link"
    private var lock: WifiManager.MulticastLock? = null

    fun register(messenger: BinaryMessenger, context: Context) {
        val app = context.applicationContext
        val channel = MethodChannel(messenger, CHANNEL)
        val main = Handler(Looper.getMainLooper())
        LinkService.onStopRequested = {
            main.post {
                try {
                    channel.invokeMethod("stopRequested", null)
                } catch (_: Exception) {
                }
            }
        }
        LinkService.onDisconnectRequested = {
            main.post {
                try {
                    channel.invokeMethod("disconnectRequested", null)
                } catch (_: Exception) {
                }
            }
        }
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "acquireMulticastLock" -> {
                    try {
                        val l = lock ?: (app.getSystemService(Context.WIFI_SERVICE) as WifiManager)
                            .createMulticastLock("vauleto-link").also {
                                it.setReferenceCounted(false)
                                lock = it
                            }
                        if (!l.isHeld) l.acquire()
                        result.success(true)
                    } catch (e: Exception) {
                        result.success(false)
                    }
                }
                "releaseMulticastLock" -> {
                    release()
                    result.success(true)
                }
                "startService" -> {
                    val n = call.argument<Int>("browsers") ?: 1
                    result.success(LinkService.start(app, n))
                }
                "updateService" -> {
                    LinkService.update(app, call.argument<List<String>>("connected") ?: emptyList())
                    result.success(true)
                }
                "stopService" -> {
                    LinkService.stop(app)
                    result.success(true)
                }
                "serviceRunning" -> result.success(LinkService.running)
                "deviceName" -> result.success(deviceName(app))
                "awake" -> {
                    LinkService.awake(app, (call.argument<Any>("ms") as? Number)?.toLong() ?: 0L)
                    result.success(true)
                }
                "notifyAccess" -> {
                    LinkService.notifyAccess(
                        app,
                        call.argument<String>("title") ?: "A browser used Vauleto",
                        call.argument<String>("text") ?: "",
                    )
                    result.success(true)
                }
                else -> result.notImplemented()
            }
        }
    }

    /**
     * The name the user gave the phone (Settings › About phone › Device name,
     * Settings.Global "device_name", readable without a permission on every
     * API level we support), else the model without a repeated maker:
     * "Pixel 8", or "Samsung SM-S911B" when the model is only a code.
     */
    fun deviceName(context: Context): String {
        try {
            val n = Settings.Global.getString(context.contentResolver, "device_name")
            if (!n.isNullOrBlank()) return n.trim()
        } catch (_: Exception) {
        }
        val maker = Build.MANUFACTURER?.trim().orEmpty()
        var model = Build.MODEL?.trim().orEmpty()
        if (maker.isNotEmpty() && model.startsWith(maker, ignoreCase = true)) {
            model = model.substring(maker.length).trim()
        }
        val prettyMaker = maker.replaceFirstChar { it.titlecase() }
        return when {
            model.isEmpty() -> prettyMaker.ifEmpty { "Android phone" }
            // A bare model code ("SM-S911B") says little without the maker.
            !model.contains(' ') && Regex("^[A-Z0-9]+-[A-Z0-9-]+$").matches(model) && prettyMaker.isNotEmpty() ->
                "$prettyMaker $model"
            else -> model
        }
    }

    fun release() {
        try {
            lock?.let { if (it.isHeld) it.release() }
        } catch (_: Exception) {
        }
    }
}
