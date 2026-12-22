package com.keyvault.keyvault

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.view.View
import android.widget.RemoteViews
import org.json.JSONArray

/**
 * Home-screen widget showing up to three favorite entry titles.
 * Data comes from SharedPreferences key [PREF_KEY] as a JSON array of `{id,title}`.
 */
class VauletFavoritesWidget : AppWidgetProvider() {

    override fun onUpdate(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetIds: IntArray,
    ) {
        for (appWidgetId in appWidgetIds) {
            updateAppWidget(context, appWidgetManager, appWidgetId)
        }
    }

    companion object {
        const val PREFS = "KeyVaultPrefs"
        const val PREF_KEY = "widget_favorites_json"

        data class Favorite(val id: String, val title: String)

        fun saveFavoritesJson(context: Context, favoritesJson: String) {
            context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
                .edit()
                .putString(PREF_KEY, favoritesJson)
                .apply()
        }

        fun loadFavorites(context: Context): List<Favorite> {
            val raw = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
                .getString(PREF_KEY, "[]") ?: "[]"
            val list = mutableListOf<Favorite>()
            try {
                val array = JSONArray(raw)
                for (i in 0 until minOf(array.length(), 3)) {
                    val obj = array.getJSONObject(i)
                    val id = obj.optString("id", "")
                    val title = obj.optString("title", "")
                    if (id.isNotEmpty() && title.isNotEmpty()) {
                        list.add(Favorite(id, title))
                    }
                }
            } catch (_: Exception) {
                // ignore malformed JSON
            }
            return list
        }

        fun refreshAll(context: Context) {
            val manager = AppWidgetManager.getInstance(context)
            val ids = manager.getAppWidgetIds(
                ComponentName(context, VauletFavoritesWidget::class.java)
            )
            if (ids.isEmpty()) return
            val provider = VauletFavoritesWidget()
            provider.onUpdate(context, manager, ids)
        }

        fun updateAppWidget(
            context: Context,
            appWidgetManager: AppWidgetManager,
            appWidgetId: Int,
        ) {
            val favorites = loadFavorites(context)
            val views = RemoteViews(context.packageName, R.layout.widget_favorites)

            val rowIds = intArrayOf(R.id.widget_row_1, R.id.widget_row_2, R.id.widget_row_3)
            val titleIds = intArrayOf(R.id.widget_title_1, R.id.widget_title_2, R.id.widget_title_3)

            for (i in 0 until 3) {
                if (i < favorites.size) {
                    val fav = favorites[i]
                    views.setViewVisibility(rowIds[i], View.VISIBLE)
                    views.setTextViewText(titleIds[i], fav.title)
                    views.setOnClickPendingIntent(
                        rowIds[i],
                        openEntryPendingIntent(context, fav.id, appWidgetId * 10 + i)
                    )
                } else {
                    views.setViewVisibility(rowIds[i], View.GONE)
                    views.setOnClickPendingIntent(rowIds[i], null)
                }
            }

            views.setViewVisibility(
                R.id.widget_empty,
                if (favorites.isEmpty()) View.VISIBLE else View.GONE
            )
            // Tapping empty / header opens the app
            views.setOnClickPendingIntent(
                R.id.widget_root,
                openAppPendingIntent(context, appWidgetId)
            )

            appWidgetManager.updateAppWidget(appWidgetId, views)
        }

        private fun openEntryPendingIntent(
            context: Context,
            entryId: String,
            requestCode: Int,
        ): PendingIntent {
            val intent = Intent(context, MainActivity::class.java).apply {
                action = Intent.ACTION_VIEW
                flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP or
                    Intent.FLAG_ACTIVITY_SINGLE_TOP
                putExtra(MainActivity.EXTRA_VAULET_ACTION, MainActivity.ACTION_OPEN)
                putExtra(MainActivity.EXTRA_ENTRY_ID, entryId)
            }
            val flags = PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
            return PendingIntent.getActivity(context, requestCode, intent, flags)
        }

        private fun openAppPendingIntent(context: Context, appWidgetId: Int): PendingIntent {
            val intent = Intent(context, MainActivity::class.java).apply {
                action = Intent.ACTION_MAIN
                addCategory(Intent.CATEGORY_LAUNCHER)
                flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP or
                    Intent.FLAG_ACTIVITY_SINGLE_TOP
            }
            val flags = PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
            return PendingIntent.getActivity(context, appWidgetId + 1000, intent, flags)
        }
    }
}
