import unittest
import io
import zipfile
import warnings
import hashlib
from verify import verify_manifest, verify_backup_rules, decode_verified_backup_rules, verify_signature, verify_der_response
from stage import bind_qa_signing

BASE = """<manifest package="com.clara.miauboxd.readerqa"
 xmlns:android="http://schemas.android.com/apk/res/android">
 <application android:label="Miauboxd Reader QA" android:allowBackup="false"
 android:fullBackupContent="false" android:usesCleartextTraffic="false"
 android:dataExtractionRules="@xml/readerqa_data_extraction">
 <activity android:name=".MainActivity" android:exported="true">
 <intent-filter><action android:name="android.intent.action.MAIN" />
 <category android:name="android.intent.category.LAUNCHER" /></intent-filter>
 </activity></application></manifest>"""

RESOURCES = """Binary APK
Package name=com.clara.miauboxd.readerqa id=7f
  type xml id=12 entryCount=2
    resource 0x7f120000 xml/readerqa_data_extraction
      () (file) res/xml/readerqa_data_extraction.xml type=XML
    resource 0x7f120001 xml/other_backup
      () (file) res/xml/other_backup.xml type=XML
"""

class SignatureTest(unittest.TestCase):
    def test_bind_generated_gradle_to_explicit_qa_debug_key(self):
        # Shape from Flutter 3.50.3 generated Kotlin template.
        template = """android {
    namespace = "com.clara.miauboxd.readerqa"
    buildTypes {
        release {
            signingConfig = signingConfigs.getByName("debug")
        }
    }
}
"""
        bound = bind_qa_signing(template)
        self.assertIn('storeFile = project.file(System.getenv("READER_QA_KEYSTORE")', bound)
        self.assertIn('storeType = "PKCS12"', bound)
        self.assertEqual(bound.count('signingConfig = signingConfigs.getByName("debug")'), 1)
        for mutant in (
            template.replace('getByName("debug")', 'getByName("release")'),
            template.replace("android {", "different {"),
            template + template,
        ):
            with self.assertRaises(ValueError):
                bind_qa_signing(mutant)

    def test_verifier_matches_exact_certificate_via_der_helper(self):
        cert = b"synthetic QA public DER bytes"
        expected = hashlib.sha256(cert).hexdigest()
        calls = []
        def runner(args, **kwargs):
            calls.append(args)
            if args[0] == "keytool":
                return cert
            if args[0] == "apksigner":
                # Unknown display format cannot affect identity proof; only
                # the exit status and direct apksig X509 verification count.
                return "some new apksigner display formatting"
            return "QA_SIGNER_SHA256=" + expected + "\n"
        self.assertEqual(verify_signature("apksigner", "qa.apk", "ephemeral.jks", runner), expected)
        self.assertIn("ephemeral.jks", calls[0])
        self.assertEqual(calls[1], ["apksigner", "verify", "qa.apk"])
        self.assertEqual(calls[2][:3], ["java", "--class-path", "lib/apksigner.jar"])
        self.assertTrue(calls[2][3].endswith("/VerifyQaApk.java"))
        self.assertEqual(calls[2][-2:], ["qa.apk", expected])
        with self.assertRaises(ValueError):
            verify_signature("apksigner", "qa.apk", "wrong.jks",
                lambda args, **kwargs: b"wrong cert" if args[0] == "keytool"
                else "QA_SIGNER_SHA256=" + expected + "\n")
        for bad in (
            "QA_SIGNER_SHA256=" + "0" * 64 + "\n",
            "QA_SIGNER_SHA256=" + expected[:-1] + "\n",
            "QA_SIGNER_SHA256=" + expected + "\nextra",
            "QA_SIGNER_SHA256=" + expected + "\nQA_SIGNER_SHA256=" + expected + "\n",
            "Signer #1 certificate SHA-256 digest: " + expected + "\n",
        ):
            with self.assertRaises(ValueError):
                verify_der_response(bad, expected)


class ManifestTest(unittest.TestCase):
    def test_offline_isolated_launcher(self):
        verify_manifest(BASE, RESOURCES)

    def test_backup_reference_must_match_exact_resource(self):
        for reference in ("@0x7f120000", "@ref/0x7f120000",
                          "@com.clara.miauboxd.readerqa:xml/readerqa_data_extraction"):
            verify_manifest(BASE.replace("@xml/readerqa_data_extraction", reference), RESOURCES)
        for reference in ("@xml/other_backup", "@0x7f120001", "@ref/0x7f120001", "@0x7f999999"):
            with self.subTest(reference=reference), self.assertRaises(ValueError):
                verify_manifest(BASE.replace("@xml/readerqa_data_extraction", reference), RESOURCES)
        optimized = RESOURCES.replace("res/xml/readerqa_data_extraction.xml", "res/A2.xml")
        self.assertEqual(verify_manifest(BASE, optimized), "res/A2.xml")
        self.assertEqual(verify_manifest(BASE.replace("@xml/readerqa_data_extraction", "@ref/0x7f120000"), optimized), "res/A2.xml")
        for altered in (
            RESOURCES.replace("res/xml/readerqa_data_extraction.xml", "res/xml/other_backup.xml"),
            RESOURCES.replace("res/xml/readerqa_data_extraction.xml", "res/../other.xml"),
            RESOURCES.replace("res/xml/readerqa_data_extraction.xml", "assets/A2.xml"),
            RESOURCES.replace("() (file) res/xml/readerqa_data_extraction.xml type=XML", "() @0x7f120001"),
            RESOURCES.replace("      () (file) res/xml/readerqa_data_extraction.xml type=XML",
                "      () (file) res/xml/readerqa_data_extraction.xml type=XML\n"
                "      (v31) (file) res/xml-v31/other_backup.xml type=XML"),
            RESOURCES.replace("Package name=com.clara.miauboxd.readerqa", "Package name=com.clara.miauboxd"),
        ):
            with self.assertRaises(ValueError):
                verify_manifest(BASE, altered)
        with self.assertRaises(ValueError):
            verify_manifest(BASE.replace('fullBackupContent="false"', 'fullBackupContent="@xml/other_backup"'), RESOURCES)

    def test_backup_exclusions(self):
        domains = ("root", "file", "database", "sharedpref", "external",
                   "device_root", "device_file", "device_database", "device_sharedpref")
        exclusions = "".join(f'<exclude domain="{name}" path="." />' for name in domains)
        rules = ("<data-extraction-rules><cloud-backup>" + exclusions + "</cloud-backup>"
                 "<device-transfer>" + exclusions + "</device-transfer></data-extraction-rules>")
        verify_backup_rules(rules)
        with self.assertRaises(ValueError):
            verify_backup_rules(rules.replace('<exclude domain="file" path="." />', ""))
        with self.assertRaises(ValueError):
            verify_backup_rules(rules.replace("exclude", "include"))

    def test_decode_uses_only_mapped_packaged_xml(self):
        domains = ("root", "file", "database", "sharedpref", "external",
                   "device_root", "device_file", "device_database", "device_sharedpref")
        exclusions = "".join(f'<exclude domain="{name}" path="." />' for name in domains)
        raw = ("<data-extraction-rules><cloud-backup>" + exclusions + "</cloud-backup>"
               "<device-transfer>" + exclusions + "</device-transfer></data-extraction-rules>").encode()
        optimized = RESOURCES.replace("res/xml/readerqa_data_extraction.xml", "res/A2.xml")
        mapped = verify_manifest(BASE, optimized)
        apk = io.BytesIO()
        with zipfile.ZipFile(apk, "w") as archive:
            archive.writestr("res/A2.xml", b"binary XML placeholder")
            archive.writestr("res/other.xml", b"other")
        calls = []
        def decoder(args):
            calls.append(args)
            return raw
        self.assertEqual(decode_verified_backup_rules(mapped, apk, "apkanalyzer", decoder), raw)
        self.assertEqual(calls, [["apkanalyzer", "resources", "xml", "--file", "/res/A2.xml", str(apk)]])
        with self.assertRaises(ValueError):
            decode_verified_backup_rules("res/missing.xml", apk, "apkanalyzer", decoder)
        with self.assertRaises(ValueError):
            decode_verified_backup_rules(mapped, apk, "apkanalyzer", lambda _: b"<bad/>")
        duplicate = io.BytesIO()
        with warnings.catch_warnings():
            warnings.simplefilter("ignore", UserWarning)
            with zipfile.ZipFile(duplicate, "w") as archive:
                archive.writestr("res/A2.xml", b"one")
                archive.writestr("res/A2.xml", b"two")
        with self.assertRaises(ValueError):
            decode_verified_backup_rules(mapped, duplicate, "apkanalyzer", decoder)
        self.assertEqual(len(calls), 1)

    def test_reject_official_package_backup_and_internet(self):
        for mutant in (
            BASE.replace("com.clara.miauboxd.readerqa", "com.clara.miauboxd"),
            BASE.replace('allowBackup="false"', 'allowBackup="true"'),
            BASE.replace('<application', '<uses-permission android:name="android.permission.INTERNET"/><application'),
            BASE.replace('<application', '<uses-permission-sdk-23 android:name="android.permission.READ_EXTERNAL_STORAGE"/><application'),
            BASE.replace('<application', '<uses-permission android:name="android.permission.MANAGE_EXTERNAL_STORAGE"/><application'),
            BASE.replace('</application>', '<service android:name=".Other" android:exported="true"/></application>'),
            BASE.replace('</intent-filter>', '<data android:scheme="https"/></intent-filter>'),
        ):
            with self.subTest(mutant=mutant), self.assertRaises(ValueError):
                verify_manifest(mutant, RESOURCES)

if __name__ == "__main__":
    unittest.main()
