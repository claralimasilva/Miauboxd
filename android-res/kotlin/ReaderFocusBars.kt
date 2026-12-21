package com.clara.miauboxd

import android.os.Build
import android.view.View
import android.view.Window
import android.view.WindowInsets
import android.view.WindowInsetsController
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/** Scoped to Android reading focus: reveal bars transiently with a system swipe. */
internal class ReaderFocusBars(private val window: Window, messenger: BinaryMessenger) {
    private val channel = MethodChannel(messenger, "com.clara.miauboxd/reader_system_bars")
    private var scope: Long? = null
    private var resumed = false
    private var focused = false
    private var applied = false
    private var priorBehavior: Int? = null
    private var priorLegacyBits = 0

    init {
        channel.setMethodCallHandler { call, result ->
            val token = (call.arguments as? Number)?.toLong()
            if (token == null || token <= 0) {
                result.error("ARG", "Invalid reader bars scope", null)
            } else when (call.method) {
                "hide" -> {
                    if (scope == null || token >= scope!!) scope = token
                    sync()
                    result.success(null)
                }
                "restore" -> {
                    if (scope == token) scope = null
                    sync()
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
    }

    fun resumed(hasResumed: Boolean) {
        resumed = hasResumed
        if (!hasResumed) scope = null
        sync()
    }

    fun focused(hasFocus: Boolean) {
        focused = hasFocus
        sync()
    }

    fun dispose() {
        scope = null
        sync()
        channel.setMethodCallHandler(null)
    }

    @Suppress("DEPRECATION")
    private fun sync() {
        val hide = scope != null && resumed && focused
        if (applied == hide) return
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            val controller = window.insetsController ?: return
            val bars = WindowInsets.Type.statusBars() or WindowInsets.Type.navigationBars()
            if (hide) {
                priorBehavior = controller.systemBarsBehavior
                controller.systemBarsBehavior = WindowInsetsController.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE
                controller.hide(bars)
            } else {
                controller.show(bars)
                priorBehavior?.let { controller.systemBarsBehavior = it }
                priorBehavior = null
            }
        } else {
            val view = window.decorView
            val flags = view.systemUiVisibility
            val focusBits = View.SYSTEM_UI_FLAG_FULLSCREEN or View.SYSTEM_UI_FLAG_HIDE_NAVIGATION or
                View.SYSTEM_UI_FLAG_IMMERSIVE_STICKY
            if (hide) {
                priorLegacyBits = flags and focusBits
                view.systemUiVisibility = flags or focusBits
            } else {
                view.systemUiVisibility = (flags and focusBits.inv()) or priorLegacyBits
            }
        }
        applied = hide
    }
}
