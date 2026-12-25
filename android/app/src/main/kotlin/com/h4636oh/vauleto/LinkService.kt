package com.h4636oh.vauleto

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.net.wifi.WifiManager
import android.os.Build
import android.os.IBinder
import android.os.PowerManager
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import androidx.core.content.ContextCompat

/**
 * Browser link: a foreground service that runs while the Dart link server
 * (lib/link/link_server.dart) does. It does no work itself. It keeps the
 * process in the foreground-service state, which Android exempts from the
 * cached-app freezer and from Doze / App Standby network blocking, so a
 * connected browser keeps working with the screen off; it holds a Wi-Fi lock
 * so the radio stays responsive; and while some browser has "Use while
 * locked" it keeps the server going after Vauleto locks.
 *
 * Its notification says so, with a Stop action. The server lives in the
 * activity's Flutter engine: closing Vauleto from Recents destroys that
 * engine, so [onTaskRemoved] (and MainActivity.onDestroy) stop the service
 * too, and the notification says that closing the app stops browser access.
 *
 * Type connectedDevice: it serves a paired computer on the local network
 * (runtime prerequisite on Android 14+: CHANGE_WIFI_MULTICAST_STATE, which
 * the link's mDNS responder already holds).
 */
class LinkService : Service() {
    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == ACTION_STOP) {
            onStopRequested?.invoke()
            shutdown()
            return START_NOT_STICKY
        }
        val browsers = intent?.getIntExtra(EXTRA_BROWSERS, 1) ?: 1
        val n = buildNotification(this, browsers)
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                startForeground(NOTE_ID, n, ServiceInfo.FOREGROUND_SERVICE_TYPE_CONNECTED_DEVICE)
            } else {
                startForeground(NOTE_ID, n)
            }
            running = true
            holdWifi(this)
        } catch (e: Exception) {
            // Not allowed (started from the background, missing prerequisite):
            // the link then only works while Vauleto is on screen.
            running = false
            stopSelf()
        }
        // After the process dies the Dart server is gone too: nothing to restart.
        return START_NOT_STICKY
    }

    override fun onTaskRemoved(rootIntent: Intent?) {
        // Swiped away from Recents: the Flutter engine (and the server) end
        // with the activity. Say so by removing the notification.
        onStopRequested?.invoke()
        shutdown()
        super.onTaskRemoved(rootIntent)
    }

    override fun onDestroy() {
        running = false
        releaseWake()
        releaseWifi()
        super.onDestroy()
    }

    private fun shutdown() {
        running = false
        releaseWake()
        releaseWifi()
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
            stopForeground(STOP_FOREGROUND_REMOVE)
        } else {
            @Suppress("DEPRECATION")
            stopForeground(true)
        }
        stopSelf()
    }

    companion object {
        private const val CHANNEL_ID = "vauleto_link"
        private const val ACCESS_CHANNEL_ID = "vauleto_link_access"
        private const val NOTE_ID = 47123
        private const val ACTION_STOP = "com.h4636oh.vauleto.action.LINK_STOP"
        private const val EXTRA_BROWSERS = "browsers"

        /** Set by LinkNetwork: tells Dart to stop the server (Stop tapped, app closed). */
        @Volatile
        var onStopRequested: (() -> Unit)? = null

        @Volatile
        var running = false
            private set

        private var wake: PowerManager.WakeLock? = null
        private var wifi: WifiManager.WifiLock? = null

        /** Only while the service runs: keeps Wi-Fi out of its deepest power save. */
        @Synchronized
        private fun holdWifi(context: Context) {
            try {
                val l = wifi ?: run {
                    val wm = context.applicationContext.getSystemService(Context.WIFI_SERVICE) as WifiManager
                    val mode = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                        WifiManager.WIFI_MODE_FULL_LOW_LATENCY
                    } else {
                        @Suppress("DEPRECATION")
                        WifiManager.WIFI_MODE_FULL_HIGH_PERF
                    }
                    wm.createWifiLock(mode, "vauleto:link").also {
                        it.setReferenceCounted(false)
                        wifi = it
                    }
                }
                if (!l.isHeld) l.acquire()
            } catch (_: Exception) {
            }
        }

        @Synchronized
        private fun releaseWifi() {
            try {
                wifi?.let { if (it.isHeld) it.release() }
            } catch (_: Exception) {
            }
        }
        private var accessId = 0

        /** Starts or updates the service. Must be called while Vauleto is on screen. */
        fun start(context: Context, browsers: Int): Boolean {
            ensureChannels(context)
            return try {
                ContextCompat.startForegroundService(
                    context,
                    Intent(context, LinkService::class.java).putExtra(EXTRA_BROWSERS, browsers),
                )
                true
            } catch (e: Exception) {
                false
            }
        }

        fun stop(context: Context) {
            releaseWake()
            releaseWifi()
            running = false
            try {
                context.stopService(Intent(context, LinkService::class.java))
            } catch (_: Exception) {
            }
        }

        /**
         * Keeps the CPU awake for [ms] while a browser uses the vault in
         * locked mode (0 releases). Each call restarts the timeout.
         */
        @Synchronized
        fun awake(context: Context, ms: Long) {
            if (ms <= 0) {
                releaseWake()
                return
            }
            val w = wake ?: (context.applicationContext.getSystemService(Context.POWER_SERVICE) as PowerManager)
                .newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "vauleto:link").also {
                    it.setReferenceCounted(false)
                    wake = it
                }
            try {
                w.acquire(ms.coerceAtMost(15 * 60 * 1000L))
            } catch (_: Exception) {
            }
        }

        @Synchronized
        private fun releaseWake() {
            try {
                wake?.let { if (it.isHeld) it.release() }
            } catch (_: Exception) {
            }
        }

        /**
         * "<browser> used <document>" for an access while Vauleto was locked.
         * The lock screen shows only a generic line.
         */
        @Suppress("MissingPermission")
        fun notifyAccess(context: Context, title: String, text: String) {
            if (!ReminderWorker.canNotify(context)) return
            ensureChannels(context)
            val open = PendingIntent.getActivity(
                context, 1, Intent(context, MainActivity::class.java).apply {
                    flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP
                },
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
            )
            val n = NotificationCompat.Builder(context, ACCESS_CHANNEL_ID)
                .setSmallIcon(R.drawable.ic_vauleto_wallet)
                .setColor(0xFFFA6E5A.toInt())
                .setContentTitle(title)
                .setContentText(text)
                .setContentIntent(open)
                .setAutoCancel(true)
                .setCategory(NotificationCompat.CATEGORY_STATUS)
                .setVisibility(NotificationCompat.VISIBILITY_PRIVATE)
                .setPublicVersion(
                    NotificationCompat.Builder(context, ACCESS_CHANNEL_ID)
                        .setSmallIcon(R.drawable.ic_vauleto_wallet)
                        .setColor(0xFFFA6E5A.toInt())
                        .setContentTitle("Vauleto")
                        .setContentText("A browser used your documents")
                        .build()
                )
                .build()
            // A few ids in rotation: recent accesses stay visible, older ones are replaced.
            accessId = (accessId + 1) % 5
            NotificationManagerCompat.from(context).notify(NOTE_ID + 1 + accessId, n)
        }

        private fun buildNotification(context: Context, browsers: Int): Notification {
            val stop = PendingIntent.getService(
                context, 0, Intent(context, LinkService::class.java).setAction(ACTION_STOP),
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
            )
            val open = PendingIntent.getActivity(
                context, 0, Intent(context, MainActivity::class.java).apply {
                    flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP
                },
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
            )
            val who = if (browsers == 1) "1 browser" else "$browsers browsers"
            val (short, long) = if (browsers > 0) {
                "$who can use your documents with a PIN" to
                    "$who can use your documents with a PIN, even while Vauleto is locked. " +
                    "Tap Stop, or close Vauleto from Recents, to stop this until you next unlock."
            } else {
                "Paired browsers can connect while Vauleto is unlocked" to
                    "Paired browsers can connect while Vauleto is unlocked. It stops when Vauleto locks; " +
                    "tap Stop to stop it now."
            }
            return NotificationCompat.Builder(context, CHANNEL_ID)
                .setSmallIcon(R.drawable.ic_vauleto_wallet)
                .setColor(0xFFFA6E5A.toInt())
                .setContentTitle("Vauleto Link is on")
                .setContentText(short)
                .setStyle(NotificationCompat.BigTextStyle().bigText(long))
                .setOngoing(true)
                .setOnlyAlertOnce(true)
                .setShowWhen(false)
                .setContentIntent(open)
                .addAction(0, "Stop", stop)
                .setCategory(NotificationCompat.CATEGORY_SERVICE)
                .setVisibility(NotificationCompat.VISIBILITY_PUBLIC) // says nothing about documents
                .setForegroundServiceBehavior(NotificationCompat.FOREGROUND_SERVICE_IMMEDIATE)
                .build()
        }

        private fun ensureChannels(context: Context) {
            if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
            val nm = context.getSystemService(NotificationManager::class.java)
            if (nm.getNotificationChannel(CHANNEL_ID) == null) {
                nm.createNotificationChannel(
                    NotificationChannel(CHANNEL_ID, "Browser link", NotificationManager.IMPORTANCE_LOW).apply {
                        description = "Shown while browsers can use your documents with a PIN"
                        setShowBadge(false)
                    }
                )
            }
            if (nm.getNotificationChannel(ACCESS_CHANNEL_ID) == null) {
                nm.createNotificationChannel(
                    NotificationChannel(ACCESS_CHANNEL_ID, "Browser access while locked", NotificationManager.IMPORTANCE_DEFAULT).apply {
                        description = "Each time a browser uses a document while Vauleto is locked"
                    }
                )
            }
        }
    }
}
