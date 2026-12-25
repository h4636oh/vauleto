package com.h4636oh.vauleto

import android.content.Context
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyInfo
import android.security.keystore.KeyProperties
import android.util.Base64
import androidx.work.ExistingWorkPolicy
import androidx.work.OneTimeWorkRequestBuilder
import androidx.work.WorkManager
import androidx.work.Worker
import androidx.work.WorkerParameters
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.security.KeyStore
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.Mac
import javax.crypto.SecretKey
import javax.crypto.SecretKeyFactory
import javax.crypto.spec.GCMParameterSpec

/**
 * Browser link "Use while locked" (lib/link/link_escrow.dart): the hardware
 * half of each browser's escrowed copy of the database key.
 *
 * - One HMAC-SHA256 Android Keystore key per browser ("vauleto_link_escrow_v1_<id>"),
 *   StrongBox when the phone has it, else the TEE. It needs no user
 *   authentication (so it works while the vault is locked) but can never be
 *   exported: the PIN-derived value must go through this phone's secure
 *   hardware to open the copy, so a copy of the app's storage cannot be
 *   brute-forced elsewhere. Deleting the key destroys the copy for good.
 * - The per-browser records (salt, wrapped copy, failed-attempt counter,
 *   tickets; built in Dart) are stored AES-GCM-sealed under another Keystore
 *   key, so they cannot be read or edited (e.g. to reset the counter)
 *   without this phone's keystore. Dart additionally MACs each record with
 *   the browser's HMAC key.
 * - The expiry time of each record is kept next to it in clear so that
 *   [LinkEscrowWorker] can delete expired records (and their keys) even if
 *   the app never runs again. Dart checks the sealed expiry on every use.
 */
object LinkEscrowStore {
    private const val CHANNEL = "com.h4636oh.vauleto/link_escrow"
    private const val PREFS = "VauletoLinkEscrow"
    private const val RECORD_KEY_ALIAS = "vauleto_link_records_v1"
    private const val ALIAS_PREFIX = "vauleto_link_escrow_v1_"
    private const val WORK = "vauleto_link_escrow_cleanup"
    private const val GCM_TAG_BITS = 128
    private val ID = Regex("^[a-f0-9]{8,64}$")

    /** Keystore work can take a while (StrongBox): off the main thread, in order. */
    private val executor = Executors.newSingleThreadExecutor()

    fun register(messenger: BinaryMessenger, context: Context) {
        val app = context.applicationContext
        val main = Handler(Looper.getMainLooper())
        MethodChannel(messenger, CHANNEL).setMethodCallHandler { call, result ->
            val id = call.argument<String>("id")
            if (call.method != "all" && call.method != "deleteAll" && (id == null || !ID.matches(id))) {
                result.error("bad_args", "bad id", null)
                return@setMethodCallHandler
            }
            executor.execute {
                val reply: Result<Any?> = runCatching {
                    when (call.method) {
                        "hmac" -> {
                            val data = call.argument<ByteArray>("data") ?: throw IllegalArgumentException("data")
                            val create = call.argument<Boolean>("create") ?: false
                            val key = hmacKey(id!!, create) ?: throw NoSuchElementException("key is gone")
                            Mac.getInstance("HmacSHA256").run {
                                init(key)
                                doFinal(data)
                            }
                        }
                        "keyInfo" -> keyInfo(id!!)
                        "put" -> {
                            val data = call.argument<String>("data") ?: throw IllegalArgumentException("data")
                            val expiresAt = (call.argument<Any>("expiresAt") as? Number)?.toLong()
                            put(app, id!!, data, expiresAt)
                            schedule(app)
                            null
                        }
                        "get" -> get(app, id!!)
                        "all" -> all(app)
                        "delete" -> {
                            delete(app, id!!)
                            schedule(app)
                            null
                        }
                        "deleteAll" -> {
                            for (k in all(app).keys) delete(app, k)
                            schedule(app)
                            null
                        }
                        else -> throw UnsupportedOperationException(call.method)
                    }
                }
                main.post {
                    reply.fold(
                        onSuccess = { result.success(it) },
                        onFailure = {
                            when (it) {
                                is UnsupportedOperationException -> result.notImplemented()
                                is NoSuchElementException -> result.error("gone", it.message, null)
                                else -> result.error("escrow_failed", "${it.javaClass.simpleName}: ${it.message}", null)
                            }
                        },
                    )
                }
            }
        }
    }

    private fun alias(id: String) = ALIAS_PREFIX + id
    private fun prefs(context: Context) = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
    private fun keyStore() = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }

    private fun hmacKey(id: String, create: Boolean): SecretKey? {
        val ks = keyStore()
        (ks.getKey(alias(id), null) as? SecretKey)?.let { return it }
        if (!create) return null
        fun generate(strongBox: Boolean): SecretKey {
            val spec = KeyGenParameterSpec.Builder(alias(id), KeyProperties.PURPOSE_SIGN)
                // Usable while the vault and the phone are locked: that is the
                // point. The PIN (Argon2id in Dart) is the user factor.
                .setUserAuthenticationRequired(false)
                .apply {
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                        setUnlockedDeviceRequired(false)
                        if (strongBox) setIsStrongBoxBacked(true)
                    }
                }
                .build()
            return KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_HMAC_SHA256, "AndroidKeyStore")
                .apply { init(spec) }
                .generateKey()
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            try {
                return generate(strongBox = true)
            } catch (_: Exception) {
                // No StrongBox (StrongBoxUnavailableException, or a vendor
                // ProviderException): fall back to the TEE.
                try { ks.deleteEntry(alias(id)) } catch (_: Exception) {}
            }
        }
        return generate(strongBox = false)
    }

    /** Where the browser's key lives: "strongbox", "tee" or "software". */
    private fun keyInfo(id: String): Map<String, Any?> {
        val key = keyStore().getKey(alias(id), null) as? SecretKey ?: return mapOf("exists" to false)
        val info = SecretKeyFactory.getInstance(key.algorithm, "AndroidKeyStore")
            .getKeySpec(key, KeyInfo::class.java) as KeyInfo
        val level = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            when (info.securityLevel) {
                KeyProperties.SECURITY_LEVEL_STRONGBOX -> "strongbox"
                KeyProperties.SECURITY_LEVEL_TRUSTED_ENVIRONMENT -> "tee"
                KeyProperties.SECURITY_LEVEL_UNKNOWN_SECURE -> "tee"
                else -> "software"
            }
        } else {
            @Suppress("DEPRECATION")
            if (info.isInsideSecureHardware) "tee" else "software"
        }
        return mapOf("exists" to true, "level" to level)
    }

    // ------------------------------------------------------------ records --

    private fun recordKey(): SecretKey {
        val ks = keyStore()
        (ks.getKey(RECORD_KEY_ALIAS, null) as? SecretKey)?.let { return it }
        return KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore").apply {
            init(
                KeyGenParameterSpec.Builder(RECORD_KEY_ALIAS, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
                    .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                    .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                    .setKeySize(256)
                    .setUserAuthenticationRequired(false)
                    .build()
            )
        }.generateKey()
    }

    private fun seal(id: String, plain: String): String {
        val c = Cipher.getInstance("AES/GCM/NoPadding")
        c.init(Cipher.ENCRYPT_MODE, recordKey())
        c.updateAAD(id.toByteArray(Charsets.UTF_8)) // a record cannot be moved to another browser
        return Base64.encodeToString(c.iv + c.doFinal(plain.toByteArray(Charsets.UTF_8)), Base64.NO_WRAP)
    }

    private fun open(id: String, sealed: String): String? = try {
        val b = Base64.decode(sealed, Base64.NO_WRAP)
        val c = Cipher.getInstance("AES/GCM/NoPadding")
        c.init(Cipher.DECRYPT_MODE, recordKey(), GCMParameterSpec(GCM_TAG_BITS, b, 0, 12))
        c.updateAAD(id.toByteArray(Charsets.UTF_8))
        String(c.doFinal(b, 12, b.size - 12), Charsets.UTF_8)
    } catch (_: Exception) {
        null
    }

    private fun put(context: Context, id: String, data: String, expiresAt: Long?) {
        prefs(context).edit().apply {
            putString("r_$id", seal(id, data))
            if (expiresAt != null) putLong("e_$id", expiresAt) else remove("e_$id")
        }.commit()
    }

    /** The record, or null (none, or it does not open: treated as gone by Dart). */
    private fun get(context: Context, id: String): String? =
        prefs(context).getString("r_$id", null)?.let { open(id, it) }

    private fun all(context: Context): Map<String, String?> {
        val p = prefs(context)
        return p.all.keys.filter { it.startsWith("r_") }.map { it.substring(2) }.filter { ID.matches(it) }
            .associateWith { get(context, it) }
    }

    /** Deletes the record and its Keystore key: the copy can never be opened again. */
    fun delete(context: Context, id: String) {
        try {
            keyStore().run { if (containsAlias(alias(id))) deleteEntry(alias(id)) }
        } catch (_: Exception) {
        }
        prefs(context).edit().remove("r_$id").remove("e_$id").commit()
    }

    /** Deletes expired records (and their keys); returns how many. */
    fun cleanup(context: Context): Int {
        val now = System.currentTimeMillis()
        val p = prefs(context)
        var n = 0
        for ((k, v) in p.all) {
            if (k.startsWith("e_") && v is Long && v <= now) {
                delete(context, k.substring(2))
                n++
            }
        }
        // Keys whose record is gone (e.g. an interrupted delete).
        try {
            val ks = keyStore()
            for (a in ks.aliases().toList()) {
                if (a.startsWith(ALIAS_PREFIX) && !p.contains("r_" + a.removePrefix(ALIAS_PREFIX))) ks.deleteEntry(a)
            }
        } catch (_: Exception) {
        }
        return n
    }

    /** Runs [LinkEscrowWorker] at the next expiry (or cancels it when none expires). */
    fun schedule(context: Context) {
        val now = System.currentTimeMillis()
        val next = prefs(context).all.filter { it.key.startsWith("e_") }.values.mapNotNull { it as? Long }.minOrNull()
        val wm = WorkManager.getInstance(context)
        if (next == null) {
            wm.cancelUniqueWork(WORK)
            return
        }
        wm.enqueueUniqueWork(
            WORK,
            ExistingWorkPolicy.REPLACE,
            OneTimeWorkRequestBuilder<LinkEscrowWorker>()
                .setInitialDelay((next - now).coerceAtLeast(0) + 1000, TimeUnit.MILLISECONDS)
                .build(),
        )
    }
}

/** Deletes expired "Use while locked" copies even when the app is not running. */
class LinkEscrowWorker(context: Context, params: WorkerParameters) : Worker(context, params) {
    override fun doWork(): Result {
        LinkEscrowStore.cleanup(applicationContext)
        LinkEscrowStore.schedule(applicationContext)
        return Result.success()
    }
}
