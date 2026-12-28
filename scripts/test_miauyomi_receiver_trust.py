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
        provider = native.split("private fun verifiedPresenceProvider", 1)[1].split(
            "// Keep this request in Miauyomi's task.", 1
        )[0]
        self.assertIn('if (receiverStatus(pm) != "trusted") return null', provider)
        self.assertIn('target.packageName != PACKAGE', provider)
        self.assertIn('target.authority != PRESENCE_AUTHORITY', provider)
        self.assertIn('resolveContentProvider(PRESENCE_AUTHORITY, 0)', provider)
        self.assertIn('acquireUnstableContentProviderClient(uri)', provider)
        self.assertEqual(provider.count('verifiedPresenceProvider(pm) != trusted'), 2)
        self.assertIn('client.call("presence", null, Bundle().apply', provider)
        self.assertIn('response.keySet() != setOf("result")', provider)
        self.assertIn('client.release()', provider)
        self.assertIn('main.postDelayed(timeout, 2500L)', provider)
        self.assertIn('"checkMiauyomiPresence" -> MiauyomiSearchHandoff.queryPresence(', activity)
        self.assertIn('SynchronousQueue<Runnable>()', native)
        self.assertIn('app.clarals.mangaswipe.miauboxd-presence.v1', native)
        self.assertNotIn('startActivity', provider)


if __name__ == "__main__":
    unittest.main()
