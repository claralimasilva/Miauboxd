package com.clara.handofflab.receiver

import android.app.Activity
import android.content.ComponentName
import android.content.Intent
import android.os.Bundle
import android.widget.Button
import android.widget.LinearLayout
import android.widget.TextView
import eu.kanade.tachiyomi.ui.miauboxd.MiauboxdSearchTaskRouter

class LabMainActivity : Activity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // Mirrors the official MainActivity root guard.
        if (!isTaskRoot) {
            finish()
            return
        }
        val layout = LinearLayout(this).apply { orientation = LinearLayout.VERTICAL }
        layout.addView(TextView(this).apply { text = "MAIN ROOT=true" })
        layout.addView(Button(this).apply {
            setAllCaps(false)
            text = "Abrir leitor sintético"
            setOnClickListener { startActivity(Intent(this@LabMainActivity, LabReaderActivity::class.java)) }
        })
        setContentView(layout)
    }
}

class LabEntryActivity : Activity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        if (savedInstanceState != null) {
            finish()
            return
        }
        val action = checkNotNull(intent.action)
        val uri = checkNotNull(intent.data)
        check(action == "app.clarals.mangaswipe.action.SEARCH_FROM_MIAUBOXD")
        check(uri.scheme == "miauyomi" && uri.authority == "miauboxd" && uri.path == "/v1/search")
        check(uri.queryParameterNames == setOf("title"))
        check(!uri.getQueryParameter("title").isNullOrBlank())
        // Byte-identical Android routing helper from the Yomi receiver candidate.
        check(MiauboxdSearchTaskRouter.launch(
            this,
            action,
            uri,
            ComponentName(this, LabMainActivity::class.java),
            ComponentName(this, LabReaderActivity::class.java),
            ComponentName(this, LabSearchActivity::class.java),
        ))
        finish()
    }
}

class LabSearchActivity : Activity() {
    private lateinit var label: TextView
    private var deliveries = 0

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        label = TextView(this)
        setContentView(label)
        receive(intent)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        receive(intent)
    }

    private fun receive(intent: Intent) {
        check(MiauboxdSearchTaskRouter.matchesTask(this, intent))
        check(intent.action == "app.clarals.mangaswipe.action.SEARCH_FROM_MIAUBOXD")
        val uri = checkNotNull(intent.data)
        check(uri.scheme == "miauyomi" && uri.authority == "miauboxd" && uri.path == "/v1/search")
        check(uri.queryParameterNames == setOf("title"))
        val title = checkNotNull(uri.getQueryParameter("title"))
        deliveries++
        label.text = "SEARCH ROOT=$isTaskRoot; query=$title; deliveries=$deliveries"
    }
}

class LabReaderActivity : Activity() {
    private var position = 7
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        position = savedInstanceState?.getInt("position") ?: 7
        setContentView(TextView(this).apply { text = "Reader synthetic position=$position" })
    }

    override fun onSaveInstanceState(outState: Bundle) {
        outState.putInt("position", position)
        super.onSaveInstanceState(outState)
    }
}
