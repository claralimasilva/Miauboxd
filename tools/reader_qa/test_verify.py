import unittest
from verify import verify_manifest, verify_backup_rules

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
        for altered in (
            RESOURCES.replace("res/xml/readerqa_data_extraction.xml", "res/xml/other_backup.xml"),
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
