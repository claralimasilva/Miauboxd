package com.clara.miauboxd

import android.app.Activity
import android.content.ComponentName
import android.content.Intent
import android.os.Bundle
import android.widget.Button
import android.widget.LinearLayout

/**
 * Disposable APK only, not installed in a production device. Compile with
 * the exact production MiauyomiSearchHandoff.kt and MiauyomiReceiverTrust.java.
 * Uses real android.content.Intent; never invokes dispatch on the official
 * receiver. Redirects exclusively to the separately named synthetic receiver
 * after checking every real request property.
 */
class HandoffLabSender : Activity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        verifyRequests()
        val layout = LinearLayout(this).apply { orientation = LinearLayout.VERTICAL }
        for (title in listOf("Primeira ação 🌙", "Segunda ação 🌙", "Terceira ação 🌙")) {
            layout.addView(Button(this).apply {
                text = title
                setOnClickListener {
                    val request = checkNotNull(MiauyomiSearchHandoff.requestIntent("search", "title", title))
                    // Synthetic harness only: replace destination AFTER the
                    // exact official package, action, URI and flags checks.
                    check(request.`package` == "app.clarals.mangaswipe")
                    request.setPackage("com.clara.handofflab.receiver")
                    request.component = ComponentName(
                        "com.clara.handofflab.receiver",
                        "com.clara.handofflab.receiver.LabMainActivity",
                    )
                    startActivity(request)
                }
            })
        }
        setContentView(layout)
    }

    private fun verifyRequests() {
        val flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP
        for ((kind, value) in listOf("title" to "Ação & 🌙", "id" to "anilist:manga:12345")) {
            val intent = checkNotNull(MiauyomiSearchHandoff.requestIntent("search", kind, value))
            check(intent.flags == flags)
            check(intent.action == "app.clarals.mangaswipe.action.SEARCH_FROM_MIAUBOXD")
            check(intent.`package` == "app.clarals.mangaswipe")
            check(intent.component == null && intent.extras == null && intent.clipData == null)
            val uri = checkNotNull(intent.data)
            check(uri.scheme == "miauyomi" && uri.authority == "miauboxd")
            check(uri.path == "/v1/search" && uri.queryParameterNames == setOf(kind))
            check(uri.getQueryParameter(kind) == value)
        }
        check(MiauyomiSearchHandoff.requestIntent("open", "title", "Ação") == null)
        check(MiauyomiSearchHandoff.requestIntent("search", "title", " inválido") == null)
        check(MiauyomiSearchHandoff.requestIntent("search", "id", "anilist:anime:123") == null)
    }
}
