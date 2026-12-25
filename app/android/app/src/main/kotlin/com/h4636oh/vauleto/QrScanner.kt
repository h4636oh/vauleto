package com.h4636oh.vauleto

import android.app.Activity
import com.google.android.gms.common.moduleinstall.InstallStatusListener
import com.google.android.gms.common.moduleinstall.ModuleInstall
import com.google.android.gms.common.moduleinstall.ModuleInstallRequest
import com.google.android.gms.common.moduleinstall.ModuleInstallStatusUpdate
import com.google.android.gms.common.moduleinstall.ModuleInstallStatusUpdate.InstallState
import com.google.mlkit.common.MlKitException
import com.google.mlkit.vision.barcode.common.Barcode
import com.google.mlkit.vision.codescanner.GmsBarcodeScannerOptions
import com.google.mlkit.vision.codescanner.GmsBarcodeScanning
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/**
 * Live QR scanning for Browser link pairing with the Google code scanner:
 * Play services shows its own viewfinder and decodes on the device, and only
 * the scanned text comes back, so the app needs no camera permission.
 *
 * Methods:
 * - isReady: whether the scanner module is on the phone.
 * - prepare: downloads the module; true once it is installed.
 * - scan: the QR's text, or null when the user backed out. Errors:
 *   UNAVAILABLE (module not ready / no Play services) or SCAN_FAILED.
 */
object QrScanner {
    private const val CHANNEL = "com.h4636oh.vauleto/qr_scan"

    fun register(messenger: BinaryMessenger, activity: Activity) {
        MethodChannel(messenger, CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "isReady" -> isReady(activity, result)
                "prepare" -> prepare(activity, result)
                "scan" -> scan(activity, result)
                else -> result.notImplemented()
            }
        }
    }

    private fun scanner(activity: Activity) = GmsBarcodeScanning.getClient(
        activity,
        GmsBarcodeScannerOptions.Builder()
            .setBarcodeFormats(Barcode.FORMAT_QR_CODE)
            .enableAutoZoom()
            .build(),
    )

    private fun isReady(activity: Activity, result: MethodChannel.Result) {
        try {
            ModuleInstall.getClient(activity)
                .areModulesAvailable(scanner(activity))
                .addOnSuccessListener { result.success(it.areModulesAvailable()) }
                .addOnFailureListener { result.success(false) }
        } catch (e: Exception) {
            result.success(false)
        }
    }

    private fun prepare(activity: Activity, result: MethodChannel.Result) {
        val client = try {
            ModuleInstall.getClient(activity)
        } catch (e: Exception) {
            result.success(false)
            return
        }
        var answered = false
        fun answer(ok: Boolean) {
            if (answered) return
            answered = true
            result.success(ok)
        }
        val listener = object : InstallStatusListener {
            override fun onInstallStatusUpdated(update: ModuleInstallStatusUpdate) {
                when (update.installState) {
                    InstallState.STATE_COMPLETED -> answer(true)
                    InstallState.STATE_FAILED, InstallState.STATE_CANCELED -> answer(false)
                    else -> return
                }
                client.unregisterListener(this)
            }
        }
        try {
            val request = ModuleInstallRequest.newBuilder()
                .addApi(scanner(activity))
                .setListener(listener)
                .build()
            client.installModules(request)
                .addOnSuccessListener {
                    if (it.areModulesAlreadyInstalled()) {
                        client.unregisterListener(listener)
                        answer(true)
                    }
                }
                .addOnFailureListener {
                    client.unregisterListener(listener)
                    answer(false)
                }
        } catch (e: Exception) {
            answer(false)
        }
    }

    private fun scan(activity: Activity, result: MethodChannel.Result) {
        try {
            scanner(activity).startScan()
                .addOnSuccessListener { result.success(it.rawValue ?: "") }
                .addOnCanceledListener { result.success(null) }
                .addOnFailureListener { e ->
                    val unavailable = e is MlKitException && e.errorCode == MlKitException.UNAVAILABLE
                    result.error(if (unavailable) "UNAVAILABLE" else "SCAN_FAILED", e.message, null)
                }
        } catch (e: Exception) {
            result.error("UNAVAILABLE", e.message, null)
        }
    }
}
