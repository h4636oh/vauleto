package com.h4636oh.vauleto

import android.content.Context
import android.net.wifi.WifiManager
import android.os.Handler
import android.os.Looper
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
                "stopService" -> {
                    LinkService.stop(app)
                    result.success(true)
                }
                "serviceRunning" -> result.success(LinkService.running)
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

    fun release() {
        try {
            lock?.let { if (it.isHeld) it.release() }
        } catch (_: Exception) {
        }
    }
}
