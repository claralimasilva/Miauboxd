package com.clara.miauboxd

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.res.Configuration
import android.graphics.Color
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
        private fun prefs(context: Context) =
            context.getSharedPreferences("miauboxd_home_widgets", Context.MODE_PRIVATE)

        fun publish(context: Context, raw: String) {
            JSONObject(raw)
            prefs(context).edit().putString("snapshot", raw).apply()
            refreshAll(context)
        }

        fun refreshAll(context: Context) {
            val manager = AppWidgetManager.getInstance(context)
            for (provider in listOf(NextEpisodeWidget(), WeeklyReleasesWidget(),
                WorkProgressWidget(), GameAchievementsWidget())) {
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

    private fun render(context: Context, manager: AppWidgetManager, id: Int, step: Int = 0) {
        val data = try {
            JSONObject(prefs(context).getString("snapshot", "{}") ?: "{}")
        } catch (_: Exception) { JSONObject() }
        val array = data.optJSONArray(kind) ?: JSONArray()
        val now = System.currentTimeMillis()
        val rows = (0 until array.length()).mapNotNull { array.optJSONObject(it) }
            .filter { kind != "week" || it.optLong("at") in now..(now + 7L * 86400000L) }
        val saved = prefs(context).getString("selected:$id", "")
        val index = rows.indexOfFirst { it.optString("id") == saved }.coerceAtLeast(0)
        val row = if (rows.isEmpty()) null else rows[Math.floorMod(index + step, rows.size)]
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
        val views = RemoteViews(context.packageName, R.layout.miau_home_widget)
        views.setInt(R.id.widget_root, "setBackgroundResource", background)
        for (view in intArrayOf(R.id.widget_heading, R.id.widget_title, R.id.widget_detail,
            R.id.widget_previous, R.id.widget_next)) views.setTextColor(view, text)
        views.setTextViewText(R.id.widget_heading, heading)
        views.setTextViewText(R.id.widget_title, row?.optString("title") ?: "Sem obras")
        val detail = if (row == null) "Abra o Miauboxd" else if (kind == "week")
            row.optString("detail") + " · " + SimpleDateFormat("dd/MM", Locale.getDefault()).format(Date(row.optLong("at")))
            else row.optString("detail")
        views.setTextViewText(R.id.widget_detail, detail)
        val options = manager.getAppWidgetOptions(id)
        val height = options.getInt(AppWidgetManager.OPTION_APPWIDGET_MIN_HEIGHT, 40)
        val width = options.getInt(AppWidgetManager.OPTION_APPWIDGET_MIN_WIDTH, 110)
        views.setViewVisibility(R.id.widget_heading, if (height < 65) View.GONE else View.VISIBLE)
        views.setViewVisibility(R.id.widget_cat, if (width < 180) View.GONE else View.VISIBLE)
        views.setViewVisibility(R.id.widget_progress, if (height >= 85 && row?.has("percent") == true) View.VISIBLE else View.GONE)
        views.setProgressBar(R.id.widget_progress, 100, row?.optInt("percent") ?: 0, false)
        views.setViewVisibility(R.id.widget_previous, if (rows.size > 1 && width >= 180) View.VISIBLE else View.GONE)
        views.setViewVisibility(R.id.widget_next, if (rows.size > 1) View.VISIBLE else View.GONE)
        for ((button, direction) in listOf(R.id.widget_previous to -1, R.id.widget_next to 1)) {
            val cycle = Intent(context, javaClass).setAction("com.clara.miauboxd.WIDGET_CYCLE")
                .setData(Uri.parse("miauboxd://widget/$id/$direction"))
                .putExtra(AppWidgetManager.EXTRA_APPWIDGET_ID, id).putExtra("step", direction)
            views.setOnClickPendingIntent(button, PendingIntent.getBroadcast(context, 0, cycle,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE))
        }
        val open = Intent(context, MainActivity::class.java)
            .setAction("com.clara.miauboxd.OPEN_WIDGET")
            .setData(Uri.parse("miauboxd://widget/open/$id"))
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP)
        if (row != null) open.putExtra("releaseEntryId", row.optString("id"))
        val pending = PendingIntent.getActivity(context, 0, open,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
        views.setOnClickPendingIntent(R.id.widget_content, pending)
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
