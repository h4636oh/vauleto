package com.h4636oh.vauleto

import android.app.KeyguardManager
import android.content.Context
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.provider.Settings
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyInfo
import android.security.keystore.KeyPermanentlyInvalidatedException
import android.security.keystore.KeyProperties
import android.security.keystore.UserNotAuthenticatedException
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
 * Android Keystore keys per browser (StrongBox when the phone has it, else
 * the TEE; none needs user authentication, so they work while the vault and
 * the phone are locked, and none can be exported):
 * - "pin" (vauleto_link_pin_v2_<id>_<gen>): HMAC-SHA256 the PIN must go
 *   through. On Android 12+ it is created with a use limit
 *   (setMaxUsageCount): Keystore (outside this app's reach) refuses it, and
 *   deletes it, once the limit is used up, so restoring old app files can
 *   not buy more PIN guesses. Dart re-creates it under a new generation
 *   (fresh limit) after each right PIN and deletes the old one.
 * - "aux" (vauleto_link_aux_v2_<id>): HMAC-SHA256 without a use limit for the
 *   record MAC and the "remember on this browser" tickets (256-bit random,
 *   nothing to guess).
 * - "legacy" (vauleto_link_escrow_v1_<id>): the single key of records made
 *   before; replaced at the next right PIN.
 * - a guard (vauleto_link_guard_v2_<id>): an AES key bound to the screen
 *   lock. Android invalidates it when the screen lock is removed or reset;
 *   every use then deletes that browser's copy. Without any secure screen
 *   lock all copies are deleted.
 *
 * Records (built and MAC'd in Dart) are stored AES-GCM-sealed under another
 * Keystore key. Their expiry is kept next to them in clear so that
 * [LinkEscrowWorker] can delete expired records (and keys) even if the app
 * never runs again; Dart checks the sealed expiry, against a clock that can
 * not be set back (uptime + boot count), on every use.
 */
object LinkEscrowStore {
    private const val CHANNEL = "com.h4636oh.vauleto/link_escrow"
    private const val PREFS = "VauletoLinkEscrow"
    private const val META_PREFS = "VauletoLinkEscrowMeta"
    private const val RECORD_KEY_ALIAS = "vauleto_link_records_v1"
    private const val LEGACY_PREFIX = "vauleto_link_escrow_v1_"
    private const val PIN_PREFIX = "vauleto_link_pin_v2_"
    private const val AUX_PREFIX = "vauleto_link_aux_v2_"
    private const val GUARD_PREFIX = "vauleto_link_guard_v2_"
    private const val WORK = "vauleto_link_escrow_cleanup"
    private const val GCM_TAG_BITS = 128
    private val ID = Regex("^[a-f0-9]{8,64}$")
    private val META = Regex("^[a-z0-9_]{1,80}$")

    /** Keystore work can take a while (StrongBox): off the main thread, in order. */
    private val executor = Executors.newSingleThreadExecutor()

    private class Gone(message: String) : Exception(message)

    fun register(messenger: BinaryMessenger, context: Context) {
        val app = context.applicationContext
        val main = Handler(Looper.getMainLooper())
        val noId = setOf("all", "deleteAll", "uptime", "getMeta", "putMeta")
        MethodChannel(messenger, CHANNEL).setMethodCallHandler { call, result ->
            val id = call.argument<String>("id")
            if (call.method !in noId && (id == null || !ID.matches(id))) {
                result.error("bad_args", "bad id", null)
                return@setMethodCallHandler
            }
            executor.execute {
                val reply: Result<Any?> = runCatching {
                    when (call.method) {
                        "hmac" -> {
                            val data = call.argument<ByteArray>("data") ?: throw IllegalArgumentException("data")
                            val create = call.argument<Boolean>("create") ?: false
                            val kind = call.argument<String>("key") ?: "legacy"
                            val gen = (call.argument<Any>("gen") as? Number)?.toInt() ?: 0
                            val maxUses = (call.argument<Any>("maxUses") as? Number)?.toInt()
                            checkGuard(app, id!!)
                            val alias = aliasOf(id, kind, gen)
                            val key = hmacKey(alias, create, if (kind == "pin") maxUses else null)
                                ?: throw Gone("key is gone")
                            try {
                                Mac.getInstance("HmacSHA256").run {
                                    init(key)
                                    doFinal(data)
                                }
                            } catch (e: Exception) {
                                // A PIN key whose use limit is spent is refused
                                // (and deleted) by Keystore: the copy is gone.
                                val info = keyInfo(alias)
                                if (info["exists"] != true || info["remaining"] == 0) throw Gone("key used up")
                                throw e
                            }
                        }
                        "keyInfo" -> keyInfo(aliasOf(id!!, "pin", (call.argument<Any>("gen") as? Number)?.toInt() ?: 0))
                        "guard" -> createGuard(id!!)
                        "prune" -> {
                            prune(id!!, (call.argument<Any>("keep") as? Number)?.toInt() ?: 0)
                            null
                        }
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
                            deleteAll(app)
                            null
                        }
                        "uptime" -> uptime(app)
                        "getMeta" -> getMeta(app, metaKey(call.argument<String>("key")))
                        "putMeta" -> {
                            putMeta(app, metaKey(call.argument<String>("key")), call.argument<String>("data"))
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
                                is Gone -> result.error("gone", it.message, null)
                                else -> result.error("escrow_failed", "${it.javaClass.simpleName}: ${it.message}", null)
                            }
                        },
                    )
                }
            }
        }
    }

    private fun aliasOf(id: String, kind: String, gen: Int): String = when (kind) {
        "pin" -> if (gen <= 0) LEGACY_PREFIX + id else "$PIN_PREFIX${id}_$gen"
        "aux" -> AUX_PREFIX + id
        "legacy" -> LEGACY_PREFIX + id
        else -> throw IllegalArgumentException("key")
    }

    /** The browser id an alias of ours belongs to, or null. */
    private fun idOfAlias(a: String): String? = when {
        a.startsWith(LEGACY_PREFIX) -> a.removePrefix(LEGACY_PREFIX)
        a.startsWith(AUX_PREFIX) -> a.removePrefix(AUX_PREFIX)
        a.startsWith(GUARD_PREFIX) -> a.removePrefix(GUARD_PREFIX)
        a.startsWith(PIN_PREFIX) -> a.removePrefix(PIN_PREFIX).substringBeforeLast('_')
        else -> null
    }

    private fun prefs(context: Context) = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
    private fun metaPrefs(context: Context) = context.getSharedPreferences(META_PREFS, Context.MODE_PRIVATE)
    private fun keyStore() = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }

    private fun hmacKey(alias: String, create: Boolean, maxUses: Int?): SecretKey? {
        val ks = keyStore()
        (ks.getKey(alias, null) as? SecretKey)?.let { return it }
        if (!create) return null
        fun generate(strongBox: Boolean, limit: Int?): SecretKey {
            val spec = KeyGenParameterSpec.Builder(alias, KeyProperties.PURPOSE_SIGN)
                // Usable while the vault and the phone are locked: that is the
                // point. The PIN (Argon2id in Dart) is the user factor.
                .setUserAuthenticationRequired(false)
                .apply {
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                        setUnlockedDeviceRequired(false)
                        if (strongBox) setIsStrongBoxBacked(true)
                    }
                    if (limit != null && Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) setMaxUsageCount(limit)
                }
                .build()
            return KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_HMAC_SHA256, "AndroidKeyStore")
                .apply { init(spec) }
                .generateKey()
        }
        // Best first: StrongBox with the use limit, then the TEE with it,
        // then (a vendor that refuses the limit) the TEE without it; Dart
        // reads back what it got (keyInfo) and reports it.
        val tries = buildList {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) add(true to maxUses)
            add(false to maxUses)
            if (maxUses != null) add(false to null)
        }
        var last: Exception? = null
        for ((strongBox, limit) in tries) {
            try {
                return generate(strongBox, limit)
            } catch (e: Exception) {
                // StrongBoxUnavailableException, or a vendor ProviderException.
                last = e
                try { ks.deleteEntry(alias) } catch (_: Exception) {}
            }
        }
        throw last ?: IllegalStateException("no key")
    }

    /**
     * Where a PIN key lives ("strongbox", "tee", "software") and its use
     * limit: "remaining" uses left (-1: no limit; absent: Android 11 or older,
     * no limit possible).
     */
    private fun keyInfo(alias: String): Map<String, Any?> {
        val key = keyStore().getKey(alias, null) as? SecretKey ?: return mapOf("exists" to false)
        val info = SecretKeyFactory.getInstance(key.algorithm, "AndroidKeyStore")
            .getKeySpec(key, KeyInfo::class.java) as KeyInfo
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            val level = when (info.securityLevel) {
                KeyProperties.SECURITY_LEVEL_STRONGBOX -> "strongbox"
                KeyProperties.SECURITY_LEVEL_TRUSTED_ENVIRONMENT -> "tee"
                KeyProperties.SECURITY_LEVEL_UNKNOWN_SECURE -> "tee"
                else -> "software"
            }
            return mapOf("exists" to true, "level" to level, "remaining" to info.remainingUsageCount)
        }
        @Suppress("DEPRECATION")
        return mapOf("exists" to true, "level" to if (info.isInsideSecureHardware) "tee" else "software")
    }

    // -------------------------------------------------------------- guard --

    private fun deviceSecure(context: Context): Boolean =
        (context.getSystemService(Context.KEYGUARD_SERVICE) as? KeyguardManager)?.isDeviceSecure ?: true

    /**
     * A key Android invalidates when the screen lock is removed or reset.
     * "ok", or "unavailable" (then only the no-screen-lock check applies).
     */
    private fun createGuard(id: String): String = try {
        val alias = GUARD_PREFIX + id
        keyStore().run { if (containsAlias(alias)) deleteEntry(alias) }
        KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore").apply {
            init(
                KeyGenParameterSpec.Builder(alias, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
                    .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                    .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                    .setKeySize(256)
                    .setUserAuthenticationRequired(true)
                    .setInvalidatedByBiometricEnrollment(false)
                    .apply {
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                            setUserAuthenticationParameters(10, KeyProperties.AUTH_BIOMETRIC_STRONG or KeyProperties.AUTH_DEVICE_CREDENTIAL)
                        } else {
                            @Suppress("DEPRECATION")
                            setUserAuthenticationValidityDurationSeconds(10)
                        }
                    }
                    .build()
            )
        }.generateKey()
        "ok"
    } catch (_: Exception) {
        "unavailable"
    }

    /** False when [id]'s guard key was invalidated (screen lock removed or reset). */
    private fun guardValid(id: String): Boolean {
        val key = try {
            keyStore().getKey(GUARD_PREFIX + id, null) as? SecretKey
        } catch (_: Exception) {
            null
        } ?: return true // none (older record, or not supported)
        return try {
            Cipher.getInstance("AES/GCM/NoPadding").init(Cipher.ENCRYPT_MODE, key)
            true
        } catch (_: KeyPermanentlyInvalidatedException) {
            false
        } catch (_: UserNotAuthenticatedException) {
            true // alive: it just wants the owner, as expected
        } catch (_: Exception) {
            true
        }
    }

    /** Deletes the copy (or all copies) when the screen lock went away. */
    private fun checkGuard(context: Context, id: String) {
        if (!deviceSecure(context)) {
            deleteAll(context)
            throw Gone("no screen lock")
        }
        if (!guardValid(id)) {
            delete(context, id)
            schedule(context)
            throw Gone("screen lock changed")
        }
    }

    // ------------------------------------------------------------- uptime --

    /** Time since boot (counts deep sleep; can't be set) and the boot count. */
    private fun uptime(context: Context): Map<String, Any?> = mapOf(
        "elapsed" to SystemClock.elapsedRealtime(),
        "boot" to try {
            Settings.Global.getInt(context.contentResolver, Settings.Global.BOOT_COUNT)
        } catch (_: Exception) {
            null
        },
    )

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

    private fun seal(aad: String, plain: String): String {
        val c = Cipher.getInstance("AES/GCM/NoPadding")
        c.init(Cipher.ENCRYPT_MODE, recordKey())
        c.updateAAD(aad.toByteArray(Charsets.UTF_8)) // a record cannot be moved to another browser
        return Base64.encodeToString(c.iv + c.doFinal(plain.toByteArray(Charsets.UTF_8)), Base64.NO_WRAP)
    }

    private fun open(aad: String, sealed: String): String? = try {
        val b = Base64.decode(sealed, Base64.NO_WRAP)
        val c = Cipher.getInstance("AES/GCM/NoPadding")
        c.init(Cipher.DECRYPT_MODE, recordKey(), GCMParameterSpec(GCM_TAG_BITS, b, 0, 12))
        c.updateAAD(aad.toByteArray(Charsets.UTF_8))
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

    private fun metaKey(k: String?): String = k?.takeIf { META.matches(it) } ?: throw IllegalArgumentException("key")

    /** Small sealed values Dart keeps apart from the records (clock, high-water marks). */
    private fun getMeta(context: Context, key: String): String? =
        metaPrefs(context).getString(key, null)?.let { open("meta:$key", it) }

    private fun putMeta(context: Context, key: String, data: String?) {
        metaPrefs(context).edit().apply {
            if (data == null) remove(key) else putString(key, seal("meta:$key", data))
        }.commit()
    }

    /** Deletes every PIN key of [id] but generation [keep] (and the legacy key unless [keep] is 0). */
    private fun prune(id: String, keep: Int) {
        try {
            val ks = keyStore()
            for (a in ks.aliases().toList()) {
                if (idOfAlias(a) != id) continue
                val stale = (a.startsWith(PIN_PREFIX) && a != "$PIN_PREFIX${id}_$keep") ||
                    (a.startsWith(LEGACY_PREFIX) && keep > 0)
                if (stale) ks.deleteEntry(a)
            }
        } catch (_: Exception) {
        }
    }

    /** Deletes the record and all its Keystore keys: the copy can never be opened again. */
    fun delete(context: Context, id: String) {
        try {
            val ks = keyStore()
            for (a in ks.aliases().toList()) if (idOfAlias(a) == id) ks.deleteEntry(a)
        } catch (_: Exception) {
        }
        prefs(context).edit().remove("r_$id").remove("e_$id").commit()
        metaPrefs(context).edit().remove("hi_$id").commit()
    }

    private fun deleteAll(context: Context) {
        for (k in all(context).keys) delete(context, k)
        cleanup(context)
        schedule(context)
    }

    /** Deletes expired records (and their keys); returns how many. */
    fun cleanup(context: Context): Int {
        val now = System.currentTimeMillis()
        val p = prefs(context)
        var n = 0
        val secure = deviceSecure(context)
        for ((k, v) in p.all) {
            if (!k.startsWith("r_")) continue
            val id = k.substring(2)
            val exp = p.all["e_$id"] as? Long
            if (!secure || (exp != null && exp <= now) || !guardValid(id)) {
                delete(context, id)
                n++
            }
        }
        // Keys whose record is gone (e.g. an interrupted delete).
        try {
            val ks = keyStore()
            for (a in ks.aliases().toList()) {
                val id = idOfAlias(a) ?: continue
                if (!p.contains("r_$id")) ks.deleteEntry(a)
            }
        } catch (_: Exception) {
        }
        return n
    }

    /** Runs [LinkEscrowWorker] at the next expiry (or cancels it when none expires). */
    fun schedule(context: Context) {
        val now = System.currentTimeMillis()
        val p = prefs(context).all
        val next = p.filter { it.key.startsWith("e_") }.values.mapNotNull { it as? Long }.minOrNull()
        val wm = WorkManager.getInstance(context)
        if (next == null && p.keys.none { it.startsWith("r_") }) {
            wm.cancelUniqueWork(WORK)
            return
        }
        // At the next expiry; at least daily while any copy exists, so a
        // removed screen lock is noticed even if the app never runs.
        val delay = ((next ?: Long.MAX_VALUE) - now).coerceIn(0, TimeUnit.DAYS.toMillis(1))
        wm.enqueueUniqueWork(
            WORK,
            ExistingWorkPolicy.REPLACE,
            OneTimeWorkRequestBuilder<LinkEscrowWorker>()
                .setInitialDelay(delay + 1000, TimeUnit.MILLISECONDS)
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
