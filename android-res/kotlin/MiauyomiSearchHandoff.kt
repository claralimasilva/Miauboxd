package com.clara.miauboxd

import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import java.security.MessageDigest
import java.util.concurrent.RejectedExecutionException
import java.util.concurrent.SynchronousQueue
import java.util.concurrent.ThreadPoolExecutor
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean

/** Local search and bounded presence only; no credentials or write operation. */
internal object MiauyomiSearchHandoff {
    private const val PACKAGE = "app.clarals.mangaswipe"
    private const val ACTION = "app.clarals.mangaswipe.action.SEARCH_FROM_MIAUBOXD"
    private val uuid = Regex("[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}")
    private val publicId = Regex("(anilist|mal|kitsu):manga:[1-9][0-9]{0,8}")
    private const val PRESENCE_AUTHORITY = "app.clarals.mangaswipe.miauboxd-presence.v1"
    private const val PRESENCE_UNAVAILABLE = "unavailable"
    // At most one Binder request may be in flight; a stalled provider cannot
    // create an unbounded queue or block the Flutter/main thread.
    private val presenceExecutor = ThreadPoolExecutor(
        1, 1, 0L, TimeUnit.MILLISECONDS, SynchronousQueue<Runnable>(),
        { task -> Thread(task, "miauyomi-presence").apply { isDaemon = true } },
    )
    private val invalidTitle = Regex("[\\p{Cc}\\p{Zl}\\p{Zp}\\uFFFD]")

    internal fun requestUri(action: String?, kind: String?, value: String?): Uri? {
        if (value == null || kind == null) return null
        if (action == "open_link") {
            if (kind != "open" || !uuid.matches(value)) return null
        } else if (action != "search" || kind == "open") {
            return null
        }
        when (kind) {
            "title" -> {
                if (value.isBlank() || value != value.trim() || value.length > 200 ||
                    invalidTitle.containsMatchIn(value) ||
                    !validUtf16(value)) return null
            }
            "id" -> if (!publicId.matches(value)) return null
            "open" -> if (!uuid.matches(value)) return null
            else -> return null
        }
        return Uri.Builder()
            .scheme("miauyomi")
            .authority("miauboxd")
            .appendPath("v1")
            .appendPath("search")
            .appendQueryParameter(kind, value)
            .build()
            .takeIf { it.toString().length <= 2048 }
    }

    private fun validUtf16(value: String): Boolean {
        var i = 0
        while (i < value.length) {
            val current = value[i++]
            if (Character.isHighSurrogate(current)) {
                if (i >= value.length || !Character.isLowSurrogate(value[i++])) return false
            } else if (Character.isLowSurrogate(current)) {
                return false
            }
        }
        return true
    }

    @Suppress("DEPRECATION")
    private fun receiverStatus(pm: PackageManager): String {
        val flags = if (Build.VERSION.SDK_INT >= 28) PackageManager.GET_SIGNING_CERTIFICATES
            else PackageManager.GET_SIGNATURES
        val info = try {
            pm.getPackageInfo(PACKAGE, flags)
        } catch (_: PackageManager.NameNotFoundException) {
            return "not_found"
        }
        val version = if (Build.VERSION.SDK_INT >= 28) info.longVersionCode
            else info.versionCode.toLong()
        val current = if (Build.VERSION.SDK_INT >= 28) info.signingInfo?.apkContentsSigners
            else info.signatures
        val fingerprints = current?.map { signer ->
            val digest = MessageDigest.getInstance("SHA-256").digest(signer.toByteArray())
            digest.joinToString("") { "%02x".format(it.toInt() and 0xff) }
        }?.toTypedArray()
        // Do not offer the official-update button for an untrusted signer,
        // including a malicious package that claims an old version.
        return MiauyomiReceiverTrust.status(version, fingerprints)
    }

    @Suppress("DEPRECATION")
    private fun verifiedPresenceProvider(pm: PackageManager): ComponentName? {
        if (receiverStatus(pm) != "trusted") return null
        val target = pm.resolveContentProvider(PRESENCE_AUTHORITY, 0) ?: return null
        if (target.packageName != PACKAGE || target.authority != PRESENCE_AUTHORITY ||
            !target.exported || !target.enabled || !target.applicationInfo.enabled ||
            target.name.isNullOrBlank()) return null
        return ComponentName(target.packageName, target.name)
    }

    @Suppress("DEPRECATION")
    private fun readPresence(context: Context, kind: String, value: String): String {
        return try {
            val pm = context.packageManager
            val trusted = verifiedPresenceProvider(pm) ?: return PRESENCE_UNAVAILABLE
            val uri = Uri.Builder().scheme("content").authority(PRESENCE_AUTHORITY).build()
            val client = context.contentResolver.acquireUnstableContentProviderClient(uri)
                ?: return PRESENCE_UNAVAILABLE
            try {
                // Bind once to the verified authority and revalidate after
                // acquisition and response. Never send the title to a fallback.
                if (verifiedPresenceProvider(pm) != trusted) return PRESENCE_UNAVAILABLE
                val response = client.call("presence", null, Bundle().apply {
                    putString("kind", kind)
                    putString("value", value)
                }) ?: return PRESENCE_UNAVAILABLE
                if (verifiedPresenceProvider(pm) != trusted ||
                    response.keySet() != setOf("result")) return PRESENCE_UNAVAILABLE
                val state = response.getString("result") ?: return PRESENCE_UNAVAILABLE
                when (state) {
                    "unique", "absent_or_ambiguous", "unavailable" -> state
                    else -> PRESENCE_UNAVAILABLE
                }
            } finally {
                client.release()
            }
        } catch (_: Exception) {
            PRESENCE_UNAVAILABLE
        }
    }

    fun queryPresence(context: Context, kind: String?, value: String?, callback: (String) -> Unit) {
        if (kind == null || value == null || requestUri("search", kind, value) == null) {
            callback(PRESENCE_UNAVAILABLE)
            return
        }
        val appContext = context.applicationContext
        val main = Handler(Looper.getMainLooper())
        val finished = AtomicBoolean(false)
        val timeout = Runnable {
            if (finished.compareAndSet(false, true)) callback(PRESENCE_UNAVAILABLE)
        }
        main.postDelayed(timeout, 2500L)
        try {
            presenceExecutor.execute {
                val state = readPresence(appContext, kind, value)
                main.post {
                    if (finished.compareAndSet(false, true)) {
                        main.removeCallbacks(timeout)
                        callback(state)
                    }
                }
            }
        } catch (_: RejectedExecutionException) {
            main.removeCallbacks(timeout)
            if (finished.compareAndSet(false, true)) callback(PRESENCE_UNAVAILABLE)
        }
    }

    /** Only ask the verified provider for a one-use local capability. The caller
     * rechecks its current entry/account before separately dispatching it. */
    private fun readLinkedOpen(context: Context, link: String): Map<String, String> {
        val unavailable = mapOf("result" to "unavailable")
        return try {
            val pm = context.packageManager
            val trusted = verifiedPresenceProvider(pm) ?: return unavailable
            val uri = Uri.Builder().scheme("content").authority(PRESENCE_AUTHORITY).build()
            val client = context.contentResolver.acquireUnstableContentProviderClient(uri) ?: return unavailable
            try {
                if (verifiedPresenceProvider(pm) != trusted) return unavailable
                val response = client.call("prepare_link_open", null, Bundle().apply {
                    putString("link", link)
                }) ?: return unavailable
                if (verifiedPresenceProvider(pm) != trusted) return unavailable
                val state = response.getString("result")
                when {
                    state == "ready" && response.keySet() == setOf("result", "token") -> {
                        val token = response.getString("token")?.takeIf(uuid::matches) ?: return unavailable
                        mapOf("result" to "ready", "token" to token)
                    }
                    state == "absent_or_ambiguous" && response.keySet() == setOf("result") ->
                        mapOf("result" to state)
                    else -> unavailable
                }
            } finally {
                client.release()
            }
        } catch (_: Exception) {
            unavailable
        }
    }

    fun queryLinkedOpen(context: Context, link: String?, callback: (Map<String, String>) -> Unit) {
        val unavailable = mapOf("result" to "unavailable")
        if (link == null || !uuid.matches(link)) {
            callback(unavailable)
            return
        }
        val appContext = context.applicationContext
        val main = Handler(Looper.getMainLooper())
        val finished = AtomicBoolean(false)
        val timeout = Runnable {
            if (finished.compareAndSet(false, true)) callback(unavailable)
        }
        main.postDelayed(timeout, 2500L)
        try {
            presenceExecutor.execute {
                val state = readLinkedOpen(appContext, link)
                main.post {
                    if (finished.compareAndSet(false, true)) {
                        main.removeCallbacks(timeout)
                        callback(state)
                    }
                }
            }
        } catch (_: RejectedExecutionException) {
            main.removeCallbacks(timeout)
            if (finished.compareAndSet(false, true)) callback(unavailable)
        }
    }

    // Keep this request in Miauyomi's task. Without NEW_TASK Android adds the
    // receiver to Boxd's stack and its MainActivity rejects !isTaskRoot.
    // SINGLE_TOP reuses only a top receiver; do not clear or reorder a live
    // reader stack. Dispatch acceptance is still not proof of query delivery.
    internal fun requestIntent(action: String?, kind: String?, value: String?): Intent? {
        val uri = requestUri(action, kind, value) ?: return null
        return Intent(ACTION, uri).setPackage(PACKAGE)
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP)
    }

    @Suppress("DEPRECATION")
    fun dispatch(activity: Activity, action: String?, kind: String?, value: String?): String {
        val intent = requestIntent(action, kind, value) ?: return "invalid_request"
        return try {
            val pm = activity.packageManager
            val status = receiverStatus(pm)
            if (status != "trusted") return status
            val target = pm.resolveActivity(intent, PackageManager.MATCH_DEFAULT_ONLY)
                ?.activityInfo ?: return "route_unavailable"
            if (target.packageName != PACKAGE || !target.exported || !target.enabled ||
                !target.applicationInfo.enabled || target.name.isNullOrBlank()) return "route_unavailable"

            // Use the exact resolved component after verifying the official
            // package and filter; never resolve another app or the browser.
            val currentStatus = receiverStatus(pm)
            if (currentStatus != "trusted") return currentStatus
            intent.component = ComponentName(target.packageName, target.name)
            activity.startActivity(intent)
            "dispatched"
        } catch (_: ActivityNotFoundException) {
            "route_unavailable"
        } catch (_: SecurityException) {
            "launch_failed"
        } catch (_: RuntimeException) {
            "launch_failed"
        }
    }
}
