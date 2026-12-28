package com.clara.miauboxd

import android.annotation.SuppressLint
import android.content.Context
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.view.ViewGroup
import android.webkit.RenderProcessGoneDetail
import android.webkit.WebMessage
import android.webkit.WebMessagePort
import android.webkit.WebResourceRequest
import android.webkit.WebResourceResponse
import android.webkit.WebView
import android.webkit.WebViewClient
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.StandardMessageCodec
import io.flutter.plugin.platform.PlatformView
import io.flutter.plugin.platform.PlatformViewFactory
import org.json.JSONObject
import java.io.ByteArrayInputStream

/** Used only by the isolated reader route, which official builds leave off. */
internal class EpubViewportViewFactory(private val messenger: BinaryMessenger) :
    PlatformViewFactory(StandardMessageCodec.INSTANCE) {
    override fun create(context: Context, viewId: Int, args: Any?): PlatformView =
        EpubViewportView(context, messenger, viewId, (args as? Number)?.toInt() ?: -1)
}

/**
 * One WebView per open book. It stays the same for every page, chapter and
 * appearance change; native code only relays text messages through a message
 * port, so no Java object is ever exposed to JavaScript.
 */
@SuppressLint("SetJavaScriptEnabled")
private class EpubViewportView(
    private val context: Context,
    messenger: BinaryMessenger,
    id: Int,
    paper: Int,
) : PlatformView {
    private val channel = MethodChannel(messenger, "com.clara.miauboxd/epub_viewport_view/$id")
    private val clock = Handler(Looper.getMainLooper())
    private val web = WebView(context)
    private var port: WebMessagePort? = null
    private val waiting = ArrayDeque<String>()
    private var disposed = false
    private var destroyed = false

    init {
        web.setBackgroundColor(paper)
        web.isVerticalScrollBarEnabled = false
        web.isHorizontalScrollBarEnabled = false
        web.settings.apply {
            javaScriptEnabled = true // App-owned renderer only; see the host policy.
            textZoom = 100 // Flutter already applied the system text scale.
            blockNetworkLoads = true
            allowFileAccess = false
            allowContentAccess = false
            domStorageEnabled = false
            javaScriptCanOpenWindowsAutomatically = false
            setSupportMultipleWindows(false)
            setSupportZoom(false)
        }
        web.webViewClient = object : WebViewClient() {
            override fun shouldOverrideUrlLoading(view: WebView, request: WebResourceRequest) =
                request.url.toString() !in ABOUT

            override fun shouldInterceptRequest(
                view: WebView,
                request: WebResourceRequest,
            ): WebResourceResponse? {
                val url = request.url.toString()
                if (url in ABOUT) return null
                // Exact URLs: no query, port, user or other path can match.
                val asset = ASSETS.entries.firstOrNull { "$ORIGIN/${it.key}" == url }
                if (request.method != "GET" || asset == null) return forbidden()
                return try {
                    WebResourceResponse(
                        asset.value.second, "UTF-8", 200, "OK",
                        mapOf("Cache-Control" to "no-store", "X-Content-Type-Options" to "nosniff"),
                        context.assets.open("flutter_assets/${asset.value.first}/${asset.key}"),
                    )
                } catch (_: Exception) {
                    forbidden()
                }
            }

            override fun onPageFinished(view: WebView, url: String) {
                if (!disposed && url == ENTRY && port == null) connect()
            }

            override fun onRenderProcessGone(view: WebView, detail: RenderProcessGoneDetail): Boolean {
                if (!disposed) channel.invokeMethod("gone", null)
                destroy()
                return true
            }
        }
        channel.setMethodCallHandler { call, result ->
            val message = call.arguments as? String
            if (call.method == "paper" && !disposed && !destroyed) {
                // Shown wherever the page has not been drawn yet, as in a rotation.
                (call.arguments as? Number)?.let { web.setBackgroundColor(it.toInt()) }
                result.success(null)
            } else if (call.method != "send" || message == null || disposed || destroyed) {
                result.notImplemented()
            } else {
                port?.postMessage(WebMessage(message)) ?: waiting.addLast(message)
                result.success(null)
            }
        }
        web.loadUrl(ENTRY)
    }

    private fun connect() {
        val (mine, theirs) = web.createWebMessageChannel()
        mine.setWebMessageCallback(object : WebMessagePort.WebMessageCallback() {
            override fun onMessage(port: WebMessagePort, message: WebMessage) {
                val data = message.data ?: return
                if (disposed || destroyed || data.length > 4096) return
                val type = runCatching { JSONObject(data).optString("type") }.getOrNull()
                if (type != "ready") {
                    channel.invokeMethod("message", data)
                    return
                }
                // A finished layout is not yet a drawn frame.
                web.postVisualStateCallback(1L, object : WebView.VisualStateCallback() {
                    override fun onComplete(requestId: Long) {
                        if (!disposed && !destroyed) channel.invokeMethod("message", data)
                    }
                })
            }
        }, clock)
        port = mine
        web.postWebMessage(WebMessage("miau:port", arrayOf(theirs)), Uri.parse(ORIGIN))
        while (waiting.isNotEmpty()) mine.postMessage(WebMessage(waiting.removeFirst()))
    }

    override fun getView() = web

    override fun dispose() {
        if (disposed) return
        disposed = true
        channel.setMethodCallHandler(null)
        waiting.clear()
        if (destroyed) return
        port?.postMessage(WebMessage("{\"type\":\"close\"}"))
        clock.postDelayed({ destroy() }, 250)
    }

    private fun destroy() {
        if (destroyed) return
        destroyed = true
        runCatching { port?.close() }
        port = null
        (web.parent as? ViewGroup)?.removeView(web)
        web.destroy()
    }

    private fun forbidden() = WebResourceResponse(
        "text/plain", "UTF-8", 403, "Blocked", emptyMap(), ByteArrayInputStream(byteArrayOf()),
    )

    companion object {
        private const val ORIGIN = "https://miau-viewport.invalid"
        private const val ENTRY = "$ORIGIN/host.html"
        private const val READER = "assets/epub_viewport"
        private val ABOUT = setOf("about:srcdoc", "about:blank")
        private val ASSETS = mapOf(
            "host.html" to (READER to "text/html"),
            "viewport_host.mjs" to (READER to "text/javascript"),
            "viewport_reader.mjs" to (READER to "text/javascript"),
            "viewport_reader.css" to (READER to "text/css"),
            "transient_font_session.mjs" to ("web/epub_font_session" to "text/javascript"),
        )
    }
}
