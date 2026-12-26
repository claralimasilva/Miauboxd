# Disposable two-application Android search handoff experiment

This is not a production APK or a new route. It must only run on a clean
disposable Android emulator, with synthetic package IDs and no network,
account, permission, library or reading data. No `CLEAR_TOP`, `CLEAR_TASK`,
`MULTIPLE_TASK`, reorder or force-stop is needed or allowed.

Android task semantics: https://developer.android.com/guide/components/activities/tasks-and-back-stack
and https://developer.android.com/reference/android/content/Intent#FLAG_ACTIVITY_NEW_TASK.
Without NEW_TASK, a receiver can join the caller task. The actual Miauyomi 2.0.7
MainActivity.onCreate rejects a non-root instance. SINGLE_TOP only receives
onNewIntent when the target is already top. NEW_TASK does not promise to
deliver a new query to a buried MainActivity when ReaderActivity is top.

## Build/run plan (not run locally)
Compile HandoffLabSender.kt into a disposable APK application ID
com.clara.handofflab.sender, with the exact native Kotlin handoff and Java trust
policy from this candidate. The sender verifies the real Android Intent flags,
action, package, exact decoded query URI, invalid inputs, no extras or grants
before changing only the destination to the fixture receiver. The real
production `dispatch` is not called and remains certificate/version guarded.

Compile LabReceiver.kt into APK ID com.clara.handofflab.receiver; manifest:
LabMainActivity exported=true, launchMode=singleTop (MAIN, LAUNCHER optional);
LabReaderActivity exported=false, launchMode=singleTask. Both default task
affinity, no task clearing, no permissions. Sender activity exported=true
with MAIN/LAUNCHER, no permissions. No production package or signing key.
Use a clean disposable AVD with Android 24+ and confirm both fixture package
IDs were absent before installation. Keep a real device disconnected.

1. Cold: open sender, tap Primeira ação. Expect receiver visible in a
   separate task, ROOT=true, exact query, deliveries=1. If it bounces to
   sender, failure. Verify task roots with dumpsys activity activities.
2. Warm main on top: bring sender task forward without finishing receiver,
   tap Segunda ação. Expect receiver same root, exact second query,
   deliveries=2. Back navigation remains natural; no reader activity was
   destroyed.
3. Warm live reader: tap Abrir leitor sintético (display position=7), bring
   sender forward using Recents, tap Terceira ação. Record actual visible
   activity and query delivery. Return using Back/Recents and independently
   verify reader still exists with position=7. Treat missing query delivery or
   lost reader as **not resolved**, even when Android startActivity returns.
   Do not disguise this case as successful or compensate via CLEAR_TOP,
   CLEAR_TASK or reorder.

An isolated real Android environment was unavailable when preparing this
fixture: no Android SDK/adb/emulator/KVM or Kotlin compiler. Source-level
wiring and fixture syntax are not emulator/device proof. Cold/warm tests must
pass before claiming the sender fix reaches a real search screen.

If warm-reader delivery is not guaranteed, use a dedicated exported
search-only receiver Activity at the same verified v1 URI/action in Miauyomi,
with regular singleTop stack behavior, security/onboarding gate and local
read-only lookup; do not launch a duplicate MainActivity or clear the current
ReaderActivity stack. Validate the same request parser and explicitly refuse
when the app is locked or not initialized. This must be reviewed separately.
