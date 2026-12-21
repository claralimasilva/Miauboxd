package com.clara.miauboxd

import android.annotation.SuppressLint
import android.content.Context
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.util.Base64
import android.view.MotionEvent
import android.view.ViewGroup
import android.webkit.RenderProcessGoneDetail
import android.webkit.WebResourceRequest
import android.webkit.WebResourceResponse
import android.webkit.WebView
import android.webkit.WebViewClient
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.StandardMessageCodec
import io.flutter.plugin.platform.PlatformView
import io.flutter.plugin.platform.PlatformViewFactory
import org.json.JSONArray
import org.json.JSONObject
import java.io.ByteArrayInputStream

internal class EpubFontViewFactory(private val messenger: BinaryMessenger) :
    PlatformViewFactory(StandardMessageCodec.INSTANCE) {
    override fun create(context: Context, viewId: Int, args: Any?): PlatformView =
        EpubFontView(context, messenger, viewId)
}

@SuppressLint("SetJavaScriptEnabled")
private class EpubFontView(
    private val context: Context,
    messenger: BinaryMessenger,
    id: Int,
) : PlatformView {
    private val channel = MethodChannel(messenger, "com.clara.miauboxd/epub_font_view/$id")
    private val clock = Handler(Looper.getMainLooper())
    private val web = WebView(context)
    private var disposed = false
    private var destroyed = false
    private var started = false
    private var ready = false
    private var documentLoaded = false
    private var compactPayload: String? = null
    private var deadline = 0L
    private var touchX = 0f
    private var touchY = 0f
    private var touchedScroll = false

    init {
        web.settings.apply {
            javaScriptEnabled = true // Fixed app-generated isolated HTML only.
            blockNetworkLoads = true
            allowFileAccess = false
            allowContentAccess = false
            domStorageEnabled = false
            javaScriptCanOpenWindowsAutomatically = false
            setSupportMultipleWindows(false)
        }
        web.webViewClient = object : WebViewClient() {
            override fun shouldOverrideUrlLoading(view: WebView, request: WebResourceRequest): Boolean =
                !isAboutDocument(request.url)

            override fun shouldInterceptRequest(
                view: WebView,
                request: WebResourceRequest,
            ): WebResourceResponse? {
                val url = request.url
                if (isAboutDocument(url)) return null
                val asset = url.lastPathSegment
                if (request.method != "GET" || url.scheme != "https" ||
                    url.host != HOST || url.query != null || url.fragment != null ||
                    url.userInfo != null || url.port != -1 ||
                    url.path != "/$asset" || asset !in ASSETS
                ) return forbidden()
                val mime = if (asset == "host.html") "text/html" else "text/javascript"
                return try {
                    WebResourceResponse(
                        mime,
                        "UTF-8",
                        200,
                        "OK",
                        mapOf("Cache-Control" to "no-store", "X-Content-Type-Options" to "nosniff"),
                        context.assets.open("flutter_assets/web/epub_font_session/$asset"),
                    )
                } catch (_: Exception) {
                    forbidden()
                }
            }

            override fun onRenderProcessGone(view: WebView, detail: RenderProcessGoneDetail): Boolean {
                if (!disposed) channel.invokeMethod("fallback", null)
                destroyWebView()
                return true
            }

            override fun onPageFinished(view: WebView, url: String) {
                if (!disposed && url == ENTRY) {
                    documentLoaded = true
                    deliver()
                }
            }
        }
        web.setOnTouchListener { _, event ->
            when (event.actionMasked) {
                MotionEvent.ACTION_DOWN -> {
                    touchX = event.x
                    touchY = event.y
                    touchedScroll = false
                }
                MotionEvent.ACTION_MOVE -> {
                    val dx = kotlin.math.abs(event.x - touchX)
                    val dy = kotlin.math.abs(event.y - touchY)
                    if (ready && !touchedScroll && dy > 12f && dy > dx) {
                        touchedScroll = true
                        channel.invokeMethod("userScroll", null)
                    }
                }
            }
            false // WebView owns selection and scrolling.
        }
        channel.setMethodCallHandler { call, result ->
            if (call.method != "open" || started || disposed) {
                result.notImplemented()
            } else {
                started = true
                val payload = runCatching { prepare(call.arguments) }.getOrNull()
                if (payload == null) {
                    result.success(false)
                } else {
                    compactPayload = payload
                    deadline = SystemClock.uptimeMillis() + 8000
                    clock.postDelayed({
                        if (!disposed && !ready) channel.invokeMethod("fallback", null)
                    }, 8200)
                    deliver()
                    result.success(true)
                }
            }
        }
        web.loadUrl(ENTRY)
    }

    private fun deliver() {
        val payload = compactPayload ?: return
        if (!documentLoaded || disposed) return
        compactPayload = null
        // JSON quoting encloses ASCII base64. No EPUB script/URL/HTML can execute.
        fun send(at: Int) {
            if (disposed || destroyed) return
            if (at == payload.length) {
                web.evaluateJavascript("window.miauFinishLocalSection()") { poll() }
                return
            }
            // Stay well below the WebView transport's binder transaction bound.
            val end = minOf(payload.length, at + 48 * 1024)
            val piece = JSONObject.quote(payload.substring(at, end))
            web.evaluateJavascript("window.miauAppendLocalSection($piece)") { accepted ->
                if (accepted == "true") send(end)
                else if (!disposed) channel.invokeMethod("fallback", null)
            }
        }
        send(0)
    }

    private fun poll() {
        if (disposed || ready) return
        web.evaluateJavascript("document.documentElement.dataset.miauState || 'loading'") { status ->
            if (disposed) return@evaluateJavascript
            when {
                status == "\"ready\"" -> {
                    ready = true
                    channel.invokeMethod("ready", null)
                }
                status == "\"fallback\"" || SystemClock.uptimeMillis() >= deadline ->
                    channel.invokeMethod("fallback", null)
                else -> clock.postDelayed({ poll() }, 50)
            }
        }
    }

    private fun prepare(input: Any?): String {
        val payload = input as Map<*, *>
        val parts = payload["parts"] as List<*>
        val fonts = payload["fonts"] as List<*>
        require(parts.size in 1..500 && fonts.size in 1..6)
        var textBudget = 24000
        val runs = JSONArray()
        for (entry in parts) {
            val part = entry as Map<*, *>
            val text = part["text"] as String
            val tag = part["tag"] as String
            val alias = part["alias"] as? String
            val weight = part["weight"] as Int
            require(text.length in 1..20000 && text.length <= textBudget &&
                tag in setOf("p", "h2", "blockquote") && validAlias(alias) &&
                weight in setOf(400, 700))
            textBudget -= text.length
            runs.put(JSONObject().put("text", text).put("tag", tag).put("alias", alias).put("weight", weight))
        }
        var fontBudget = 3 * 1024 * 1024
        val faces = JSONArray()
        for (entry in fonts) {
            val face = entry as Map<*, *>
            val bytes = face["bytes"] as ByteArray
            val alias = face["alias"] as String
            val weight = face["weight"] as Int
            val permission = face["permission"] as Int
            require(bytes.size in 12..(1024 * 1024) && bytes.size <= fontBudget &&
                validAlias(alias) && weight in setOf(400, 700) &&
                permission in setOf(4, 8))
            fontBudget -= bytes.size
            faces.put(JSONObject().put("bytes", Base64.encodeToString(bytes, Base64.NO_WRAP))
                .put("alias", alias).put("weight", weight).put("permission", permission))
        }
        val json = JSONObject().put("parts", runs).put("fonts", faces)
        (payload["target"] as? Map<*, *>)?.let { target ->
            val block = target["block"] as Int
            val utf16 = target["utf16"] as Int
            require(block in parts.indices && utf16 >= 0)
            json.put("target", JSONObject().put("block", block).put("utf16", utf16))
        }
        return Base64.encodeToString(json.toString().toByteArray(Charsets.UTF_8), Base64.NO_WRAP)
    }

    override fun getView() = web

    override fun dispose() {
        if (disposed) return
        disposed = true
        compactPayload = null
        clock.removeCallbacksAndMessages(null)
        channel.setMethodCallHandler(null)
        if (destroyed) return
        web.stopLoading()
        // Give the child one turn to deregister, then destroy unconditionally.
        clock.postDelayed({ destroyWebView() }, 250)
        web.evaluateJavascript("window.miauCloseLocalSection?.()", null)
    }

    private fun destroyWebView() {
        if (destroyed) return
        destroyed = true
        (web.parent as? ViewGroup)?.removeView(web)
        web.removeAllViews()
        web.destroy()
    }

    private fun validAlias(alias: String?) = alias == null || ALIAS.matches(alias)
    private fun isAboutDocument(url: Uri) = url.toString() in setOf("about:srcdoc", "about:blank")
    private fun forbidden(): WebResourceResponse = WebResourceResponse(
        "text/plain", "UTF-8", 403, "Blocked", emptyMap(), ByteArrayInputStream(byteArrayOf()),
    )

    companion object {
        private const val HOST = "miau-epub.invalid"
        private const val ENTRY = "https://miau-epub.invalid/host.html"
        private val ALIAS = Regex("MiauFace[1-6]")
        private val ASSETS = setOf(
            "host.html", "android_host.mjs", "bootstrap.mjs",
            "section_host.mjs", "section_document.mjs", "transient_font_session.mjs",
        )
    }
}
