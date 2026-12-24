package com.h4636oh.vauleto

import android.app.Activity
import android.view.WindowManager
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/**
 * Present mode: full brightness and screen kept on while a document is
 * being shown to someone. Both are window attributes, so they only apply
 * while this activity is in front and end with it.
 */
object DisplayControl {
    private const val CHANNEL = "com.h4636oh.vauleto/display"

    fun register(messenger: BinaryMessenger, activity: Activity) {
        MethodChannel(messenger, CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "enterPresent" -> {
                    activity.runOnUiThread {
                        try {
                            val window = activity.window
                            val attrs = window.attributes
                            attrs.screenBrightness = WindowManager.LayoutParams.BRIGHTNESS_OVERRIDE_FULL
                            window.attributes = attrs
                            window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                            result.success(true)
                        } catch (e: Exception) {
                            result.error("DISPLAY_ERROR", e.message, null)
                        }
                    }
                }
                "exitPresent" -> {
                    activity.runOnUiThread {
                        try {
                            val window = activity.window
                            val attrs = window.attributes
                            attrs.screenBrightness = WindowManager.LayoutParams.BRIGHTNESS_OVERRIDE_NONE
                            window.attributes = attrs
                            window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                            result.success(true)
                        } catch (e: Exception) {
                            result.error("DISPLAY_ERROR", e.message, null)
                        }
                    }
                }
                else -> result.notImplemented()
            }
        }
    }
}
