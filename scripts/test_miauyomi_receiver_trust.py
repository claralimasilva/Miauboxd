import pathlib
import shutil
import subprocess
import tempfile
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[1]


class MiauyomiReceiverTrustTest(unittest.TestCase):
    def test_current_signer_and_version_policy(self):
        # Real production Java policy, not a separate Python implementation.
        javac, java = shutil.which("javac"), shutil.which("java")
        self.assertIsNotNone(javac, "Java compiler required for receiver trust test")
        self.assertIsNotNone(java, "Java runtime required for receiver trust test")
        with tempfile.TemporaryDirectory() as directory:
            harness = pathlib.Path(directory) / "TrustHarness.java"
            harness.write_text("""
package com.clara.miauboxd;
public final class TrustHarness {
    static void check(boolean value) {
        if (!value) throw new AssertionError("receiver trust regression");
    }
    public static void main(String[] args) {
        String official = "486e4018e34555118721e899bf2fae8010b2375e891c52444f22cfc4d93562ac";
        String[] signed = new String[]{official};
        check(MiauyomiReceiverTrust.accepts(89, signed));
        check(MiauyomiReceiverTrust.accepts(90, signed));
        check(!MiauyomiReceiverTrust.accepts(88, signed));
        check(!MiauyomiReceiverTrust.accepts(89, null));
        check(!MiauyomiReceiverTrust.accepts(89, new String[]{}));
        check(!MiauyomiReceiverTrust.accepts(89, new String[]{null}));
        check(!MiauyomiReceiverTrust.accepts(89, new String[]{"wrong"}));
        check(!MiauyomiReceiverTrust.accepts(89, new String[]{official, "wrong"}));
        check(MiauyomiReceiverTrust.status(88, signed).equals("update_required"));
        check(MiauyomiReceiverTrust.status(88, new String[]{"wrong"}).equals("untrusted"));
        check(MiauyomiReceiverTrust.status(89, signed).equals("trusted"));
    }
}
""", encoding="utf-8")
            subprocess.run([
                javac, "-d", directory,
                str(ROOT / "android-res/java/MiauyomiReceiverTrust.java"), str(harness),
            ], check=True, capture_output=True, text=True)
            subprocess.run([
                java, "-cp", directory, "com.clara.miauboxd.TrustHarness",
            ], check=True, capture_output=True, text=True)

    def test_native_dispatch_wiring(self):
        native = (ROOT / "android-res/kotlin/MiauyomiSearchHandoff.kt").read_text()
        activity = (ROOT / "android-res/kotlin/MainActivity.kt").read_text()
        bootstrap = (ROOT / "scripts/bootstrap-android.sh").read_text()
        self.assertIn('app.clarals.mangaswipe.action.SEARCH_FROM_MIAUBOXD', native)
        self.assertIn('Intent(ACTION, uri).setPackage(PACKAGE)', native)
        self.assertIn('val intent = requestIntent(action, kind, value) ?: return "invalid_request"', native)
        self.assertIn('.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP)', native)
        for flag in ('CLEAR_TASK', 'CLEAR_TOP', 'REORDER_TO_FRONT', 'MULTIPLE_TASK', 'NEW_DOCUMENT'):
            self.assertNotIn('Intent.FLAG_ACTIVITY_' + flag, native)
        self.assertIn('if (status != "trusted") return status', native)
        self.assertIn('pm.resolveActivity(intent, PackageManager.MATCH_DEFAULT_ONLY)', native)
        self.assertIn('if (currentStatus != "trusted") return currentStatus', native)
        self.assertIn('intent.component = ComponentName(target.packageName, target.name)', native)
        self.assertLess(native.index('if (currentStatus != "trusted")'), native.index('activity.startActivity(intent)'))
        for forbidden in ['Intent.ACTION_VIEW', 'createChooser', 'putExtra', 'getLaunchIntentForPackage']:
            self.assertNotIn(forbidden, native)
        self.assertIn('"openMiauyomi" -> result.success(', activity)
        self.assertIn('<package android:name="app.clarals.mangaswipe" />', bootstrap)
        self.assertIn('cp android-res/java/MiauyomiReceiverTrust.java', bootstrap)



    def test_presence_uses_only_verified_fixed_authority(self):
        native = (ROOT / "android-res/kotlin/MiauyomiSearchHandoff.kt").read_text()
        activity = (ROOT / "android-res/kotlin/MainActivity.kt").read_text()
        compact = lambda source: " ".join(source.split())
        verifier = native.split("private fun verifiedPresenceProvider", 1)[1].split(
            "private fun readPresence", 1
        )[0]
        self.assertIn('if (receiverStatus(pm) != "trusted") return null', verifier)
        self.assertIn('resolveContentProvider(PRESENCE_AUTHORITY, 0)', verifier)
        self.assertIn('target.packageName != PACKAGE || target.authority != PRESENCE_AUTHORITY', compact(verifier))
        self.assertIn('!target.exported || !target.enabled || !target.applicationInfo.enabled || target.name.isNullOrBlank()', compact(verifier))
        self.assertIn('return ComponentName(target.packageName, target.name)', verifier)
        self.assertIn('private const val PACKAGE = "app.clarals.mangaswipe"', native)
        self.assertIn('private const val PRESENCE_AUTHORITY = "app.clarals.mangaswipe.miauboxd-presence.v1"', native)
        self.assertIn('MessageDigest.getInstance("SHA-256").digest(signer.toByteArray())', native)
        self.assertIn('return MiauyomiReceiverTrust.status(version, fingerprints)', native)

        # The linked-open capability extends the same trusted provider; keep
        # each operation's two revalidations distinct rather than counting
        # across both functions. Verify they bracket its exact Binder call.
        presence = native.split("private fun readPresence", 1)[1].split(
            "fun queryPresence", 1
        )[0]
        linked = native.split("private fun readLinkedOpen", 1)[1].split(
            "fun queryLinkedOpen", 1
        )[0]
        for body, call in (
            (presence, 'client.call("presence", null, Bundle().apply { putString("kind", kind) putString("value", value) })'),
            (linked, 'client.call("prepare_link_open", null, Bundle().apply { putString("link", link) })'),
        ):
            with self.subTest(call=call):
                source = compact(body)
                check = 'verifiedPresenceProvider(pm) != trusted'
                initial = 'val trusted = verifiedPresenceProvider(pm) ?: return'
                acquire = 'acquireUnstableContentProviderClient(uri)'
                self.assertIn('Uri.Builder().scheme("content").authority(PRESENCE_AUTHORITY).build()', source)
                self.assertEqual(source.count(acquire), 1)
                self.assertEqual(source.count(initial), 1)
                self.assertEqual(source.count(check), 2)
                self.assertEqual(source.count("client.call("), 1)
                self.assertIn(call, source)
                self.assertLess(source.index(initial), source.index(acquire))
                self.assertLess(source.index(acquire), source.index(check))
                self.assertLess(source.index(check), source.index(call))
                self.assertLess(source.index(call), source.rindex(check))
                self.assertLess(source.rindex(check), source.index('response.getString("result")'))
                self.assertIn('finally { client.release() }', source)
                self.assertNotIn('startActivity', source)
        self.assertIn('if (verifiedPresenceProvider(pm) != trusted) return PRESENCE_UNAVAILABLE', compact(presence))
        self.assertIn('if (verifiedPresenceProvider(pm) != trusted || response.keySet() != setOf("result")) return PRESENCE_UNAVAILABLE', compact(presence))
        self.assertIn('"unique", "absent_or_ambiguous", "unavailable" -> state else -> PRESENCE_UNAVAILABLE', compact(presence))
        self.assertEqual(compact(linked).count('if (verifiedPresenceProvider(pm) != trusted) return unavailable'), 2)
        self.assertIn('state == "ready" && response.keySet() == setOf("result", "token")', compact(linked))
        self.assertIn('response.getString("token")?.takeIf(uuid::matches) ?: return unavailable', linked)
        self.assertIn('mapOf("result" to "ready", "token" to token)', linked)
        self.assertIn('state == "absent_or_ambiguous" && response.keySet() == setOf("result") -> mapOf("result" to state) else -> unavailable', compact(linked))

        presence_query = native.split("fun queryPresence", 1)[1].split(
            "private fun readLinkedOpen", 1
        )[0]
        linked_query = native.split("fun queryLinkedOpen", 1)[1].split(
            "// Keep this request in Miauyomi's task.", 1
        )[0]
        self.assertIn('requestUri("search", kind, value) == null', presence_query)
        self.assertIn('if (link == null || !uuid.matches(link))', linked_query)
        for query, read in (
            (presence_query, "readPresence(appContext, kind, value)"),
            (linked_query, "readLinkedOpen(appContext, link)"),
        ):
            self.assertIn('main.postDelayed(timeout, 2500L)', query)
            self.assertIn('presenceExecutor.execute', query)
            self.assertIn(read, query)
            self.assertEqual(query.count('finished.compareAndSet(false, true)'), 3)
            self.assertEqual(query.count('main.removeCallbacks(timeout)'), 2)
            self.assertIn('catch (_: RejectedExecutionException)', query)
        self.assertIn('1, 1, 0L, TimeUnit.MILLISECONDS, SynchronousQueue<Runnable>()', native)
        self.assertIn('"checkMiauyomiPresence" -> MiauyomiSearchHandoff.queryPresence( this, call.argument<String>("kind"), call.argument<String>("value"), ) { presence -> result.success(presence) }', compact(activity))
        self.assertIn('"prepareMiauyomiLinkedOpen" -> MiauyomiSearchHandoff.queryLinkedOpen( this, call.argument<String>("link"), ) { prepared -> result.success(prepared) }', compact(activity))


if __name__ == "__main__":
    unittest.main()
