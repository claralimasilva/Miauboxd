package com.clara.miauboxd

import android.Manifest
import android.app.AlarmManager
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.BitmapFactory
import android.media.AudioAttributes
import android.net.Uri
import android.os.Build
import org.json.JSONArray
import org.json.JSONObject
import java.util.Calendar

/** One alarm per work, rearmed after delivery. Independent of release alarms. */
object WorkReminderAlarms {
    const val ACTION = "com.clara.miauboxd.WORK_REMINDER"
    private const val CHANNEL = "miauboxd_reminders_v1"
    private fun prefs(context: Context) = context.getSharedPreferences("work_reminder_alarms", Context.MODE_PRIVATE)
    private fun alarm(context: Context) = context.getSystemService(Context.ALARM_SERVICE) as AlarmManager
    private fun manager(context: Context) = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
    private fun uri(id: String) = Uri.Builder().scheme("miauboxd").authority("work-reminder").appendPath(id).build()
    private fun rows(context: Context): List<JSONObject> {
        val array = JSONArray(prefs(context).getString("rows", "[]") ?: "[]")
        return (0 until array.length()).map { array.getJSONObject(it) }
    }
    private fun pending(context: Context, id: String, at: Long): PendingIntent =
        PendingIntent.getBroadcast(context, 0, Intent(context, ReleaseReceiver::class.java)
            .setAction(ACTION).setData(uri(id)).putExtra("at", at),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)

    @Synchronized
    fun replace(context: Context, raw: String, force: Boolean = false) {
        val next = JSONArray(raw)
        val previous = rows(context)
        val nextIds = (0 until next.length()).map { next.getJSONObject(it).getString("id") }.toSet()
        if (prefs(context).getString("rows", "[]") == next.toString()) {
            if (force || previous.any { prefs(context).getLong("at:${it.getString("id")}", 0) <= System.currentTimeMillis() }) restore(context)
            return
        }
        // Persist the new authoritative rows before cancelling old alarms.
        // A failed preference write must not silently disable reminders.
        check(prefs(context).edit().clear().putString("rows", next.toString()).commit())
        for (row in previous) {
            val id = row.getString("id")
            alarm(context).cancel(pending(context, id, 0))
            if (!nextIds.contains(id)) manager(context).cancel("work:$id", 7305)
        }
        restore(context)
    }

    private fun nextAt(row: JSONObject, now: Long): Long? {
        val rawDays = row.getJSONArray("weekdays")
        val days = (0 until rawDays.length()).map { rawDays.getInt(it) }.toSet()
        val hour = row.getInt("hour")
        val minute = row.getInt("minute")
        if (days.isEmpty() || days.any { it !in 1..7 } || hour !in 0..23 || minute !in 0..59) return null
        val start = Calendar.getInstance().apply { timeInMillis = now }
        for (offset in 0..7) {
            val candidate = (start.clone() as Calendar).apply {
                add(Calendar.DATE, offset)
                set(Calendar.HOUR_OF_DAY, hour)
                set(Calendar.MINUTE, minute)
                set(Calendar.SECOND, 0)
                set(Calendar.MILLISECOND, 0)
            }
            val iso = (candidate.get(Calendar.DAY_OF_WEEK) + 5) % 7 + 1
            if (iso in days && candidate.timeInMillis > now) return candidate.timeInMillis
        }
        return null
    }

    private fun schedule(context: Context, row: JSONObject, now: Long) {
        val id = row.getString("id")
        val at = nextAt(row, now) ?: return
        check(prefs(context).edit().putLong("at:$id", at).commit())
        val intent = pending(context, id, at)
        if (Build.VERSION.SDK_INT >= 23) {
            alarm(context).setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, at, intent)
        } else {
            alarm(context).set(AlarmManager.RTC_WAKEUP, at, intent)
        }
    }

    @Synchronized
    fun restore(context: Context) {
        val now = System.currentTimeMillis()
        for (row in rows(context)) {
            val id = row.getString("id")
            val at = prefs(context).getLong("at:$id", 0)
            // Recover only a previously persisted due alarm. deliver rearms
            // and checks the 24h window, so an old alarm cannot replay.
            if (at > 0 && at <= now) deliver(context, id, at)
            else schedule(context, row, now)
        }
    }

    @Synchronized
    fun deliver(context: Context, id: String, at: Long) {
        val row = rows(context).firstOrNull { it.getString("id") == id } ?: return
        if (at <= 0 || prefs(context).getLong("at:$id", 0) != at) return
        val now = System.currentTimeMillis()
        if (now < at) {
            schedule(context, row, now)
            return
        }
        // Rearm even if permission is denied, the channel is muted or delivery is late.
        schedule(context, row, now)
        if (now - at > 86400000L) return
        val manager = manager(context)
        if (Build.VERSION.SDK_INT >= 24 && !manager.areNotificationsEnabled()) return
        if (Build.VERSION.SDK_INT >= 33 && context.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED) return
        val sound = Uri.parse("android.resource://" + context.packageName + "/" + R.raw.miau_alerta)
        val builder = if (Build.VERSION.SDK_INT >= 26) {
            val channel = NotificationChannel(CHANNEL, "Lembretes Miauboxd", NotificationManager.IMPORTANCE_DEFAULT)
            channel.setSound(sound, AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_NOTIFICATION).build())
            channel.enableVibration(true)
            manager.createNotificationChannel(channel)
            if (manager.getNotificationChannel(CHANNEL).importance == NotificationManager.IMPORTANCE_NONE) return
            Notification.Builder(context, CHANNEL)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(context).setSound(sound).setDefaults(Notification.DEFAULT_VIBRATE)
        }
        val open = PendingIntent.getActivity(context, 0, Intent(context, MainActivity::class.java)
            .setAction("com.clara.miauboxd.OPEN_WORK_REMINDER").setData(uri(id))
            .putExtra("releaseEntryId", id)
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
        val title = row.getString("title")
        val message = if (row.optString("kind") == "game") "Que tal jogar $title?" else "Que tal assistir $title?"
        manager.notify("work:$id", 7305, builder.setSmallIcon(R.drawable.ic_notification)
            .setLargeIcon(BitmapFactory.decodeResource(context.resources, R.drawable.ic_notification_large))
            .setContentTitle("Miau! Hora do seu lembrete").setContentText(message)
            .setStyle(Notification.BigTextStyle().bigText(message))
            .setContentIntent(open).setAutoCancel(true).build())
    }
}
