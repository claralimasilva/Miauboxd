package com.clara.handofflab.receiver

import android.app.Activity
import android.content.Intent
import android.os.Bundle
import android.widget.Button
import android.widget.LinearLayout
import android.widget.TextView

class LabMainActivity : Activity() {
    private lateinit var label: TextView
    private var deliveries = 0

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // Mirrors the guard in Miauyomi 2.0.7; no official code/data loaded.
        if (!isTaskRoot) {
            finish()
            return
        }
        label = TextView(this)
        val layout = LinearLayout(this).apply { orientation = LinearLayout.VERTICAL }
        layout.addView(label)
        layout.addView(Button(this).apply {
            setAllCaps(false)
            text = "Abrir leitor sintético"
            setOnClickListener { startActivity(Intent(this@LabMainActivity, LabReaderActivity::class.java)) }
        })
        setContentView(layout)
        receive(intent)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        receive(intent)
    }

    private fun receive(intent: Intent) {
        if (intent.action != "app.clarals.mangaswipe.action.SEARCH_FROM_MIAUBOXD") return
        val data = intent.data ?: error("Missing URI")
        check(data.scheme == "miauyomi" && data.authority == "miauboxd" && data.path == "/v1/search")
        val title = checkNotNull(data.getQueryParameter("title"))
        deliveries++
        label.text = "ROOT=true; query=$title; deliveries=$deliveries"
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
