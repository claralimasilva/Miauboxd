package com.clara.miauboxd

import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.ComponentName
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import java.security.MessageDigest

/** Local search only; no credentials, extras, fallback, or write operation. */
internal object MiauyomiSearchHandoff {
    private const val PACKAGE = "app.clarals.mangaswipe"
    private const val ACTION = "app.clarals.mangaswipe.action.SEARCH_FROM_MIAUBOXD"
    private val publicId = Regex("(anilist|mal|kitsu):manga:[1-9][0-9]{0,8}")
    private val invalidTitle = Regex("[\\p{Cc}\\p{Zl}\\p{Zp}\\uFFFD]")

    internal fun requestUri(action: String?, kind: String?, value: String?): Uri? {
        if (action != "search" || value == null || kind == null) return null
        when (kind) {
            "title" -> {
                if (value.isBlank() || value != value.trim() || value.length > 200 ||
                    invalidTitle.containsMatchIn(value) ||
                    !validUtf16(value)) return null
            }
            "id" -> if (!publicId.matches(value)) return null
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
