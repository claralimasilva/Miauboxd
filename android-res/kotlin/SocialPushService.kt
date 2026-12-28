package com.clara.miauboxd

import android.Manifest
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.media.AudioAttributes
import android.net.Uri
import android.os.Build
import com.google.firebase.FirebaseApp
import com.google.firebase.messaging.FirebaseMessaging
import com.google.firebase.messaging.FirebaseMessagingService
import com.google.firebase.messaging.RemoteMessage
import io.flutter.plugin.common.MethodChannel
import java.util.UUID

/** Data-only FCM: verify the local account before showing a generic notice. */
object SocialPush {
    const val OPEN = "com.clara.miauboxd.OPEN_SOCIAL_INBOX"
    const val FRIEND_ACTION = "com.clara.miauboxd.SOCIAL_FRIEND_ACTION"
    private const val TICKET_PREFIX = "friend_action:"
    private val uuid = Regex("^[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}$")
    private val juntosEvent = Regex("^juntos:([a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}):[0-9]{1,18}$")
    const val CHANNEL = "miauboxd_social_v1"
    private fun prefs(c: Context) = c.getSharedPreferences("miau_social_push", Context.MODE_PRIVATE)
    private fun manager(c: Context) = c.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
    private fun configured(c: Context): Boolean = try {
        FirebaseApp.getApps(c).isNotEmpty() || FirebaseApp.initializeApp(c) != null
    } catch (_: Exception) { false }

    fun allowed(c: Context): Boolean =
        (Build.VERSION.SDK_INT < 24 || manager(c).areNotificationsEnabled()) &&
        (Build.VERSION.SDK_INT < 33 || c.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) == PackageManager.PERMISSION_GRANTED)

    private val categories = linkedMapOf(
        "followers" to "Seguidores e solicitações",
        "friends" to "Pedidos de amizade",
        "friend_activity" to "Atividades de amigos",
        "juntos" to "Convites do Juntos",
        "likes" to "Curtidas",
        "replies" to "Respostas",
        "mentions" to "Menções",
        "weekly" to "Resumo semanal de atividades",
        "promotions" to "Promoções de jogos"
    )
    private fun channelId(category: String) = "miauboxd_social_${category}_v1"
    private fun category(kind: String?) = when (kind) {
        "0", "1", "2" -> "followers"
        "3" -> "likes"
        "4" -> "replies"
        "5" -> "mentions"
        "6" -> "weekly"
        "7" -> "promotions"
        "8" -> "friends"
        "9" -> "friend_activity"
        "10" -> "juntos"
        else -> null
    }
    private fun ensureChannel(c: Context) {
        if (Build.VERSION.SDK_INT < 26) return
        val m = manager(c)
        val old = m.getNotificationChannel(CHANNEL)
        val sound = Uri.parse("android.resource://" + c.packageName + "/" + R.raw.miau_alerta)
        for ((key, name) in categories) {
            val id = channelId(key)
            if (m.getNotificationChannel(id) != null) continue
            // Promotions are a separate user-controlled channel, not a copy of
            // the legacy social mute preference.
            val previous = if (key == "promotions") null else old
            val channel = NotificationChannel(id, name, previous?.importance ?: NotificationManager.IMPORTANCE_DEFAULT)
            channel.setSound(if (previous == null) sound else previous.sound,
                previous?.audioAttributes ?: AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_NOTIFICATION).build())
            channel.enableVibration(previous?.shouldVibrate() ?: true)
            m.createNotificationChannel(channel)
        }
    }

    fun channelAllowed(c: Context): Boolean {
        if (Build.VERSION.SDK_INT < 26) return true
        ensureChannel(c)
        // All push categories may use the same token. An individually muted
        // channel remains muted; do not reject a device with only prices on.
        return categories.keys.any { manager(c).getNotificationChannel(channelId(it))?.importance != NotificationManager.IMPORTANCE_NONE }
    }

    fun state(c: Context): Map<String, Any?> = mapOf(
        "configured" to configured(c), "allowed" to allowed(c),
        "channelAllowed" to channelAllowed(c),
        "owner" to prefs(c).getString("owner", null),
        "device" to prefs(c).getString("device", null)
    )

    fun token(c: Context, result: MethodChannel.Result) {
        if (!configured(c)) { result.error("firebase_config", "Firebase unavailable", null); return }
        if (!allowed(c)) { result.error("permission", "Notifications disabled", null); return }
        ensureChannel(c)
        if (!channelAllowed(c)) { result.error("channel", "Social channel disabled", null); return }
        val messaging = FirebaseMessaging.getInstance()
        val device = prefs(c).getString("device", null) ?: UUID.randomUUID().toString().also {
            check(prefs(c).edit().putString("device", it).commit())
        }
        messaging.isAutoInitEnabled = true
        messaging.token.addOnCompleteListener { task ->
            if (task.isSuccessful) result.success(mapOf("device" to device, "token" to task.result))
            else result.error("firebase_token", "Could not obtain FCM token", null)
        }
    }

    data class Binding(val owner: String, val device: String)

    /** The account confirmed for this device, only while notices can be shown. */
    @Synchronized
    fun binding(c: Context): Binding? {
        val owner = prefs(c).getString("owner", null) ?: return null
        val device = prefs(c).getString("device", null) ?: return null
        return if (allowed(c) && channelAllowed(c)) Binding(owner, device) else null
    }

    @Synchronized
    fun bind(c: Context, owner: String, device: String): Boolean {
        if (prefs(c).getString("device", null) != device || !allowed(c) || !channelAllowed(c)) return false
        return prefs(c).edit().putString("owner", owner).commit()
    }

    @Synchronized
    fun clear(c: Context) {
        // Reject already queued messages immediately, even when offline.
        val hadRegistration = prefs(c).contains("device") || prefs(c).contains("owner")
        val local = prefs(c)
        val edit = local.edit().remove("owner").remove("device").remove("seen")
        for (key in local.all.keys) if (key.startsWith(TICKET_PREFIX)) edit.remove(key)
        check(edit.commit())
        SocialPushTokenJob.cancel(c)
        if (Build.VERSION.SDK_INT >= 23) {
            for (notice in manager(c).activeNotifications) {
                if (notice.tag?.startsWith("social:") == true) manager(c).cancel(notice.tag, notice.id)
            }
        } else manager(c).cancel("social", 7306)
        if (hadRegistration && configured(c)) {
            val messaging = FirebaseMessaging.getInstance()
            messaging.isAutoInitEnabled = false
            messaging.deleteToken()
        }
    }

    /** An exported Activity may receive arbitrary intents. Only a one-use ticket
     * issued by this process for the currently bound account and device can act. */
    @Synchronized
    fun consumeFriendAction(c: Context, intent: Intent?): Map<String, String>? {
        if (intent?.action != FRIEND_ACTION) return null
        val uri = intent.data ?: return null
        if (uri.scheme != "miauboxd" || uri.host != "friend-action" ||
            uri.query != null || uri.fragment != null || uri.pathSegments.size != 1) return null
        val token = uri.pathSegments.single()
        if (!uuid.matches(token)) return null
        val local = prefs(c)
        val key = TICKET_PREFIX + token
        val parts = local.getString(key, null)?.split('|') ?: return null
        if (!local.edit().remove(key).commit() || parts.size != 5) return null
        val (owner, device, request, action, expiry) = parts
        val lock = c.getSystemService(Context.KEYGUARD_SERVICE) as? android.app.KeyguardManager
        if ((Build.VERSION.SDK_INT >= 22 && lock?.isDeviceLocked == true) ||
            owner != local.getString("owner", null) ||
            device != local.getString("device", null) ||
            !uuid.matches(request) ||
            action !in setOf("accept", "decline") ||
            (expiry.toLongOrNull() ?: 0) <= System.currentTimeMillis() / 1000) return null
        manager(c).cancel("social:friend:" + request, 7306)
        return mapOf("owner" to owner, "request" to request, "action" to action)
    }

    private fun friendAction(c: Context, owner: String, device: String, request: String,
        action: String, expiry: Long, label: String): Notification.Action? {
        if (Build.VERSION.SDK_INT < 23) return null
        val local = prefs(c)
        val now = System.currentTimeMillis() / 1000
        val editor = local.edit()
        val tickets = local.all.entries.filter { it.key.startsWith(TICKET_PREFIX) }
        for (entry in tickets) {
            val keyExpiry = (entry.value as? String)?.substringAfterLast('|')?.toLongOrNull() ?: 0
            if (keyExpiry <= now || tickets.size >= 120) editor.remove(entry.key)
        }
        val token = UUID.randomUUID().toString()
        if (!editor.putString(TICKET_PREFIX + token, listOf(owner, device, request, action, expiry).joinToString("|")).commit()) return null
        val pending = PendingIntent.getActivity(c, 7311, Intent(c, MainActivity::class.java)
            .setAction(FRIEND_ACTION)
            .setData(Uri.parse("miauboxd://friend-action/" + token))
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_ONE_SHOT)
        val builder = Notification.Action.Builder(
            android.graphics.drawable.Icon.createWithResource(c, R.drawable.ic_notification), label, pending)
        if (Build.VERSION.SDK_INT >= 31) builder.setAuthenticationRequired(true)
        return builder.build()
    }

    fun friendsFeedOwner(c: Context, incoming: Intent?): String? {
        if (incoming?.action != OPEN || !incoming.getBooleanExtra("friendsFeed", false)) return null
        val owner = incoming.getStringExtra("friendsFeedOwner") ?: return null
        val device = incoming.getStringExtra("friendsFeedDevice") ?: return null
        return owner.takeIf { prefs(c).getString("owner", null) == owner && prefs(c).getString("device", null) == device }
    }

    /** The invitation to open, only for the account and device it was sent to. */
    fun juntosTarget(c: Context, incoming: Intent?): Map<String, String>? {
        if (incoming?.action != OPEN) return null
        val group = incoming.getStringExtra("juntosGroup")?.takeIf { uuid.matches(it) } ?: return null
        val owner = incoming.getStringExtra("juntosOwner") ?: return null
        val device = incoming.getStringExtra("juntosDevice") ?: return null
        if (prefs(c).getString("owner", null) != owner || prefs(c).getString("device", null) != device) return null
        return mapOf("owner" to owner, "group" to group)
    }

    fun socialNoticeTarget(c: Context, incoming: Intent?): Map<String, String>? {
        if (incoming?.action != OPEN) return null
        val event = incoming.getStringExtra("socialNoticeEvent") ?: return null
        if (!(event.startsWith("notice:") && uuid.matches(event.removePrefix("notice:"))) &&
            !Regex("^like:[0-9]{1,9}$").matches(event)) return null
        val owner = incoming.getStringExtra("socialNoticeOwner") ?: return null
        val device = incoming.getStringExtra("socialNoticeDevice") ?: return null
        if (prefs(c).getString("owner", null) != owner ||
            prefs(c).getString("device", null) != device) return null
        return mapOf("owner" to owner, "event" to event)
    }

    @Synchronized
    fun deliver(c: Context, data: Map<String, String>) {
        if (data["type"] != "miauboxd_social" || !allowed(c)) return
        if (data["target_type"] == "post" || !data["post_id"].isNullOrBlank()) return
        val owner = prefs(c).getString("owner", null) ?: return
        val device = prefs(c).getString("device", null) ?: return
        if (data["recipient"] != owner || data["device"] != device) return
        val event = data["event"] ?: return
        if (!Regex("^[a-zA-Z0-9:_-]{1,100}$").matches(event)) return
        val expiration = data["expires"]?.toLongOrNull() ?: return
        val now = System.currentTimeMillis() / 1000
        if (expiration <= now || expiration > now + 3600) return
        val seen = prefs(c).getStringSet("seen", emptySet())!!.toMutableSet()
        if (event in seen) return
        val friendsFeed = data["kind"] == "9"
        if (friendsFeed && (!Regex("friends-feed:[A-Za-z0-9_-]{43}").matches(event) || expiration > now + 900)) return
        val sound = Uri.parse("android.resource://" + c.packageName + "/" + R.raw.miau_alerta)
        val builder = if (Build.VERSION.SDK_INT >= 26) {
            ensureChannel(c)
            val selected = category(data["kind"]) ?: return
            val channel = channelId(selected)
            if (manager(c).getNotificationChannel(channel)?.importance == NotificationManager.IMPORTANCE_NONE) return
            Notification.Builder(c, channel)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(c).setSound(sound).setDefaults(Notification.DEFAULT_VIBRATE)
        }
        val message = when (data["kind"]) {
            "0" -> "Você recebeu uma solicitação para seguir."
            "1" -> "Você recebeu um novo seguidor."
            "2" -> "Uma solicitação foi aceita."
            "3" -> "Você recebeu novas curtidas."
            "4" -> "Você recebeu uma resposta."
            "5" -> "Você recebeu uma menção."
            "6" -> "Tem novidades de quem você segue. Veja as atividades."
            "7" -> "Há uma novidade de preço na sua lista Quero jogar. Confira no Miauboxd."
            "8" -> "Você recebeu um pedido de amizade."
            "9" -> "Tem atividade nova dos seus amigos. Confira no Miauboxd."
            "10" -> "Você recebeu um convite no Juntos."
            else -> return
        }
        if (data["kind"] == "8") {
            val request = event.removePrefix("friend:")
            if (!event.startsWith("friend:") || !uuid.matches(request)) return
            friendAction(c, owner, device, request, "accept", expiration, "Aceitar")?.let { builder.addAction(it) }
            friendAction(c, owner, device, request, "decline", expiration, "Recusar")?.let { builder.addAction(it) }
        }
        val juntos = if (data["kind"] == "10") juntosEvent.matchEntire(event)?.groupValues?.get(1) ?: return else null
        val weekly = data["kind"] == "6"
        val promotion = data["kind"] == "7"
        val notice = event.takeIf { data["kind"] in setOf("3", "4", "5") &&
            ((it.startsWith("notice:") && uuid.matches(it.removePrefix("notice:"))) ||
                Regex("^like:[0-9]{1,9}$").matches(it)) }
        val open = PendingIntent.getActivity(c, if (promotion) 7308 else if (juntos != null) 7310 else if (friendsFeed) 7309 else if (weekly) 7307 else 7306, Intent(c, MainActivity::class.java)
            .setAction(OPEN)
            .setData(notice?.let { Uri.parse("miauboxd://social-notice/" + it) })
            .apply {
                if (notice != null) {
                    putExtra("socialNoticeEvent", notice)
                    putExtra("socialNoticeOwner", owner)
                    putExtra("socialNoticeDevice", device)
                }
            }
            .putExtra("socialFeed", weekly)
            .putExtra("friendsFeed", friendsFeed)
            .putExtra("friendsFeedOwner", if (friendsFeed) owner else null)
            .putExtra("friendsFeedDevice", if (friendsFeed) device else null)
            .putExtra("juntosGroup", juntos)
            .putExtra("juntosOwner", if (juntos != null) owner else null)
            .putExtra("juntosDevice", if (juntos != null) device else null)
            .putExtra("pricePromotions", promotion)
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
        manager(c).notify(if (Build.VERSION.SDK_INT >= 23) "social:" + event else "social", 7306,
            builder.setSmallIcon(R.drawable.ic_notification).setContentTitle(if (data["kind"] == "7") "Miau! Promoções" else "Miau! Comunidade")
                .setContentText(message).setContentIntent(open).setAutoCancel(true)
                .setVisibility(Notification.VISIBILITY_PRIVATE).build())
        // Bound the delivery ledger. FCM retries use the same event identity.
        seen.add(event)
        if (seen.size > 256) { seen.clear(); seen.add(event) }
        prefs(c).edit().putStringSet("seen", seen).apply()
    }
}

class SocialPushService : FirebaseMessagingService() {
    override fun onMessageReceived(message: RemoteMessage) {
        SocialPush.deliver(this, message.data)
    }
    // Until the server knows the new token nothing is delivered. If the job
    // cannot register it, the next foreground reconciliation does.
    override fun onNewToken(token: String) {
        super.onNewToken(token)
        SocialPushTokenJob.schedule(applicationContext)
    }
}
