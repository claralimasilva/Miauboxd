package com.clara.miauboxd

import android.app.AlarmManager
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.graphics.BitmapFactory
import android.media.AudioAttributes
import android.net.Uri
import android.os.Build
import org.json.JSONArray
import org.json.JSONObject

object ReleaseAlarms {
    private const val CHANNEL = "miauboxd_releases_v1"
    private const val EVE_CHANNEL = "miauboxd_release_eve_v1"
    private const val LEGACY_CHANNEL = "miauboxd_reminders_v1"

    private fun ensureChannels(context: Context) {
        if (Build.VERSION.SDK_INT < 26) return
        val manager = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        val old = manager.getNotificationChannel(LEGACY_CHANNEL)
        val sound = Uri.parse("android.resource://" + context.packageName + "/" + R.raw.miau_alerta)
        for ((id, name) in listOf(CHANNEL to "Lançamentos", EVE_CHANNEL to "Lembretes de véspera")) {
            if (manager.getNotificationChannel(id) != null) continue
            val channel = NotificationChannel(id, name, old?.importance ?: NotificationManager.IMPORTANCE_DEFAULT)
            channel.setSound(if (old == null) sound else old.sound,
                old?.audioAttributes ?: AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_NOTIFICATION).build())
            channel.enableVibration(old?.shouldVibrate() ?: true)
            manager.createNotificationChannel(channel)
        }
    }
    private const val ACTION = "com.clara.miauboxd.RELEASE"
    private var restoredFuture = false
    private fun prefs(context: Context) = context.getSharedPreferences("release_alarms", Context.MODE_PRIVATE)
    private fun alarm(context: Context) = context.getSystemService(Context.ALARM_SERVICE) as AlarmManager
    private fun uri(key: String) = Uri.Builder().scheme("miauboxd").authority("release").appendPath(key).build()

    private fun pending(context: Context, key: String): PendingIntent =
        PendingIntent.getBroadcast(context, 0, Intent(context, ReleaseReceiver::class.java)
            .setAction(ACTION).setData(uri(key)), PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)

    private fun rows(context: Context): JSONArray = JSONArray(prefs(context).getString("scheduled", "[]") ?: "[]")

    @Synchronized
    fun replace(context: Context, raw: String) {
        ensureChannels(context)
        val incoming = JSONArray(raw)
        val old = rows(context)
        val oldByKey = (0 until old.length()).map { old.getJSONObject(it) }.associateBy { it.getString("key") }
        val next = JSONArray()
        val now = System.currentTimeMillis()
        for (i in 0 until incoming.length()) {
            val row = incoming.getJSONObject(i)
            val key = row.getString("key")
            val at = row.getLong("at")
            // A past date can only recover an alarm that was already scheduled.
            if (at > now || (now - at <= 86400000L && oldByKey[key]?.optLong("at") == at)) {
                next.put(row)
            }
        }
        if (old.toString() == next.toString()) {
            // A force-stop/process restart may have removed system alarms.
            restore(context, dueOnly = restoredFuture)
            return
        }
        // Persist the authoritative list before cancelling alarms.
        check(prefs(context).edit().putString("scheduled", next.toString()).commit())
        val nextByKey = (0 until next.length()).map { next.getJSONObject(it) }.associateBy { it.getString("key") }
        val manager = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        for ((key, row) in oldByKey) {
            val replacement = nextByKey[key]
            if (replacement == null || replacement.getLong("at") != row.getLong("at")) {
                alarm(context).cancel(pending(context, key))
                manager.cancel(key, 7304)
            }
        }
        restore(context)
    }

    @Synchronized
    fun restore(context: Context, dueOnly: Boolean = false) {
        val rows = rows(context)
        for (i in 0 until rows.length()) {
            val row = rows.getJSONObject(i)
            val key = row.getString("key")
            val at = row.getLong("at")
            if (prefs(context).contains("sent:" + key)) continue
            val now = System.currentTimeMillis()
            if (at <= now) {
                // Recover a recently missed scheduled release after reboot,
                // update or a clock change. deliver() rechecks the age,
                // notification permission and channel before posting.
                if (now - at <= 86400000L) deliver(context, key)
                continue
            }
            if (dueOnly) continue
            val intent = pending(context, key)
            if (Build.VERSION.SDK_INT >= 23) {
                alarm(context).setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, at, intent)
            } else {
                alarm(context).set(AlarmManager.RTC_WAKEUP, at, intent)
            }
        }
        if (!dueOnly) restoredFuture = true
    }

    @Synchronized
    fun deliver(context: Context, key: String) {
        val rows = rows(context)
        var found: JSONObject? = null
        for (i in 0 until rows.length()) {
            val row = rows.getJSONObject(i)
            if (row.getString("key") == key) { found = row; break }
        }
        val row = found ?: return
        if (prefs(context).contains("sent:" + key)) return
        val now = System.currentTimeMillis()
        if (row.getLong("at") > now || now - row.getLong("at") > 86400000L) return
        val manager = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        if (Build.VERSION.SDK_INT >= 24 && !manager.areNotificationsEnabled()) return
        if (Build.VERSION.SDK_INT >= 33 && context.checkSelfPermission(android.Manifest.permission.POST_NOTIFICATIONS) != android.content.pm.PackageManager.PERMISSION_GRANTED) return
        val sound = Uri.parse("android.resource://" + context.packageName + "/" + R.raw.miau_alerta)
        val builder = if (Build.VERSION.SDK_INT >= 26) {
            ensureChannels(context)
            val selected = if (row.has("releaseAt")) EVE_CHANNEL else CHANNEL
            if (manager.getNotificationChannel(selected)?.importance == NotificationManager.IMPORTANCE_NONE) return
            Notification.Builder(context, selected)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(context).setSound(sound).setDefaults(Notification.DEFAULT_VIBRATE)
        }
        val open = PendingIntent.getActivity(context, 0, Intent(context, MainActivity::class.java)
            .setAction("com.clara.miauboxd.OPEN_RELEASE").setData(uri(key))
            .putExtra("releaseEntryId", row.getString("entryId"))
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
        val title = row.getString("title")
        val episode = row.getString("episode")
        val wholeWork = row.optBoolean("wholeWork")
        val advance = row.has("releaseAt")
        val message = if (advance && wholeWork) "$title tem lançamento previsto para amanhã."
            else if (advance) "$episode de $title tem estreia prevista para amanhã."
            else if (wholeWork) "$title tem lançamento previsto pelo catálogo."
            else "$episode de $title tem estreia prevista pelo catálogo."
        manager.notify(key, 7304, builder.setSmallIcon(R.drawable.ic_notification)
            .setLargeIcon(BitmapFactory.decodeResource(context.resources, R.drawable.ic_notification_large))
            .setContentTitle(if (advance) "Miau! Lançamento amanhã" else if (wholeWork) "Miau! Lançamento previsto" else "Miau! Novo episódio previsto").setContentText(message)
            .setStyle(Notification.BigTextStyle().bigText(message))
            .setContentIntent(open).setAutoCancel(true).build())
        prefs(context).edit().putLong("sent:" + key, now).apply()
    }
}

class ReleaseReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        when (intent.action) {
            Intent.ACTION_BOOT_COMPLETED, Intent.ACTION_MY_PACKAGE_REPLACED,
            Intent.ACTION_TIME_CHANGED, Intent.ACTION_TIMEZONE_CHANGED -> {
                try { ReleaseAlarms.restore(context) } finally { WorkReminderAlarms.restore(context) }
            }
            WorkReminderAlarms.ACTION -> intent.data?.lastPathSegment?.let {
                WorkReminderAlarms.deliver(context, it, intent.getLongExtra("at", 0))
            }
            "com.clara.miauboxd.RELEASE" -> intent.data?.lastPathSegment?.let { ReleaseAlarms.deliver(context, it) }
        }
    }
}
