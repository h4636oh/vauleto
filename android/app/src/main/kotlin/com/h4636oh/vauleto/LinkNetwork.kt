package com.h4636oh.vauleto

import android.content.Context
import android.net.wifi.WifiManager
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/**
 * Browser link: holds the Wi-Fi multicast lock while the link's mDNS
 * responder runs (lib/link/link_mdns.dart). Without it many Wi-Fi drivers
 * drop the multicast questions of the paired browser's computer. The lock is
 * not reference counted, so acquire/release are idempotent; it is released
 * when the link stops (vault locked or switched off) and when the activity
 * is destroyed.
 */
object LinkNetwork {
    private const val CHANNEL = "com.h4636oh.vauleto/link"
    private var lock: WifiManager.MulticastLock? = null

    fun register(messenger: BinaryMessenger, context: Context) {
        val app = context.applicationContext
        MethodChannel(messenger, CHANNEL).setMethodCallHandler { call, result ->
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
