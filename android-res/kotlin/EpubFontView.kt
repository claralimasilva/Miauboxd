package com.clara.miauboxd

import android.annotation.SuppressLint
import android.content.Context
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.util.Base64
import android.view.KeyEvent
import android.view.MotionEvent
import android.view.ViewConfiguration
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
    private var visualPending = false
    private var reflowId = 0
    private var reflowPending = false
    private var partCount = 0
    private var documentLoaded = false
    private var compactPayload: String? = null
    private var deadline = 0L
    private var touchX = 0f
    private var touchY = 0f
    private var touchedScroll = false
    private val movementSlop = ViewConfiguration.get(context).scaledTouchSlop
        .coerceAtLeast(1).toFloat()
    private val doubleTapSlop = ViewConfiguration.get(context).scaledDoubleTapSlop.toFloat()
    private val doubleTapTimeout = ViewConfiguration.getDoubleTapTimeout().toLong()
    private var previousTapUp = -1L
    private var previousTapX = 0f
    private var previousTapY = 0f
    private var pendingTouch = 0
    private var tapAllowed = false
    private var touchMoved = false

    init {
        web.settings.apply {
            javaScriptEnabled = true // Fixed app-generated isolated HTML only.
            // Flutter already incorporates the user's TextScaler in the snapshot.
            // Don't let WebView multiply effective sizes a second time.
            textZoom = 100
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
                    pendingTouch++
                    touchX = event.x
                    touchY = event.y
                    touchedScroll = false
                    touchMoved = false
                    val secondTap = previousTapUp >= 0L &&
                        event.eventTime - previousTapUp in 0L..doubleTapTimeout &&
                        kotlin.math.abs(touchX - previousTapX) <= doubleTapSlop &&
                        kotlin.math.abs(touchY - previousTapY) <= doubleTapSlop
                    val canObserve = ready && !disposed && !destroyed &&
                        event.pointerCount == 1 && event.getToolType(0) == MotionEvent.TOOL_TYPE_FINGER
                    tapAllowed = canObserve && !secondTap
                    previousTapUp = -1L
                    if (canObserve) web.evaluateJavascript("window.miauTakeLocalTouch?.()", null)
                }
                MotionEvent.ACTION_MOVE -> {
                    val dx = kotlin.math.abs(event.x - touchX)
                    val dy = kotlin.math.abs(event.y - touchY)
                    if (dx > movementSlop || dy > movementSlop) touchMoved = true
                    if (!touchedScroll && dy > movementSlop && dy > dx && reportUserScroll()) {
                        touchedScroll = true
                    }
                }
                MotionEvent.ACTION_POINTER_DOWN, MotionEvent.ACTION_CANCEL -> {
                    pendingTouch++
                    tapAllowed = false
                }
                MotionEvent.ACTION_UP -> {
                    if (tapAllowed && !touchMoved &&
                        event.eventTime - event.downTime in 0L..240L &&
                        kotlin.math.abs(event.x - touchX) <= movementSlop &&
                        kotlin.math.abs(event.y - touchY) <= movementSlop &&
                        web.width > 0 && web.height > 0
                    ) {
                        previousTapUp = event.eventTime
                        previousTapX = event.x
                        previousTapY = event.y
                        confirmLocalTouch(event.x / web.width, event.y / web.height)
                    }
                    tapAllowed = false
                }
            }
            false // WebView owns selection and scrolling.
        }
        web.setOnGenericMotionListener { _, event ->
            if (event.actionMasked == MotionEvent.ACTION_SCROLL &&
                event.getAxisValue(MotionEvent.AXIS_VSCROLL) != 0f
            ) reportUserScroll()
            false
        }
        web.setOnKeyListener { _, key, event ->
            if (event.action == KeyEvent.ACTION_DOWN && key in SCROLL_KEYS) reportUserScroll()
            false
        }
        channel.setMethodCallHandler { call, result ->
            if (call.method == "reflow") {
                requestReflow(call.arguments, result)
            } else if (call.method != "open" || started || disposed) {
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
                        if (!disposed && !ready) {
                            visualPending = false
                            channel.invokeMethod("fallback", null)
                        }
                    }, 8200)
                    deliver()
                    result.success(true)
                }
            }
        }
        web.loadUrl(ENTRY)
    }

    private fun reportUserScroll(): Boolean {
        if (!ready || disposed || destroyed) return false
        pendingTouch++
        channel.invokeMethod("userScroll", null)
        return true
    }

    private fun confirmLocalTouch(x: Float, y: Float) {
        if (!x.isFinite() || !y.isFinite() || x !in 0f..1f || y !in 0f..1f) return
        val generation = pendingTouch
        fun current() = generation == pendingTouch && ready && !disposed && !destroyed
        // The child also requires a trusted single touch without selection.
        // Match its result against Android's own MotionEvent, not DOM time.
        clock.postDelayed({
            if (!current()) return@postDelayed
            web.evaluateJavascript("window.miauTakeLocalTouch?.()") { result ->
                if (!current()) return@evaluateJavascript
                val pair = runCatching { JSONArray(result.orEmpty()) }.getOrNull()
                    ?: return@evaluateJavascript
                if (pair.length() != 2) return@evaluateJavascript
                val childX = (pair.opt(0) as? Number)?.toDouble() ?: return@evaluateJavascript
                val childY = (pair.opt(1) as? Number)?.toDouble() ?: return@evaluateJavascript
                if (childX !in 0.0..1.0 || childY !in 0.0..1.0 ||
                    kotlin.math.abs(childX - x) > 0.035 ||
                    kotlin.math.abs(childY - y) > 0.035
                ) return@evaluateJavascript
                pendingTouch++
                channel.invokeMethod("singleTap", listOf(x.toDouble(), y.toDouble()))
            }
        }, doubleTapTimeout.coerceAtLeast(280L) + 80L)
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
        if (disposed || destroyed || ready || visualPending) return
        web.evaluateJavascript("document.documentElement.dataset.miauState || 'loading'") { status ->
            if (disposed || destroyed || ready) return@evaluateJavascript
            when {
                status == "\"ready\"" -> {
                    // DOM readiness is not the same as a compositable frame.
                    // Keep Flutter on its themed loading surface until the
                    // WebView reports that the current visual state can draw.
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                        visualPending = true
                        web.postVisualStateCallback(1L, object : WebView.VisualStateCallback() {
                            override fun onComplete(requestId: Long) {
                                if (!disposed && !destroyed && !ready && visualPending &&
                                    requestId == 1L && SystemClock.uptimeMillis() < deadline
                                ) {
                                    visualPending = false
                                    ready = true
                                    channel.invokeMethod("ready", null)
                                }
                            }
                        })
                    } else {
                        ready = true
                        channel.invokeMethod("ready", null)
                    }
                }
                status == "\"fallback\"" || SystemClock.uptimeMillis() >= deadline ->
                    channel.invokeMethod("fallback", null)
                else -> clock.postDelayed({ poll() }, 50)
            }
        }
    }

    private fun validScalar(value: Any?, min: Double, max: Double): Double? {
        val number = (value as? Number)?.toDouble() ?: return null
        return number.takeIf { it.isFinite() && it in min..max }
    }

    private fun validArgb(value: Any?): Long? {
        val number = (value as? Number)?.toLong() ?: return null
        return number.takeIf { it in 0L..0xffffffffL }
    }

    private fun prepareBlockStyle(input: Any?): JSONObject? {
        if (input == null) return null
        val style = input as Map<*, *>
        val align = style["align"] as? String
        require(style["align"] == null || align in ALIGNMENTS)
        val indent = requireNotNull(validScalar(style["indent"], 0.0, 240.0))
        val topMargin = requireNotNull(validScalar(style["topMargin"], 0.0, 96.0))
        val rightMargin = requireNotNull(validScalar(style["rightMargin"], 0.0, 48.0))
        val bottomMargin = requireNotNull(validScalar(style["bottomMargin"], 0.0, 96.0))
        val leftMargin = requireNotNull(validScalar(style["leftMargin"], 0.0, 48.0))
        val lineHeight = style["lineHeight"]?.let { requireNotNull(validScalar(it, 1.0, 2.2)) }
        val ink = style["ink"]?.let { requireNotNull(validArgb(it)) }
        val paper = style["paper"]?.let { requireNotNull(validArgb(it)) }
        return JSONObject()
            .put("align", align)
            .put("indent", indent)
            .put("topMargin", topMargin)
            .put("rightMargin", rightMargin)
            .put("bottomMargin", bottomMargin)
            .put("leftMargin", leftMargin)
            .put("lineHeight", lineHeight)
            .put("ink", ink)
            .put("paper", paper)
    }

    private fun prepareTheme(input: Any?): JSONObject? {
        if (input == null) return null
        val theme = input as Map<*, *>
        val fontSize = requireNotNull(validScalar(theme["fontSize"], 14.0, 34.0))
        val lineHeight = requireNotNull(validScalar(theme["lineHeight"], 1.2, 2.2))
        val sideMargin = requireNotNull(validScalar(theme["sideMargin"], 0.0, 240.0))
        val topMargin = requireNotNull(validScalar(theme["topMargin"], 0.0, 72.0))
        val ink = requireNotNull(validArgb(theme["ink"]))
        val paper = requireNotNull(validArgb(theme["paper"]))
        val dark = theme["dark"] as Boolean
        val bodySize = theme["effectiveBodySize"]
        val headingSize = theme["effectiveHeadingSize"]
        require((bodySize == null) == (headingSize == null))
        return JSONObject()
            .put("fontSize", fontSize)
            .put("lineHeight", lineHeight)
            .put("sideMargin", sideMargin)
            .put("topMargin", topMargin)
            .put("ink", ink)
            .put("paper", paper)
            .put("dark", dark)
            .apply {
                if (bodySize != null && headingSize != null) {
                    put("effectiveBodySize", requireNotNull(validScalar(bodySize, 8.0, 96.0)))
                    put("effectiveHeadingSize", requireNotNull(validScalar(headingSize, 8.0, 120.0)))
                }
            }
    }

    // Only numeric/enum appearance data is accepted; the existing child
    // retains its own text and already validated temporary faces.
    private fun requestReflow(input: Any?, result: MethodChannel.Result) {
        if (!ready || disposed || destroyed || reflowPending) {
            result.success(false)
            return
        }
        val payload = runCatching {
            val data = input as Map<*, *>
            val theme = requireNotNull(prepareTheme(data["theme"]))
            require(theme.has("effectiveBodySize") && theme.has("effectiveHeadingSize"))
            val parts = data["parts"] as List<*>
            require(parts.size == partCount)
            val appearance = JSONArray()
            for (entry in parts) {
                val part = entry as Map<*, *>
                require(part.keys.all { it == "effectiveSize" || it == "style" })
                val value = JSONObject()
                part["effectiveSize"]?.let { value.put("effectiveSize", requireNotNull(validScalar(it, 8.0, 160.0))) }
                prepareBlockStyle(part["style"])?.let { value.put("style", it) }
                appearance.put(value)
            }
            JSONObject().put("theme", theme).put("parts", appearance).toString()
                .also { require(it.length <= 240000) }
        }.getOrNull()
        if (payload == null) {
            result.success(false)
            return
        }
        reflowPending = true
        val id = ++reflowId
        val end = SystemClock.uptimeMillis() + 1500
        fun current() = !disposed && !destroyed && ready && reflowPending && id == reflowId
        fun finish(applied: Boolean?) {
            if (!current()) return
            reflowPending = false
            result.success(applied)
        }
        fun pollReflow() {
            if (!current()) return
            if (SystemClock.uptimeMillis() >= end) {
                finish(null) // unknown outcome; Dart will not assume it applied
                return
            }
            web.evaluateJavascript("window.miauTakeLocalReflow?.($id)") { value ->
                if (!current()) return@evaluateJavascript
                when (value) {
                    "true" -> finish(true)
                    "false" -> finish(false)
                    else -> clock.postDelayed({ pollReflow() }, 40)
                }
            }
        }
        web.evaluateJavascript("window.miauRequestLocalReflow?.($id,${JSONObject.quote(payload)})") { accepted ->
            if (!current()) return@evaluateJavascript
            if (accepted == "true") pollReflow() else finish(false)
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
            val genericFamily = part["genericFamily"] as? String
            val weight = part["weight"] as Int
            val style = prepareBlockStyle(part["style"])
            val size = part["effectiveSize"]?.let {
                requireNotNull(validScalar(it, 8.0, 160.0))
            }
            if (size != null) {
                val sizes = payload["theme"] as? Map<*, *>
                require(sizes != null && sizes["effectiveBodySize"] != null && sizes["effectiveHeadingSize"] != null)
            }
            require(text.length in 1..20000 && text.length <= textBudget &&
                tag in setOf("p", "h2", "blockquote") && validAlias(alias) &&
                weight in setOf(400, 700))
            textBudget -= text.length
            val run = JSONObject()
                .put("text", text)
                .put("tag", tag)
                .put("alias", alias)
                .put("weight", weight)
            if (genericFamily in setOf("serif", "sans-serif", "monospace")) {
                run.put("genericFamily", genericFamily)
            }
            if (style != null) run.put("style", style)
            if (size != null) run.put("effectiveSize", size)
            runs.put(run)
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
                permission in setOf(0, 4, 8))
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
        prepareTheme(payload["theme"])?.let {
            json.put("theme", it)
            web.setBackgroundColor((it.getLong("paper") or 0xff000000L).toInt())
        }
        partCount = parts.size
        return Base64.encodeToString(json.toString().toByteArray(Charsets.UTF_8), Base64.NO_WRAP)
    }

    override fun getView() = web

    override fun dispose() {
        if (disposed) return
        disposed = true
        visualPending = false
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
        visualPending = false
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
        private val SCROLL_KEYS = setOf(
            KeyEvent.KEYCODE_DPAD_UP, KeyEvent.KEYCODE_DPAD_DOWN,
            KeyEvent.KEYCODE_PAGE_UP, KeyEvent.KEYCODE_PAGE_DOWN,
            KeyEvent.KEYCODE_MOVE_HOME, KeyEvent.KEYCODE_MOVE_END, KeyEvent.KEYCODE_SPACE,
        )
        private val ALIAS = Regex("MiauFace[1-6]")
        private val ALIGNMENTS = setOf("left", "right", "center", "justify", "start", "end")
        private val ASSETS = setOf(
            "host.html", "android_host.mjs", "bootstrap.mjs",
            "section_host.mjs", "section_document.mjs", "transient_font_session.mjs",
        )
    }
}
