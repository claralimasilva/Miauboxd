package com.clara.miauboxd

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.res.Configuration
import android.graphics.Color
import android.graphics.BitmapFactory
import android.graphics.Bitmap
import android.util.TypedValue
import java.net.URL
import java.io.File
import java.util.concurrent.Executors
import android.app.Activity
import android.app.AlertDialog
import android.net.Uri
import android.os.Bundle
import android.view.View
import android.widget.RemoteViews
import org.json.JSONObject
import org.json.JSONArray
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale

abstract class MiauHomeWidget : AppWidgetProvider() {
    abstract val kind: String
    abstract val heading: String

    companion object {
        internal fun prefs(context: Context) =
            context.getSharedPreferences("miauboxd_home_widgets", Context.MODE_PRIVATE)

        private val imageWorker = Executors.newSingleThreadExecutor()
        private val loading = mutableSetOf<String>()
        private val failedAt = linkedMapOf<String, Long>()
        internal fun imageFile(context: Context, url: String): File = File(context.cacheDir, "widget-" + java.security.MessageDigest.getInstance("SHA-256").digest(url.toByteArray()).joinToString("") { "%02x".format(it) } + ".png")
        private fun fetchImage(context: Context, url: String) {
            if (!url.startsWith("https://") || imageFile(context, url).exists()) return
            synchronized(loading) {
                val previousFailure = failedAt[url]
                if (previousFailure != null && android.os.SystemClock.elapsedRealtime() - previousFailure < 300000L) return
                if (loading.size >= 16 || !loading.add(url)) return
            }
            imageWorker.execute {
                var success = false
                var connection: java.net.HttpURLConnection? = null
                var temporary: File? = null
                try {
                    val http = URL(url).openConnection() as java.net.HttpURLConnection
                    connection = http
                    http.connectTimeout = 5000
                    http.readTimeout = 5000
                    http.instanceFollowRedirects = false
                    if (http.responseCode != 200) return@execute
                    val bytes = http.inputStream.use { input ->
                        val out = java.io.ByteArrayOutputStream()
                        val buffer = ByteArray(8192)
                        while (true) {
                            val count = input.read(buffer)
                            if (count < 0) break
                            if (out.size() + count > 4 * 1024 * 1024) throw java.io.IOException("Image too large")
                            out.write(buffer, 0, count)
                        }
                        out.toByteArray()
                    }
                    val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
                    BitmapFactory.decodeByteArray(bytes, 0, bytes.size, bounds)
                    if (bounds.outWidth <= 0 || bounds.outHeight <= 0) return@execute
                    var sample = 1
                    while (maxOf(bounds.outWidth, bounds.outHeight) / sample > 640) sample *= 2
                    val bitmap = BitmapFactory.decodeByteArray(bytes, 0, bytes.size, BitmapFactory.Options().apply { inSampleSize = sample }) ?: return@execute
                    try {
                        val destination = imageFile(context, url)
                        val part = File.createTempFile("widget-part-", ".tmp", context.cacheDir)
                        temporary = part
                        val written = part.outputStream().use { bitmap.compress(Bitmap.CompressFormat.PNG, 100, it) }
                        if (!written || !part.renameTo(destination)) return@execute
                        success = true
                    } finally { bitmap.recycle() }
                    context.cacheDir.listFiles()?.filter { it.name.startsWith("widget-") && it.name.endsWith(".png") }?.sortedByDescending { it.lastModified() }?.drop(40)?.forEach { it.delete() }
                    refreshAll(context)
                } catch (_: Exception) { }
                finally {
                    connection?.disconnect()
                    temporary?.delete()
                    synchronized(loading) {
                        loading.remove(url)
                        if (success) failedAt.remove(url)
                        else {
                            failedAt[url] = android.os.SystemClock.elapsedRealtime()
                            while (failedAt.size > 100) failedAt.remove(failedAt.keys.first())
                        }
                    }
                }
            }
        }
        fun publish(context: Context, raw: String) {
            JSONObject(raw)
            prefs(context).edit().putString("snapshot", raw).apply()
            refreshAll(context)
        }

        fun refreshAll(context: Context) {
            val manager = AppWidgetManager.getInstance(context)
            for (provider in listOf(NextEpisodeWidget(), WeeklyReleasesWidget(),
                WorkProgressWidget(), GameAchievementsWidget(), ReadingNowWidget())) {
                val ids = manager.getAppWidgetIds(ComponentName(context, provider.javaClass))
                provider.onUpdate(context, manager, ids)
            }
        }
    }

    override fun onUpdate(context: Context, manager: AppWidgetManager, ids: IntArray) {
        for (id in ids) render(context, manager, id)
    }

    override fun onAppWidgetOptionsChanged(context: Context, manager: AppWidgetManager,
        id: Int, options: Bundle) {
        render(context, manager, id)
    }

    override fun onDeleted(context: Context, ids: IntArray) {
        val edit = prefs(context).edit()
        for (id in ids) edit.remove("selected:$id")
        edit.apply()
    }

    override fun onReceive(context: Context, intent: Intent) {
        super.onReceive(context, intent)
        if (intent.action == Intent.ACTION_MY_PACKAGE_REPLACED) {
            refreshAll(context)
            return
        }
        if (intent.action != "com.clara.miauboxd.WIDGET_CYCLE") return
        val id = intent.getIntExtra(AppWidgetManager.EXTRA_APPWIDGET_ID, -1)
        val manager = AppWidgetManager.getInstance(context)
        if (!manager.getAppWidgetIds(ComponentName(context, javaClass)).contains(id)) return
        render(context, manager, id, intent.getIntExtra("step", 0))
    }

    protected open fun render(context: Context, manager: AppWidgetManager, id: Int, step: Int = 0) {
        val data = try {
            JSONObject(prefs(context).getString("snapshot", "{}") ?: "{}")
        } catch (_: Exception) { JSONObject() }
        val array = data.optJSONArray(kind) ?: JSONArray()
        val now = System.currentTimeMillis()
        val rows = (0 until array.length()).mapNotNull { array.optJSONObject(it) }
            .filter { kind != "week" || it.optLong("at") in now..(now + 7L * 86400000L) }
        val saved = prefs(context).getString("selected:$id", "")
        val index = rows.indexOfFirst { it.optString("id") == saved }.coerceAtLeast(0)
        val row = if (rows.isEmpty()) null else if (!saved.isNullOrEmpty()) rows.firstOrNull { it.optString("id") == saved } else rows[index]
        if (row != null) prefs(context).edit().putString("selected:$id", row.optString("id")).apply()

        val dark = context.resources.configuration.uiMode and Configuration.UI_MODE_NIGHT_MASK ==
            Configuration.UI_MODE_NIGHT_YES
        val theme = data.optString("theme")
        val background = when (theme) {
            "lavender" -> if (dark) R.drawable.widget_lavender_dark else R.drawable.widget_lavender
            "mint" -> if (dark) R.drawable.widget_mint_dark else R.drawable.widget_mint
            else -> if (dark) R.drawable.widget_rose_dark else R.drawable.widget_rose
        }
        val text = Color.parseColor(if (dark) "#FFF4F8" else "#432C39")
        val options = manager.getAppWidgetOptions(id)
        val height = options.getInt(AppWidgetManager.OPTION_APPWIDGET_MIN_HEIGHT, 40)
        val width = options.getInt(AppWidgetManager.OPTION_APPWIDGET_MIN_WIDTH, 110)
        val large = height >= 100
        val art = row?.optString("episodeImage").orEmpty().ifBlank { row?.optString("image").orEmpty() }
        val bitmap = if (art.startsWith("https://")) {
            val file = imageFile(context, art)
            if (file.exists()) BitmapFactory.decodeFile(file.absolutePath) else null
        } else null
        val portrait = bitmap != null && bitmap.height > bitmap.width
        val layout = when {
            large && portrait && width >= 180 -> R.layout.miau_home_widget_portrait
            large -> R.layout.miau_home_widget_large
            else -> R.layout.miau_home_widget
        }
        val views = RemoteViews(context.packageName, layout)
        views.setInt(R.id.widget_root, "setBackgroundResource", background)
        for (view in intArrayOf(R.id.widget_heading, R.id.widget_title, R.id.widget_detail,
            R.id.widget_settings)) views.setTextColor(view, text)
        views.setTextViewText(R.id.widget_heading, heading)
        views.setTextViewText(R.id.widget_title, row?.optString("title") ?: "Sem obras")
        val detail = if (row == null) "Abra o Miauboxd" else if (kind == "week")
            row.optString("detail") + " · " + SimpleDateFormat("dd/MM", Locale.getDefault()).format(Date(row.optLong("at")))
            else listOf(row.optString("detail"), row.optString("episodeTitle")).filter { it.isNotBlank() }.joinToString(" · ")
        views.setTextViewText(R.id.widget_detail, detail)
        views.setViewVisibility(R.id.widget_heading, if (height < 55) View.GONE else View.VISIBLE)
        views.setViewVisibility(R.id.widget_progress, if (row?.has("percent") == true && height >= 55) View.VISIBLE else View.GONE)
        views.setProgressBar(R.id.widget_progress, 100, row?.optInt("percent") ?: 0, false)
        views.setTextViewTextSize(R.id.widget_title, TypedValue.COMPLEX_UNIT_SP, if (large) 18f else if (width < 150) 12f else 14f)
        views.setImageViewResource(R.id.widget_cat, R.drawable.ic_notification_large)
        if (bitmap != null) views.setImageViewBitmap(R.id.widget_cat, bitmap)
        else if (art.startsWith("https://")) fetchImage(context.applicationContext, art)
        views.setInt(R.id.widget_settings, "setBackgroundResource", if (dark) R.drawable.widget_settings_dark else R.drawable.widget_settings_light)
        val configure = Intent(context, WidgetChoiceActivity::class.java)
            .setData(Uri.parse("miauboxd://widget/configure/$id"))
            .putExtra(AppWidgetManager.EXTRA_APPWIDGET_ID, id).putExtra("kind", kind)
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        val configPending = PendingIntent.getActivity(context, 0, configure,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
        views.setOnClickPendingIntent(R.id.widget_settings, configPending)
        views.setOnClickPendingIntent(R.id.widget_cat, configPending)
        val open = Intent(context, MainActivity::class.java)
            .setAction("com.clara.miauboxd.OPEN_WIDGET")
            .setData(Uri.parse("miauboxd://widget/open/$id"))
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP)
        if (row != null) open.putExtra("releaseEntryId", row.optString("id"))
        val pending = PendingIntent.getActivity(context, 0, open,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
        views.setOnClickPendingIntent(R.id.widget_content, if (row == null) configPending else pending)
        manager.updateAppWidget(id, views)
    }
}

class NextEpisodeWidget : MiauHomeWidget() {
    override val kind = "episode"
    override val heading = "Próximo episódio"
}
class WeeklyReleasesWidget : MiauHomeWidget() {
    override val kind = "week"
    override val heading = "Próximos 7 dias"
}
class WorkProgressWidget : MiauHomeWidget() {
    override val kind = "progress"
    override val heading = "Meu progresso"
}
class GameAchievementsWidget : MiauHomeWidget() {
    override val kind = "achievements"
    override val heading = "Conquistas"
}

class ReadingNowWidget : MiauHomeWidget() {
    override val kind = "reading"
    override val heading = "Lendo agora"

    override fun render(context: Context, manager: AppWidgetManager, id: Int, step: Int) {
        val row = try {
            JSONObject(MiauHomeWidget.prefs(context).getString("snapshot", "{}") ?: "{}").optJSONObject(kind)
        } catch (_: Exception) { null }
        val dark = context.resources.configuration.uiMode and Configuration.UI_MODE_NIGHT_MASK ==
            Configuration.UI_MODE_NIGHT_YES
        val text = Color.parseColor(if (dark) "#FFF0E3" else "#482C29")
        val views = RemoteViews(context.packageName, R.layout.miau_reading_widget)
        views.setInt(R.id.reading_root, "setBackgroundResource",
            if (dark) R.drawable.widget_reading_dark else R.drawable.widget_reading_light)
        for (view in intArrayOf(R.id.reading_heading, R.id.reading_title,
            R.id.reading_author, R.id.reading_detail)) views.setTextColor(view, text)
        views.setTextViewText(R.id.reading_heading, heading)
        views.setTextViewText(R.id.reading_title, row?.optString("title") ?: "Nenhum livro em leitura")
        val author = row?.optString("author").orEmpty()
        views.setTextViewText(R.id.reading_author, author)
        views.setViewVisibility(R.id.reading_author, if (author.isBlank()) View.GONE else View.VISIBLE)
        views.setTextViewText(R.id.reading_detail, row?.optString("detail") ?: "Abra o Miauboxd")
        views.setViewVisibility(R.id.reading_progress, if (row?.has("percent") == true) View.VISIBLE else View.GONE)
        views.setProgressBar(R.id.reading_progress, 100, row?.optInt("percent")?.coerceIn(0, 100) ?: 0, false)
        val art = row?.optString("image").orEmpty()
        val bitmap = if (art.startsWith("https://")) {
            val file = MiauHomeWidget.imageFile(context, art)
            if (file.isFile) BitmapFactory.decodeFile(file.absolutePath,
                BitmapFactory.Options().apply { inSampleSize = 2 }) else null
        } else null
        views.setImageViewResource(R.id.reading_cover, R.drawable.ic_notification_large)
        if (bitmap != null) views.setImageViewBitmap(R.id.reading_cover, bitmap)
        val open = Intent(context, MainActivity::class.java)
            .setAction("com.clara.miauboxd.OPEN_WIDGET")
            .setData(Uri.parse("miauboxd://widget/reading/$id"))
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP)
        if (row != null) open.putExtra("readingWidgetEntryId", row.optString("id"))
        val pending = PendingIntent.getActivity(context, 0, open,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
        views.setOnClickPendingIntent(R.id.reading_root, pending)
        manager.updateAppWidget(id, views)
    }
}

class WidgetChoiceActivity : Activity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val id = intent.getIntExtra(AppWidgetManager.EXTRA_APPWIDGET_ID, -1)
        val kind = intent.getStringExtra("kind") ?: ""
        val manager = AppWidgetManager.getInstance(this)
        val info = manager.getAppWidgetInfo(id)
        if (info == null || info.provider.packageName != packageName) { finish(); return }
        val prefs = MiauHomeWidget.prefs(this)
        val array = try { JSONObject(prefs.getString("snapshot", "{}") ?: "{}").optJSONArray(kind) ?: JSONArray() } catch (_: Exception) { JSONArray() }
        val now = System.currentTimeMillis()
        val rows = (0 until array.length()).mapNotNull { array.optJSONObject(it) }
            .filter { kind != "week" || it.optLong("at") in now..(now + 7L * 86400000L) }
        if (rows.isEmpty()) {
            AlertDialog.Builder(this).setTitle("Escolher obra").setMessage("Nenhuma obra disponível. Abra o Miauboxd para atualizar a biblioteca.")
                .setPositiveButton("Fechar") { _, _ -> finish() }.setOnCancelListener { finish() }.show()
            return
        }
        val selected = rows.indexOfFirst { it.optString("id") == prefs.getString("selected:$id", "") }
        AlertDialog.Builder(this).setTitle("Escolher obra")
            .setSingleChoiceItems(rows.map { it.optString("title") }.toTypedArray(), selected) { dialog, position ->
                prefs.edit().putString("selected:$id", rows[position].optString("id")).apply()
                MiauHomeWidget.refreshAll(this)
                dialog.dismiss()
                finish()
            }.setNegativeButton("Cancelar") { _, _ -> finish() }.setOnCancelListener { finish() }.show()
    }
}
