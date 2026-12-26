package com.clara.miauboxd

import android.app.Activity
import android.content.ActivityNotFoundException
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
    private fun trustedReceiver(pm: PackageManager): Boolean {
        val flags = if (Build.VERSION.SDK_INT >= 28) PackageManager.GET_SIGNING_CERTIFICATES
            else PackageManager.GET_SIGNATURES
        val info = try {
            pm.getPackageInfo(PACKAGE, flags)
        } catch (_: PackageManager.NameNotFoundException) {
            return false
        }
        val version = if (Build.VERSION.SDK_INT >= 28) info.longVersionCode
            else info.versionCode.toLong()
        val current = if (Build.VERSION.SDK_INT >= 28) info.signingInfo?.apkContentsSigners
            else info.signatures
        val fingerprints = current?.map { signer ->
            val digest = MessageDigest.getInstance("SHA-256").digest(signer.toByteArray())
            digest.joinToString("") { "%02x".format(it.toInt() and 0xff) }
        }?.toTypedArray()
        return MiauyomiReceiverTrust.accepts(version, fingerprints)
    }

    @Suppress("DEPRECATION")
    fun dispatch(activity: Activity, action: String?, kind: String?, value: String?): Boolean {
        val uri = requestUri(action, kind, value) ?: return false
        val intent = Intent(ACTION, uri).setPackage(PACKAGE)
        return try {
            val pm = activity.packageManager
            if (!trustedReceiver(pm)) return false
            val target = pm.resolveActivity(intent, PackageManager.MATCH_DEFAULT_ONLY)
                ?.activityInfo ?: return false
            if (target.packageName != PACKAGE || !target.exported || !target.enabled) return false
            activity.startActivity(intent)
            true
        } catch (_: ActivityNotFoundException) {
            false
        } catch (_: SecurityException) {
            false
        }
    }
}
