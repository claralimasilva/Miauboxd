package com.clara.miauboxd

import android.app.job.JobInfo
import android.app.job.JobParameters
import android.app.job.JobScheduler
import android.app.job.JobService
import android.content.ComponentName
import android.content.Context
import android.util.Base64
import com.google.android.gms.tasks.Tasks
import com.google.firebase.messaging.FirebaseMessaging
import org.json.JSONObject
import java.io.IOException
import java.net.HttpURLConnection
import java.net.URL
import java.security.KeyStore
import java.util.concurrent.TimeUnit
import javax.crypto.Cipher
import javax.crypto.spec.IvParameterSpec

/** Registers a rotated FCM token once, when there is a network. Whatever it
 * cannot do is left for the next opening, which always registers the current
 * token. No token is stored or logged here. */
class SocialPushTokenJob : JobService() {
    @Volatile private var attempt: Attempt? = null

    override fun onStartJob(params: JobParameters): Boolean {
        val current = Attempt(applicationContext)
        attempt = current
        Thread {
            val result = try { current.run() } catch (_: Exception) { PushTokenPolicy.Result.LEAVE_FOR_APP }
            if (!current.stopped) jobFinished(params, result == PushTokenPolicy.Result.RETRY)
        }.start()
        return true
    }

    override fun onStopJob(params: JobParameters): Boolean {
        attempt?.stop()
        // A cancelled job is not restarted; one stopped by the system is.
        return true
    }

    private class Attempt(private val context: Context) {
        @Volatile var stopped = false
            private set
        @Volatile private var connection: HttpURLConnection? = null

        fun stop() {
            stopped = true
            val open = connection ?: return
            Thread { open.disconnect() }.start()
        }

        fun run(): PushTokenPolicy.Result {
            val leave = PushTokenPolicy.Result.LEAVE_FOR_APP
            val binding = SocialPush.binding(context) ?: return leave
            val token = try {
                Tasks.await(FirebaseMessaging.getInstance().token, 20, TimeUnit.SECONDS)
            } catch (_: Exception) { return PushTokenPolicy.Result.RETRY }
            // Read last, so a sign-out or account change is noticed.
            val access = accessToken(binding.owner) ?: return leave
            if (stopped || token.isNullOrEmpty() || token.length > 4096 ||
                SocialPush.binding(context) != binding) return leave
            val status = request("POST", "?on_conflict=user_id,device_id", access, JSONObject()
                .put("user_id", binding.owner).put("device_id", binding.device).put("token", token))
            // Signed out or turned off meanwhile: that cleanup may have run
            // before this request arrived, so remove what it registered. An
            // unanswered request may have arrived too.
            if (SocialPush.binding(context) != binding) {
                request("DELETE", "?user_id=eq.${binding.owner}&device_id=eq.${binding.device}", access, null)
                return leave
            }
            return PushTokenPolicy.after(status)
        }

        private fun accessToken(owner: String): String? {
            val app = context.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
            val session = StoredSession.read(context) ?: return null
            val expiry = session.optLong("local_expiry", 0)
            val choice = "flutter.android_social_push_choice_v2_$owner"
            if (!PushTokenPolicy.mayRegister(
                owner = owner,
                sessionUser = session.optJSONObject("user")?.optString("id"),
                registeredOwner = app.getString("flutter.android_social_push_owner_v1", null),
                libraryOwner = app.getString("flutter.miauboxd_cloud_local_owner_v1", null),
                resetPending = app.getBoolean("flutter.miauboxd_logout_reset_pending", false),
                masterEnabled = app.getBoolean("flutter.notifications_enabled", true),
                choice = if (app.contains(choice)) app.getBoolean(choice, false) else null,
                accessExpiry = expiry,
                now = System.currentTimeMillis(),
            )) return null
            return session.optString("access_token").ifEmpty { null }
        }

        /** The HTTP status, or null when there was no answer. */
        private fun request(method: String, query: String, access: String, body: JSONObject?): Int? {
            val open = URL("$PROJECT/rest/v1/miauboxd_android_push_devices$query").openConnection() as HttpURLConnection
            connection = open
            return try {
                open.requestMethod = method
                open.connectTimeout = 10_000
                open.readTimeout = 10_000
                open.instanceFollowRedirects = false
                open.setRequestProperty("apikey", PUBLISHABLE_KEY)
                open.setRequestProperty("Authorization", "Bearer $access")
                open.setRequestProperty("Content-Type", "application/json")
                open.setRequestProperty("Prefer", "resolution=merge-duplicates,return=minimal")
                open.setRequestProperty("X-Client-Info", "miauboxd-books-v1")
                if (body != null) {
                    open.doOutput = true
                    open.outputStream.use { it.write(body.toString().toByteArray()) }
                }
                open.responseCode.takeIf { it > 0 }
            } catch (_: IOException) {
                null
            } finally {
                connection = null
                open.disconnect()
            }
        }
    }

    companion object {
        private const val JOB_ID = 7312
        // The same public values as in cloud_backup.dart.
        private const val PROJECT = "https://gpdlrimrskohvgcanuod.supabase.co"
        private const val PUBLISHABLE_KEY = "sb_publishable_s_rss8MaInl5RhnhbaltRQ_ey0oqBMM"

        private fun scheduler(c: Context) = c.getSystemService(Context.JOB_SCHEDULER_SERVICE) as JobScheduler

        /** One job at most: another rotation replaces it. */
        fun schedule(c: Context) {
            if (SocialPush.binding(c) == null) return
            try {
                scheduler(c).schedule(JobInfo.Builder(JOB_ID, ComponentName(c, SocialPushTokenJob::class.java))
                    .setRequiredNetworkType(JobInfo.NETWORK_TYPE_ANY)
                    .setBackoffCriteria(60_000, JobInfo.BACKOFF_POLICY_EXPONENTIAL)
                    .build())
            } catch (_: Exception) {
                // The next opening registers it.
            }
        }

        fun cancel(c: Context) = scheduler(c).cancel(JOB_ID)
    }
}

/** Reads the session flutter_secure_storage keeps, without changing anything.
 * The plugin's own class is not used because it creates a new key when it
 * cannot open the current one, which would lose every stored credential. Any
 * failure or other format just means there is no session to use here. */
private object StoredSession {
    private const val PREFIX = "VGhpcyBpcyB0aGUgcHJlZml4IGZvciBhIHNlY3VyZSBzdG9yYWdlCg_"
    private const val AES_KEY = "VGhpcyBpcyB0aGUga2V5IGZvciBhIHNlY3VyZSBzdG9yYWdlIEFFUyBLZXkK"

    fun read(c: Context): JSONObject? = try {
        val values = c.getSharedPreferences("FlutterSecureStorage", Context.MODE_PRIVATE)
        val value = values.getString(PREFIX + "miauboxd_cloud_session_v1", null)
        val wrapped = c.getSharedPreferences("FlutterSecureKeyStorage", Context.MODE_PRIVATE)
            .getString(AES_KEY, null)
        val store = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        val key = store.getKey(c.packageName + ".FlutterSecureStoragePluginKey", null)
        if (value == null || wrapped == null || key == null ||
            values.getString("FlutterSecureSAlgorithmKey", "RSA_ECB_PKCS1Padding") != "RSA_ECB_PKCS1Padding" ||
            values.getString("FlutterSecureSAlgorithmStorage", "AES_CBC_PKCS7Padding") != "AES_CBC_PKCS7Padding") null
        else {
            val rsa = Cipher.getInstance("RSA/ECB/PKCS1Padding", "AndroidKeyStoreBCWorkaround")
            rsa.init(Cipher.UNWRAP_MODE, key)
            val aes = rsa.unwrap(Base64.decode(wrapped, Base64.DEFAULT), "AES", Cipher.SECRET_KEY)
            val data = Base64.decode(value, Base64.DEFAULT)
            val cipher = Cipher.getInstance("AES/CBC/PKCS7Padding")
            cipher.init(Cipher.DECRYPT_MODE, aes, IvParameterSpec(data, 0, 16))
            JSONObject(String(cipher.doFinal(data, 16, data.size - 16), Charsets.UTF_8))
        }
    } catch (_: Exception) { null }
}
