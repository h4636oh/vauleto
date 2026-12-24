package com.h4636oh.vauleto

import android.content.Context
import android.content.SharedPreferences

/** The app's shared settings file, moved once from its old "KeyVaultPrefs" name. */
object AppPrefs {
    private const val NAME = "VauletoPrefs"
    private const val LEGACY_NAME = "KeyVaultPrefs"

    @Volatile private var migrated = false

    fun get(context: Context): SharedPreferences {
        val prefs = context.getSharedPreferences(NAME, Context.MODE_PRIVATE)
        if (!migrated) {
            synchronized(this) {
                if (!migrated) {
                    migrate(context, prefs)
                    migrated = true
                }
            }
        }
        return prefs
    }

    private fun migrate(context: Context, target: SharedPreferences) {
        val legacy = context.getSharedPreferences(LEGACY_NAME, Context.MODE_PRIVATE)
        val old = legacy.all
        if (old.isEmpty()) return
        val edit = target.edit()
        for ((key, value) in old) {
            if (target.contains(key)) continue
            when (value) {
                is String -> edit.putString(key, value)
                is Boolean -> edit.putBoolean(key, value)
                is Int -> edit.putInt(key, value)
                is Long -> edit.putLong(key, value)
                is Float -> edit.putFloat(key, value)
                is Set<*> -> edit.putStringSet(key, value.filterIsInstance<String>().toSet())
            }
        }
        edit.commit()
        legacy.edit().clear().commit()
        context.deleteSharedPreferences(LEGACY_NAME)
    }
}
