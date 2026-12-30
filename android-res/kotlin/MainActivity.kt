package com.clara.miauboxd

import android.Manifest
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.ContentResolver
import android.content.Intent
import android.content.pm.PackageInfo
import android.content.pm.PackageManager
import android.graphics.BitmapFactory
import android.media.AudioAttributes
import android.net.Uri
import android.os.Build
import android.os.Process
import android.content.pm.PackageManager.PERMISSION_GRANTED
import android.provider.OpenableColumns
import android.view.KeyEvent
import android.view.WindowInsets
import android.view.WindowManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.ByteArrayOutputStream

class MainActivity : FlutterActivity() {
    private var readerFocusBars: ReaderFocusBars? = null
    private var readerVolumeChannel: MethodChannel? = null
    private val readerVolumeGate = ReaderVolumeKeyGate()
    private var readerActivityResumed = false
    private var viewportVolumeChannel: MethodChannel? = null
    private val viewportVolumeGate = ReaderVolumeKeyGate()
    private var viewportVolumeActive = false
    private var viewportStatusChannel: MethodChannel? = null
    private var viewportStatusLease: Long? = null
    private var lastViewportStatusLease = 0L
    private var viewportStatusWasVisible: Boolean? = null
    private var viewportStatusWantsHidden = true

    override fun onResume() {
        super.onResume()
        readerActivityResumed = true
        readerFocusBars?.resumed(true)
        applyViewportStatus()
    }

    override fun onPause() {
        readerActivityResumed = false
        readerFocusBars?.resumed(false)
        readerVolumeGate.disarm()
        viewportVolumeGate.disarm()
        restoreViewportStatus()
        super.onPause()
    }

    override fun onStop() {
        readerActivityResumed = false
        readerFocusBars?.resumed(false)
        readerVolumeGate.disarm()
        viewportVolumeGate.disarm()
        restoreViewportStatus()
        super.onStop()
    }

    override fun onWindowFocusChanged(hasFocus: Boolean) {
        super.onWindowFocusChanged(hasFocus)
        readerFocusBars?.focused(hasFocus)
        if (!hasFocus) {
            readerVolumeGate.resetPresses()
            viewportVolumeGate.resetPresses()
        } else applyViewportStatus()
    }

    override fun dispatchKeyEvent(event: KeyEvent): Boolean {
        val gate = if (viewportVolumeActive) viewportVolumeGate else readerVolumeGate
        val channel = (if (viewportVolumeActive) viewportVolumeChannel else readerVolumeChannel)
            ?: return super.dispatchKeyEvent(event)
        val delta = when (event.keyCode) {
            KeyEvent.KEYCODE_VOLUME_DOWN -> 1
            KeyEvent.KEYCODE_VOLUME_UP -> -1
            else -> return super.dispatchKeyEvent(event)
        }
        if (event.action != KeyEvent.ACTION_DOWN && event.action != KeyEvent.ACTION_UP) {
            return super.dispatchKeyEvent(event)
        }
        val decision = gate.key(
            delta = delta,
            device = event.deviceId,
            down = event.action == KeyEvent.ACTION_DOWN,
            repeat = event.repeatCount > 0,
            canceled = event.isCanceled,
            available = readerActivityResumed && hasWindowFocus(),
        )
        decision.turn?.let { turn ->
            channel.invokeMethod(
                "turn",
                mapOf("lease" to turn.lease, "delta" to turn.delta),
                object : MethodChannel.Result {
                    override fun success(result: Any?) {
                        if (result != true) gate.disarm(turn.lease)
                    }

                    override fun error(code: String, message: String?, details: Any?) {
                        gate.disarm(turn.lease)
                    }

                    override fun notImplemented() {
                        gate.disarm(turn.lease)
                    }
                },
            )
        }
        return if (decision.consumed) true else super.dispatchKeyEvent(event)
    }

    @Suppress("DEPRECATION")
    private fun applyViewportStatus() {
        if (!readerActivityResumed || viewportStatusLease == null) return
        if (viewportStatusWasVisible == null) {
            viewportStatusWasVisible = if (Build.VERSION.SDK_INT >= 30) {
                window.decorView.rootWindowInsets?.isVisible(WindowInsets.Type.statusBars()) ?: true
            } else {
                (window.attributes.flags and WindowManager.LayoutParams.FLAG_FULLSCREEN) == 0
            }
        }
        if (Build.VERSION.SDK_INT >= 30) {
            if (viewportStatusWantsHidden) window.insetsController?.hide(WindowInsets.Type.statusBars())
            else window.insetsController?.show(WindowInsets.Type.statusBars())
        } else {
            if (viewportStatusWantsHidden) window.addFlags(WindowManager.LayoutParams.FLAG_FULLSCREEN)
            else window.clearFlags(WindowManager.LayoutParams.FLAG_FULLSCREEN)
        }
    }

    @Suppress("DEPRECATION")
    private fun restoreViewportStatus() {
        val wasVisible = viewportStatusWasVisible ?: return
        viewportStatusWasVisible = null
        if (Build.VERSION.SDK_INT >= 30) {
            if (wasVisible) window.insetsController?.show(WindowInsets.Type.statusBars())
            else window.insetsController?.hide(WindowInsets.Type.statusBars())
        } else {
            if (wasVisible) window.clearFlags(WindowManager.LayoutParams.FLAG_FULLSCREEN)
            else window.addFlags(WindowManager.LayoutParams.FLAG_FULLSCREEN)
        }
    }

    override fun cleanUpFlutterEngine(engine: FlutterEngine) {
        readerFocusBars?.dispose()
        readerFocusBars = null
        readerVolumeGate.disarm()
        readerVolumeChannel?.setMethodCallHandler(null)
        readerVolumeChannel = null
        viewportVolumeGate.disarm()
        viewportVolumeChannel?.setMethodCallHandler(null)
        viewportVolumeChannel = null
        viewportVolumeActive = false
        viewportStatusChannel?.setMethodCallHandler(null)
        viewportStatusChannel = null
        viewportStatusLease = null
        restoreViewportStatus()
        super.cleanUpFlutterEngine(engine)
    }

    private var permissionResult: MethodChannel.Result? = null
    private var releaseChannel: MethodChannel? = null
    private var pendingReleaseEntry: String? = null
    private var pendingReadingWidgetEntry: String? = null
    private var pendingOAuthCallback: String? = null
    private var pendingProfileHandle: String? = null
    private var pendingWorkLink: String? = null
    private var pendingSocialInbox = false
    private var pendingSocialNotice: Map<String, String>? = null
    private var pendingSocialFriendAction: Map<String, String>? = null
    private var pendingSocialFeed = false
    private var pendingFriendsFeed = false
    private var pendingFriendsFeedOwner: String? = null
    private var pendingPricePromotions = false
    private var pendingJuntos: Map<String, String>? = null
    private var pendingCoverResults = false
    private var pendingCsv: Pair<Uri?, Boolean>? = null

    private fun captureProfileLink(incoming: Intent?) {
        val uri = incoming?.data ?: return
        if (incoming.action != Intent.ACTION_VIEW || uri.fragment != null) return
        val https = uri.scheme == "https" && uri.host == "miau-conta.vercel.app" &&
            uri.path == "/miauboxd/abrir" && (uri.port == -1 || uri.port == 443)
        val customWork = uri.scheme == "miauboxd" && uri.host == "work" &&
            uri.path.isNullOrEmpty()
        if (customWork && uri.port == -1 && uri.userInfo == null &&
            uri.queryParameterNames == setOf("w", "k", "t", "v", "m")) {
            val valid = uri.toString().toByteArray(Charsets.UTF_8).size <= 16384 &&
                listOf("w", "k", "t", "v", "m").all { uri.getQueryParameters(it).size == 1 } &&
                uri.getQueryParameter("w") == "miauyomi:draft" &&
                uri.getQueryParameter("k") == "book" && uri.getQueryParameter("v") == "1"
            if (valid) pendingWorkLink = uri.toString()
            // Consume malformed drafts too, never forward to a generic route.
            incoming.data = null
            return
        }
        if ((https || customWork) && uri.queryParameterNames == setOf("w", "k", "t")) {
            if (uri.toString().length <= 2400 && listOf("w", "k", "t").all {
                    uri.getQueryParameters(it).size == 1
                }) {
                pendingWorkLink = uri.toString()
                incoming.data = null
            }
            return
        }
        val handle = if (https && uri.queryParameterNames == setOf("u") &&
            uri.getQueryParameters("u").size == 1) {
            uri.getQueryParameter("u") ?: return
        } else if (uri.scheme == "miauboxd" && uri.host == "profile" &&
            uri.pathSegments.size == 1 && uri.query == null) {
            uri.pathSegments.single()
        } else return
        if (!Regex("^[a-z0-9_]{3,24}$").matches(handle)) return
        pendingProfileHandle = handle
        incoming.data = null
    }

    private fun captureOAuthCallback(incoming: Intent?) {
        val uri = incoming?.data ?: return
        if (incoming.action == Intent.ACTION_VIEW && uri.scheme == "https" &&
            uri.getQueryParameters("state").size == 1 &&
            (uri.getQueryParameters("code").size == 1 ||
             uri.getQueryParameters("error").size == 1)) {
            pendingOAuthCallback = uri.toString()
            // Do not leave the one-time code in the activity intent.
            incoming.data = null
        }
    }

    @Suppress("DEPRECATION")
    private fun captureCsvShare(incoming: Intent?) {
        if (incoming == null || incoming.action != Intent.ACTION_SEND) return
        val clip = incoming.clipData
        val stream = try {
            if (Build.VERSION.SDK_INT >= 33) incoming.getParcelableExtra(Intent.EXTRA_STREAM, Uri::class.java)
            else incoming.getParcelableExtra<Uri>(Intent.EXTRA_STREAM)
        } catch (_: Exception) { null }
        val clipped = if (clip?.itemCount == 1) clip.getItemAt(0).uri else null
        val uri = stream ?: clipped
        val agreed = (clip?.itemCount ?: 0) <= 1 && (stream == null || clipped == null || stream == clipped)
        val content = uri?.takeIf {
            agreed && it.scheme == ContentResolver.SCHEME_CONTENT &&
                !it.authority.isNullOrEmpty() && it.authority != packageName &&
                !it.authority.orEmpty().startsWith("$packageName.") &&
                runCatching { checkUriPermission(it, Process.myPid(), Process.myUid(), Intent.FLAG_GRANT_READ_URI_PERMISSION) }.getOrNull() == PERMISSION_GRANTED
        }
        val declaredCsv = incoming.type?.lowercase() in setOf(
            "text/csv", "text/comma-separated-values", "application/csv"
        )
        // Consume the intent once; do not retain grants or copy to shared storage.
        incoming.action = null
        incoming.removeExtra(Intent.EXTRA_STREAM)
        incoming.removeExtra(Intent.EXTRA_TEXT)
        incoming.clipData = null
        pendingCsv = content to declaredCsv
        releaseChannel?.invokeMethod("sharedCsvOpened", null)
    }

    private fun readSharedCsv(result: MethodChannel.Result) {
        val pending = pendingCsv
        pendingCsv = null
        if (pending == null) { result.success(null); return }
        val (uri, declaredCsv) = pending
        if (uri == null) { result.error("CSV_INVALID", "Arquivo CSV indisponível.", null); return }
        Thread {
            try {
                val limit = 10 * 1024 * 1024
                val name = contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)
                    ?.use { if (it.moveToFirst()) it.getString(0) else null }
                if (name?.endsWith(".csv", ignoreCase = true) != true && !(name.isNullOrBlank() && declaredCsv)) {
                    error("Not a CSV")
                }
                val bytes = contentResolver.openInputStream(uri)?.use { input ->
                    val out = ByteArrayOutputStream()
                    val buf = ByteArray(8192)
                    while (true) {
                        val count = input.read(buf)
                        if (count < 0) break
                        if (out.size() + count > limit) error("CSV exceeds limit")
                        out.write(buf, 0, count)
                    }
                    out.toByteArray()
                } ?: error("CSV stream unavailable")
                runOnUiThread { result.success(bytes) }
            } catch (_: Exception) {
                runOnUiThread { result.error("CSV_INVALID", "Não foi possível ler o CSV compartilhado.", null) }
            }
        }.start()
    }

    private fun readCoverClipboard(result: MethodChannel.Result) {
        if (!readerActivityResumed || !hasWindowFocus()) {
            result.error("CLIPBOARD", "Abra o editor de capa para colar.", null)
            return
        }
        val uri = try {
            val clipboard = getSystemService(Context.CLIPBOARD_SERVICE) as android.content.ClipboardManager
            val clip = clipboard.primaryClip
            if (clip?.itemCount == 1) clip.getItemAt(0).uri else null
        } catch (_: Exception) { null }
        if (uri == null || uri.scheme != ContentResolver.SCHEME_CONTENT ||
            uri.authority.isNullOrBlank()) {
            result.error("CLIPBOARD", "Copie uma imagem, não o endereço dela.", null)
            return
        }
        Thread {
            try {
                val mime = contentResolver.getType(uri)?.lowercase()
                if (mime !in setOf("image/png", "image/jpeg", "image/webp", "image/avif")) {
                    error("Unsupported MIME")
                }
                val limit = 8 * 1024 * 1024
                val bytes = contentResolver.openInputStream(uri)?.use { input ->
                    val output = ByteArrayOutputStream()
                    val buffer = ByteArray(8192)
                    while (true) {
                        val n = input.read(buffer)
                        if (n < 0) break
                        if (n > limit - output.size()) error("Image exceeds limit")
                        output.write(buffer, 0, n)
                    }
                    output.toByteArray()
                } ?: error("Unavailable")
                runOnUiThread {
                    if (readerActivityResumed && hasWindowFocus()) result.success(bytes)
                    else result.error("CLIPBOARD", "Abra o editor de capa para colar.", null)
                }
            } catch (_: Exception) {
                runOnUiThread {
                    result.error("CLIPBOARD", "Não foi possível colar esta imagem. Use JPG, PNG, WebP ou AVIF de até 8 MiB.", null)
                }
            }
        }.start()
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        captureOAuthCallback(intent)
        captureProfileLink(intent)
        captureCsvShare(intent)
        setIntent(intent)
        if (intent.action == SocialPush.OPEN || intent.action == SocialPush.FRIEND_ACTION) {
            pendingSocialNotice = SocialPush.socialNoticeTarget(this, intent)
            pendingSocialFriendAction = SocialPush.consumeFriendAction(this, intent)
            if (intent.action == SocialPush.FRIEND_ACTION) intent.data = null
            pendingSocialInbox = !intent.hasExtra("socialNoticeEvent") || pendingSocialNotice != null
            pendingSocialFeed = intent.getBooleanExtra("socialFeed", false)
            pendingFriendsFeed = intent.action == SocialPush.OPEN && intent.getBooleanExtra("friendsFeed", false)
            pendingFriendsFeedOwner = SocialPush.friendsFeedOwner(this, intent)
            pendingPricePromotions = intent.getBooleanExtra("pricePromotions", false)
            pendingJuntos = SocialPush.juntosTarget(this, intent)
            releaseChannel?.invokeMethod("socialInboxOpened", null)
        }
        if (pendingProfileHandle != null) releaseChannel?.invokeMethod("profileOpened", null)
        if (pendingWorkLink != null) releaseChannel?.invokeMethod("workOpened", null)
        pendingReleaseEntry = intent.getStringExtra("releaseEntryId")
        releaseChannel?.invokeMethod("releaseOpened", pendingReleaseEntry)
        pendingReadingWidgetEntry = intent.getStringExtra("readingWidgetEntryId")
        if (pendingReadingWidgetEntry != null) releaseChannel?.invokeMethod("readingWidgetOpened", null)
        if (intent.getBooleanExtra("openCoverResults", false)) {
            pendingCoverResults = true
            intent.removeExtra("openCoverResults")
            releaseChannel?.invokeMethod("coverResultsOpened", null)
        }
    }
    private val notificationChannel = "miauboxd_reminders_v1"
    private val coverProgressChannel = "miauboxd_cover_progress_v1"

    override fun configureFlutterEngine(engine: FlutterEngine) {
        super.configureFlutterEngine(engine)
        MethodChannel(engine.dartExecutor.binaryMessenger, "com.clara.miauboxd/cover_clipboard")
            .setMethodCallHandler { call, result ->
                if (call.method == "readImage") readCoverClipboard(result)
                else result.notImplemented()
            }
        engine.platformViewsController.registry.registerViewFactory(
            "com.clara.miauboxd/epub_font_view",
            EpubFontViewFactory(engine.dartExecutor.binaryMessenger),
        )
        engine.platformViewsController.registry.registerViewFactory(
            "com.clara.miauboxd/epub_viewport_view",
            EpubViewportViewFactory(engine.dartExecutor.binaryMessenger),
        )
        readerFocusBars?.dispose()
        readerFocusBars = ReaderFocusBars(window, engine.dartExecutor.binaryMessenger).also {
            it.resumed(readerActivityResumed)
            it.focused(hasWindowFocus())
        }
        readerVolumeGate.disarm()
        readerVolumeChannel = MethodChannel(engine.dartExecutor.binaryMessenger, "com.clara.miauboxd/reader_volume")
        readerVolumeChannel?.setMethodCallHandler { call, result ->
            val lease = (call.arguments as? Number)?.toLong()
            when {
                lease == null || lease <= 0 -> result.error("ARG", "Invalid reader lease", null)
                call.method == "arm" -> {
                    if (readerActivityResumed) {
                        viewportVolumeGate.disarm()
                        viewportVolumeActive = false
                        readerVolumeGate.arm(lease)
                    }
                    result.success(readerActivityResumed)
                }
                call.method == "disarm" -> {
                    readerVolumeGate.disarm(lease)
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
        viewportVolumeGate.disarm()
        viewportVolumeActive = false
        viewportVolumeChannel = MethodChannel(engine.dartExecutor.binaryMessenger, "com.clara.miauboxd/epub_viewport_volume")
        viewportVolumeChannel?.setMethodCallHandler { call, result ->
            val lease = (call.arguments as? Number)?.toLong()
            when {
                lease == null || lease <= 0 -> result.error("ARG", "Invalid viewport reader lease", null)
                call.method == "arm" -> {
                    if (readerActivityResumed) {
                        readerVolumeGate.disarm()
                        viewportVolumeActive = true
                        viewportVolumeGate.arm(lease)
                    }
                    result.success(readerActivityResumed)
                }
                call.method == "disarm" -> {
                    viewportVolumeGate.disarm(lease)
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
        viewportStatusLease = null
        lastViewportStatusLease = 0L
        restoreViewportStatus()
        viewportStatusChannel = MethodChannel(engine.dartExecutor.binaryMessenger, "com.clara.miauboxd/epub_viewport_status")
        viewportStatusChannel?.setMethodCallHandler { call, result ->
            val lease = (call.arguments as? Number)?.toLong()
            when {
                lease == null || lease <= 0 -> result.error("ARG", "Invalid viewport reader lease", null)
                call.method == "hide" || call.method == "show" -> {
                    if (lease > lastViewportStatusLease || viewportStatusLease == lease) {
                        lastViewportStatusLease = lease
                        viewportStatusLease = lease
                        viewportStatusWantsHidden = call.method == "hide"
                        applyViewportStatus()
                    }
                    result.success(null)
                }
                call.method == "restore" -> {
                    if (viewportStatusLease == lease) {
                        viewportStatusLease = null
                        restoreViewportStatus()
                    }
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
        captureOAuthCallback(intent)
        captureProfileLink(intent)
        captureCsvShare(intent)
        pendingReleaseEntry = intent?.getStringExtra("releaseEntryId")
        pendingReadingWidgetEntry = intent?.getStringExtra("readingWidgetEntryId")
        pendingSocialInbox = intent?.action == SocialPush.OPEN || intent?.action == SocialPush.FRIEND_ACTION
        pendingSocialNotice = SocialPush.socialNoticeTarget(this, intent)
        if (intent?.hasExtra("socialNoticeEvent") == true && pendingSocialNotice == null) pendingSocialInbox = false
        pendingSocialFriendAction = SocialPush.consumeFriendAction(this, intent)
        if (intent?.action == SocialPush.FRIEND_ACTION) intent?.data = null
        pendingSocialFeed = pendingSocialInbox && intent?.getBooleanExtra("socialFeed", false) == true
        pendingFriendsFeed = intent?.action == SocialPush.OPEN && intent?.getBooleanExtra("friendsFeed", false) == true
        pendingFriendsFeedOwner = SocialPush.friendsFeedOwner(this, intent)
        pendingPricePromotions = pendingSocialInbox && intent?.getBooleanExtra("pricePromotions", false) == true
        pendingJuntos = SocialPush.juntosTarget(this, intent)
        if (intent?.getBooleanExtra("openCoverResults", false) == true) {
            pendingCoverResults = true
            intent?.removeExtra("openCoverResults")
        }
        releaseChannel = MethodChannel(engine.dartExecutor.binaryMessenger, "com.clara.miauboxd/app")
        releaseChannel?.setMethodCallHandler { call, result ->
                try {
                    when (call.method) {
                        "checkMiauyomiPresence" -> MiauyomiSearchHandoff.queryPresence(
                            this,
                            call.argument<String>("kind"),
                            call.argument<String>("value"),
                        ) { presence -> result.success(presence) }
                        "prepareMiauyomiLinkedOpen" -> MiauyomiSearchHandoff.queryLinkedOpen(
                            this,
                            call.argument<String>("link"),
                        ) { prepared -> result.success(prepared) }
                        "openMiauyomi" -> result.success(
                            MiauyomiSearchHandoff.dispatch(
                                this,
                                call.argument<String>("action"),
                                call.argument<String>("kind"),
                                call.argument<String>("value"),
                            ),
                        )
                        "publishHomeWidgets" -> {
                            MiauHomeWidget.publish(this, call.argument<String>("json") ?: "{}")
                            result.success(true)
                        }
                        "comicImportAvailableBytes" -> {
                            // Same filesystem as the private local comic DB and staging.
                            // StatFs requires no storage permission.
                            result.success(android.os.StatFs(noBackupFilesDir.absolutePath).availableBytes)
                        }
                        "processMetrics" -> {
                            val memory = android.os.Debug.MemoryInfo()
                            android.os.Debug.getMemoryInfo(memory)
                            val runtime = Runtime.getRuntime()
                            result.success(mapOf(
                                "cpuMs" to android.os.Process.getElapsedCpuTime(),
                                "elapsedMs" to android.os.SystemClock.elapsedRealtime(),
                                "cores" to runtime.availableProcessors(),
                                "pssKiB" to memory.totalPss,
                                "nativePssKiB" to memory.nativePss,
                                "dalvikPssKiB" to memory.dalvikPss,
                                "otherPssKiB" to memory.otherPss,
                                "nativeHeapBytes" to android.os.Debug.getNativeHeapAllocatedSize(),
                                "javaHeapBytes" to (runtime.totalMemory() - runtime.freeMemory())
                            ))
                        }
                        "verifyApk" -> {
                            val path = call.argument<String>("path")
                            result.success(path != null && verifyApk(path))
                        }
                        "notificationPermissionPromptState" -> result.success(notificationPermissionPromptState())
                        "requestNotifications" -> {
                            if (Build.VERSION.SDK_INT >= 33 &&
                                checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED) {
                                if (permissionResult != null) {
                                    result.success(false)
                                } else {
                                    permissionResult = result
                                    requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), 7302)
                                }
                            } else result.success(notificationsAllowed())
                        }
                        "openNotificationSettings" -> {
                            startActivity(Intent(android.provider.Settings.ACTION_APP_NOTIFICATION_SETTINGS).putExtra(android.provider.Settings.EXTRA_APP_PACKAGE, packageName))
                            result.success(true)
                        }
                        "canInstallApk" -> result.success(Build.VERSION.SDK_INT < 26 || packageManager.canRequestPackageInstalls())
                        "openInstallSettings" -> {
                            if (Build.VERSION.SDK_INT >= 26) startActivity(Intent(android.provider.Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES, Uri.parse("package:" + packageName)))
                            result.success(true)
                        }
                        "testNotification" -> result.success(testNotification())
                        "showCoverProgress" -> {
                            val done = (call.argument<Number>("done") ?: 0).toInt()
                            val total = (call.argument<Number>("total") ?: 0).toInt()
                            val detail = call.argument<String>("detail") ?: ""
                            result.success(showCoverProgressNotification(done, total, detail))
                        }
                        "finishCoverProgress" -> {
                            val canceled = call.argument<Boolean>("canceled") == true
                            val paused = call.argument<Boolean>("paused") == true
                            val summary = call.argument<String>("summary") ?: ""
                            result.success(finishCoverProgressNotification(summary, canceled, paused))
                        }
                        "cancelCoverProgress" -> {
                            cancelCoverProgressNotification()
                            result.success(true)
                        }
                        "consumeCoverResults" -> {
                            result.success(pendingCoverResults)
                            pendingCoverResults = false
                            intent?.removeExtra("openCoverResults")
                        }
                        "socialPushState" -> result.success(SocialPush.state(this))
                        "socialPushToken" -> SocialPush.token(this, result)
                        "socialPushBind" -> result.success(SocialPush.bind(this, call.argument<String>("owner") ?: "", call.argument<String>("device") ?: ""))
                        "socialPushClear" -> { SocialPush.clear(this); result.success(null) }
                        "consumeSocialDestination" -> {
                            val destination = if (!pendingSocialInbox) null else mapOf(
                                "weekly" to pendingSocialFeed,
                                "notice" to pendingSocialNotice,
                                "friends" to pendingFriendsFeed,
                                "owner" to pendingFriendsFeedOwner,
                                "promotions" to pendingPricePromotions,
                                "action" to pendingSocialFriendAction,
                                "juntos" to pendingJuntos,
                            )
                            pendingSocialInbox = false
                            pendingSocialNotice = null
                            pendingSocialFeed = false
                            pendingFriendsFeed = false
                            pendingFriendsFeedOwner = null
                            pendingPricePromotions = false
                            pendingSocialFriendAction = null
                            pendingJuntos = null
                            if (intent?.action == SocialPush.OPEN || intent?.action == SocialPush.FRIEND_ACTION) intent?.action = null
                            intent?.removeExtra("socialFeed")
                            intent?.removeExtra("socialNoticeEvent")
                            intent?.removeExtra("socialNoticeOwner")
                            intent?.removeExtra("socialNoticeDevice")
                            intent?.removeExtra("friendsFeed")
                            intent?.removeExtra("friendsFeedOwner")
                            intent?.removeExtra("friendsFeedDevice")
                            for (extra in listOf("juntosGroup", "juntosOwner", "juntosDevice")) intent?.removeExtra(extra)
                            intent?.removeExtra("pricePromotions")
                            result.success(destination)
                        }
                        "consumePricePromotions" -> {
                            result.success(pendingPricePromotions)
                            pendingPricePromotions = false
                            intent?.removeExtra("pricePromotions")
                        }
                        "consumeFriendsFeed" -> {
                            result.success(pendingFriendsFeed)
                            pendingFriendsFeed = false
                            intent?.removeExtra("friendsFeed")
                        }
                        "consumeSocialFeed" -> {
                            result.success(pendingSocialFeed)
                            pendingSocialFeed = false
                            intent?.removeExtra("socialFeed")
                        }
                        "consumeSocialFriendAction" -> {
                            result.success(pendingSocialFriendAction)
                            pendingSocialFriendAction = null
                        }
                        "consumeSocialInbox" -> {
                            result.success(pendingSocialInbox)
                            pendingSocialInbox = false
                            if (intent?.action == SocialPush.OPEN || intent?.action == SocialPush.FRIEND_ACTION) intent?.action = null
                        }
                        "scheduleWorkReminders" -> {
                            WorkReminderAlarms.replace(this, call.argument<String>("json") ?: "[]", call.argument<Boolean>("force") ?: false)
                            result.success(true)
                        }
                        "scheduleReleases" -> {
                            ReleaseAlarms.replace(this, call.argument<String>("json") ?: "[]")
                            result.success(true)
                        }
                        "consumeOAuthCallback" -> {
                            result.success(pendingOAuthCallback)
                            pendingOAuthCallback = null
                        }
                        "consumeSharedCsv" -> readSharedCsv(result)
                        "consumeWorkLink" -> {
                            result.success(pendingWorkLink)
                            pendingWorkLink = null
                        }
                        "consumeProfileHandle" -> {
                            result.success(pendingProfileHandle)
                            pendingProfileHandle = null
                        }
                        "consumeReadingWidgetEntry" -> {
                            result.success(pendingReadingWidgetEntry)
                            pendingReadingWidgetEntry = null
                            intent?.removeExtra("readingWidgetEntryId")
                        }
                        "consumeReleaseEntry" -> {
                            result.success(pendingReleaseEntry)
                            pendingReleaseEntry = null
                            intent?.removeExtra("releaseEntryId")
                        }
                        else -> result.notImplemented()
                    }
                } catch (e: Exception) {
                    result.error("ANDROID_SERVICE", "Não foi possível concluir a operação.", null)
                }
            }
    }

    private fun notificationsAllowed(): Boolean {
        val manager = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        return Build.VERSION.SDK_INT < 24 || manager.areNotificationsEnabled()
    }

    private fun notificationPermissionPromptState(): String {
        if (notificationsAllowed()) return "allowed"
        if (Build.VERSION.SDK_INT < 33 ||
            checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) == PackageManager.PERMISSION_GRANTED) {
            return "settings"
        }
        val denied = getPreferences(Context.MODE_PRIVATE).getBoolean("notificationPermissionDenied", false)
        return if (!denied || shouldShowRequestPermissionRationale(Manifest.permission.POST_NOTIFICATIONS)) {
            "request"
        } else {
            "settings"
        }
    }

    override fun onRequestPermissionsResult(code: Int, permissions: Array<out String>, results: IntArray) {
        super.onRequestPermissionsResult(code, permissions, results)
        if (code == 7302) {
            val decision = results.firstOrNull()
            if (decision != null) {
                getPreferences(Context.MODE_PRIVATE).edit()
                    .putBoolean("notificationPermissionDenied", decision != PackageManager.PERMISSION_GRANTED)
                    .apply()
            }
            permissionResult?.success(decision == PackageManager.PERMISSION_GRANTED && notificationsAllowed())
            permissionResult = null
        }
    }

    private fun testNotification(): Boolean {
        if (!notificationsAllowed()) return false
        if (Build.VERSION.SDK_INT >= 33 &&
            checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED) return false
        val manager = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        val sound = Uri.parse("android.resource://" + packageName + "/" + R.raw.miau_alerta)
        val builder = if (Build.VERSION.SDK_INT >= 26) {
            val channel = NotificationChannel(notificationChannel, "Lembretes Miauboxd", NotificationManager.IMPORTANCE_DEFAULT)
            channel.setSound(sound, AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_NOTIFICATION).build())
            channel.enableVibration(true)
            manager.createNotificationChannel(channel)
            if (manager.getNotificationChannel(notificationChannel).importance == NotificationManager.IMPORTANCE_NONE) return false
            Notification.Builder(this, notificationChannel)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(this).setSound(sound).setDefaults(Notification.DEFAULT_VIBRATE)
        }
        val open = PendingIntent.getActivity(this, 7303,
            Intent(this, MainActivity::class.java)
                .setAction("com.clara.miauboxd.OPEN_APP")
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
        manager.notify(7303, builder.setSmallIcon(R.drawable.ic_notification)
            .setLargeIcon(BitmapFactory.decodeResource(resources, R.drawable.ic_notification_large))
            .setContentTitle("Miau!").setContentText("As notificações do Miauboxd estão funcionando.")
            .setContentIntent(open).setAutoCancel(true).build())
        return true
    }

    private fun canPostNotifications(): Boolean {
        if (!notificationsAllowed()) return false
        return Build.VERSION.SDK_INT < 33 ||
            checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) == PackageManager.PERMISSION_GRANTED
    }

    private fun ensureCoverProgressChannel(manager: NotificationManager): Boolean {
        if (Build.VERSION.SDK_INT < 26) return true
        val channel = NotificationChannel(
            coverProgressChannel,
            "Busca de capas",
            NotificationManager.IMPORTANCE_LOW,
        ).apply {
            setSound(null, null)
            enableVibration(false)
            setShowBadge(false)
        }
        manager.createNotificationChannel(channel)
        return manager.getNotificationChannel(coverProgressChannel).importance != NotificationManager.IMPORTANCE_NONE
    }

    private fun coverResultsPendingIntent(requestCode: Int): PendingIntent =
        PendingIntent.getActivity(
            this,
            requestCode,
            Intent(this, MainActivity::class.java)
                .setAction("com.clara.miauboxd.OPEN_COVER_RESULTS")
                .putExtra("openCoverResults", true)
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )

    private fun showCoverProgressNotification(
        done: Int,
        total: Int,
        detail: String = "",
    ): Boolean {
        if (total <= 0 || !canPostNotifications()) return false
        val manager = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        if (!ensureCoverProgressChannel(manager)) return false
        val clampedDone = done.coerceIn(0, total)
        val contentText = detail.ifBlank { "$clampedDone de $total verificados" }
        val builder = if (Build.VERSION.SDK_INT >= 26) {
            Notification.Builder(this, coverProgressChannel)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(this)
        }
        manager.notify(
            7304,
            builder
                .setSmallIcon(R.drawable.ic_notification)
                .setContentTitle("Buscando capas de livros")
                .setContentText(contentText)
                .setProgress(total, clampedDone, false)
                .setOngoing(true)
                .setOnlyAlertOnce(true)
                .setContentIntent(coverResultsPendingIntent(7304))
                .build(),
        )
        return true
    }

    private fun cancelCoverProgressNotification() {
        val manager = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        manager.cancel(7304)
    }

    private fun finishCoverProgressNotification(
        summary: String,
        canceled: Boolean,
        paused: Boolean = false,
    ): Boolean {
        val manager = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        manager.cancel(7304)
        if (canceled || summary.isBlank() || !canPostNotifications()) return false
        if (!ensureCoverProgressChannel(manager)) return false
        val builder = if (Build.VERSION.SDK_INT >= 26) {
            Notification.Builder(this, coverProgressChannel)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(this)
        }
        manager.notify(
            7305,
            builder
                .setSmallIcon(R.drawable.ic_notification)
                .setContentTitle(
                    if (paused) "Busca de capas pausada" else "Busca de capas concluída",
                )
                .setContentText(summary)
                .setOngoing(false)
                .setAutoCancel(true)
                .setOnlyAlertOnce(true)
                .setContentIntent(coverResultsPendingIntent(7305))
                .build(),
        )
        return true
    }

    @Suppress("DEPRECATION")
    private fun verifyApk(path: String): Boolean {
        val file = File(path)
        if (!file.exists()) return false
        val flags = if (Build.VERSION.SDK_INT >= 28) PackageManager.GET_SIGNING_CERTIFICATES else PackageManager.GET_SIGNATURES
        val archive = packageManager.getPackageArchiveInfo(file.absolutePath, flags) ?: return false
        if (archive.packageName != packageName) return false
        val installed = packageManager.getPackageInfo(packageName, flags)
        fun signers(info: PackageInfo): Set<String> {
            val signatures = if (Build.VERSION.SDK_INT >= 28) info.signingInfo?.apkContentsSigners else info.signatures
            return signatures.orEmpty().map { it.toCharsString() }.toSet()
        }
        fun version(info: PackageInfo): Long = if (Build.VERSION.SDK_INT >= 28) info.longVersionCode else info.versionCode.toLong()
        val current = signers(installed)
        return current.isNotEmpty() && signers(archive) == current && version(archive) > version(installed)
    }
}
