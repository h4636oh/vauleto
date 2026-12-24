package com.h4636oh.vauleto

import android.Manifest
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import androidx.core.content.ContextCompat
import androidx.work.ExistingPeriodicWorkPolicy
import androidx.work.ExistingWorkPolicy
import androidx.work.OneTimeWorkRequestBuilder
import androidx.work.PeriodicWorkRequestBuilder
import androidx.work.WorkManager
import androidx.work.Worker
import androidx.work.WorkerParameters
import org.json.JSONArray
import java.util.Calendar
import java.util.concurrent.TimeUnit

/**
 * Once a day, notifies about documents that expire soon (30, 7, 1, 0 days
 * before) and about reminder dates. Reads a small encrypted list synced from
 * the app: document id, name and the two dates. Nothing else leaves the vault.
 */
class ReminderWorker(context: Context, params: WorkerParameters) : Worker(context, params) {

    override fun doWork(): Result {
        check(applicationContext)
        return Result.success()
    }

    companion object {
        // Old "vaulet" names below are stored on devices: renaming would lose
        // state and leave the old schedule running.
        private const val CHANNEL_ID = "vaulet_reminders"
        private const val BLOB_KEY = "reminders"
        private const val PREFS = "VauletReminderState"
        private const val KEY_SENT = "sent"
        private const val PERIODIC = "vaulet_reminders_daily"
        private const val NOW = "vaulet_reminders_now"
        private val THRESHOLDS = listOf(30, 7, 1, 0)

        /** [json]: [{id, title, expiresAt?, remindAt?}] with epoch-ms dates. */
        fun sync(context: Context, json: String) {
            KeyboardCredentialStore.putEncrypted(context, BLOB_KEY, json)
            val wm = WorkManager.getInstance(context)
            wm.enqueueUniquePeriodicWork(
                PERIODIC,
                ExistingPeriodicWorkPolicy.KEEP,
                PeriodicWorkRequestBuilder<ReminderWorker>(1, TimeUnit.DAYS).build(),
            )
            wm.enqueueUniqueWork(NOW, ExistingWorkPolicy.REPLACE, OneTimeWorkRequestBuilder<ReminderWorker>().build())
        }

        fun canNotify(context: Context): Boolean =
            Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU ||
                ContextCompat.checkSelfPermission(context, Manifest.permission.POST_NOTIFICATIONS) ==
                PackageManager.PERMISSION_GRANTED

        private fun startOfDay(ms: Long): Long = Calendar.getInstance().apply {
            timeInMillis = ms
            set(Calendar.HOUR_OF_DAY, 0); set(Calendar.MINUTE, 0)
            set(Calendar.SECOND, 0); set(Calendar.MILLISECOND, 0)
        }.timeInMillis

        private fun daysBetween(fromMs: Long, toMs: Long): Int =
            Math.round((startOfDay(toMs) - startOfDay(fromMs)) / 86_400_000.0).toInt()

        fun check(context: Context) {
            if (!canNotify(context)) return
            val json = KeyboardCredentialStore.getEncrypted(context, BLOB_KEY) ?: return
            val items = try { JSONArray(json) } catch (_: Exception) { return }
            val prefs = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
            val sent = prefs.getStringSet(KEY_SENT, emptySet())!!.toMutableSet()
            val keep = mutableSetOf<String>()
            val now = System.currentTimeMillis()
            ensureChannel(context)

            for (i in 0 until items.length()) {
                val o = items.optJSONObject(i) ?: continue
                val id = o.optString("id")
                val title = o.optString("title").ifBlank { "A document" }

                if (o.has("expiresAt") && !o.isNull("expiresAt")) {
                    val exp = o.getLong("expiresAt")
                    val days = daysBetween(now, exp)
                    // The tightest threshold we are inside of, sent once.
                    val t = THRESHOLDS.filter { days in 0..it }.minOrNull()
                    if (t != null) {
                        val key = "$id|exp|$exp|$t"
                        keep.add(key)
                        if (key !in sent) {
                            val text = when (days) {
                                0 -> "$title expires today"
                                1 -> "$title expires tomorrow"
                                else -> "$title expires in $days days"
                            }
                            notify(context, key.hashCode(), id, text, "Tap to open and renew or update it.")
                        }
                    }
                }

                if (o.has("remindAt") && !o.isNull("remindAt")) {
                    val at = o.getLong("remindAt")
                    if (at <= now && daysBetween(at, now) <= 3) {
                        val key = "$id|rem|$at"
                        keep.add(key)
                        if (key !in sent) {
                            notify(context, key.hashCode(), id, "Reminder: $title", "Tap to open it in Vauleto.")
                        }
                    }
                }
            }
            prefs.edit().putStringSet(KEY_SENT, keep).apply()
        }

        private fun ensureChannel(context: Context) {
            if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
            val nm = context.getSystemService(NotificationManager::class.java)
            if (nm.getNotificationChannel(CHANNEL_ID) != null) return
            nm.createNotificationChannel(
                NotificationChannel(CHANNEL_ID, "Expiry & reminders", NotificationManager.IMPORTANCE_DEFAULT).apply {
                    description = "Documents that expire soon and reminders you set"
                }
            )
        }

        @Suppress("MissingPermission")
        private fun notify(context: Context, notificationId: Int, entryId: String, title: String, body: String) {
            val open = Intent(context, MainActivity::class.java).apply {
                flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP
                putExtra(MainActivity.EXTRA_VAULETO_ACTION, MainActivity.ACTION_OPEN)
                putExtra(MainActivity.EXTRA_ENTRY_ID, entryId)
            }
            val pi = PendingIntent.getActivity(
                context, notificationId, open,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
            )
            val n = NotificationCompat.Builder(context, CHANNEL_ID)
                .setSmallIcon(R.drawable.ic_vauleto_wallet)
                .setColor(0xFFFA6E5A.toInt())
                .setContentTitle(title)
                .setContentText(body)
                .setContentIntent(pi)
                .setAutoCancel(true)
                .setVisibility(NotificationCompat.VISIBILITY_PRIVATE)
                // What the lock screen shows: no document names.
                .setPublicVersion(
                    NotificationCompat.Builder(context, CHANNEL_ID)
                        .setSmallIcon(R.drawable.ic_vauleto_wallet)
                        .setColor(0xFFFA6E5A.toInt())
                        .setContentTitle("Vauleto")
                        .setContentText("A document needs your attention")
                        .build()
                )
                .build()
            NotificationManagerCompat.from(context).notify(notificationId, n)
        }
    }
}
