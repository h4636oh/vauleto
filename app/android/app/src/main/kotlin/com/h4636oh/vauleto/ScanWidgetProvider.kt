package com.h4636oh.vauleto

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.Context
import android.content.Intent
import android.widget.RemoteViews

/**
 * Home-screen widget: one tap opens Vauleto straight into a camera scan, so
 * the fields fill in automatically. It sends the same "scan" launch action as
 * the launcher shortcut (MainActivity.ACTION_SCAN); the app still asks to
 * unlock first, and nothing about the vault is ever shown on the widget.
 */
class ScanWidgetProvider : AppWidgetProvider() {
    override fun onUpdate(context: Context, manager: AppWidgetManager, appWidgetIds: IntArray) {
        val views = RemoteViews(context.packageName, R.layout.widget_scan).apply {
            setOnClickPendingIntent(R.id.widget_scan_root, scanIntent(context))
        }
        manager.updateAppWidget(appWidgetIds, views)
    }

    private fun scanIntent(context: Context): PendingIntent {
        val intent = Intent(context, MainActivity::class.java).apply {
            action = Intent.ACTION_VIEW
            putExtra(MainActivity.EXTRA_VAULETO_ACTION, MainActivity.ACTION_SCAN)
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP or
                Intent.FLAG_ACTIVITY_SINGLE_TOP
        }
        return PendingIntent.getActivity(
            context,
            REQUEST_SCAN,
            intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
    }

    private companion object {
        const val REQUEST_SCAN = 0x5CA9
    }
}
