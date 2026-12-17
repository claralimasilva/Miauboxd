# Android social push — 56.16

Optional, device-specific, data-only Firebase Cloud Messaging (FCM). The in-app inbox remains the source of truth; Web/PWA does not depend on FCM. No polling from the app.

## Configuration (operator)
1. In Firebase Console, register Android package `com.clara.miauboxd`. Download its **client** google-services.json and add its contents as the repository Actions secret `MIAU_FIREBASE_ANDROID_CONFIG`. This is SDK configuration, not a service-account file. No private server credential belongs in GitHub or the APK.
2. Enable FCM HTTP v1. Create a dedicated service account with permission to send FCM messages (least privilege). Put its JSON only in Supabase Edge Function secret `MIAU_FIREBASE_SERVICE_ACCOUNT`. Set `MIAU_ANDROID_PUSH_ENABLED=true` only during controlled validation.
3. Generate a separate 64-character random hex dispatch token. Store the same value in Edge secret `MIAU_ANDROID_PUSH_DISPATCH_TOKEN` and Vault secret `miauboxd_android_push_dispatch_token`; never paste private credentials in chat or commit them. 
4. After SQL CI succeeds, apply `supabase/sql/batch_56_android_social_push.sql` to miau-apps. Deploy `miau-android-social-push` with gateway JWT verification disabled; the function checks the independent dispatch token before doing work. Apply hosted cron SQL; it starts inactive.
5. Check readiness from a trusted operator environment with the dispatch bearer token and X-Miau-Check: readiness. Build an APK with the client configuration. Sign in, enable social notifications and the separate drawer switch, grant OS permission. Use two test accounts to verify closed/open app, follow, reply, grouped likes, blocked/seen cancellation, logout, new account and token rotation. Enable cron only after readiness and controlled delivery validation.

Server collection runs every two minutes while activated; likes are grouped in five-minute buckets. Up to 10 jobs per run, two sends concurrently, bounded retry and expiry. FCM high-priority data delivery is subject to Android/Play Services and force-stop restrictions. Native receiver validates account/device and expiry, deduplicates event keys, and posts generic private notifications with the Miau sound and separate social channel. Invalid FCM tokens are removed only if still current. Client re-registers rotated tokens on next foreground reconciliation; inactive registrations expire after 30 days. Existing inbox rows and privacy controls remain authoritative. No notification body/username/spoiler transmitted.

The dispatcher consumes existing canonical review/activity/follow notices. Independent community posts require their own canonical notice integration if not already emitted. No live delivery claim until Firebase configuration and device testing.
