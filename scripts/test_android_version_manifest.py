import hashlib
import tempfile
import unittest
from pathlib import Path

from android_version_manifest import create


class ManifestTests(unittest.TestCase):
    def test_stable_manifest_and_checksum(self):
        with tempfile.TemporaryDirectory() as temp:
            apk = Path(temp) / "miauboxd.apk"
            apk.write_bytes(b"example")
            checksum = Path(temp) / "miauboxd.apk.sha256"
            digest = hashlib.sha256(b"example").hexdigest()
            checksum.write_text(digest + "  miauboxd.apk\n")
            manifest = create("v1.0.10", "Novidades", apk, checksum)
            self.assertEqual(manifest["sha256"], digest)
            self.assertEqual(manifest["notes"], "Novidades")
            self.assertTrue(manifest["apkUrl"].endswith("/v1.0.10/miauboxd.apk"))
            for tag in ("v1.0.10-beta", "latest", "../v1.0.10"):
                with self.assertRaises(ValueError):
                    create(tag, "", apk, checksum)
            apk.write_bytes(b"corrupted")
            with self.assertRaises(ValueError):
                create("v1.0.10", "", apk, checksum)
            apk.unlink()
            with self.assertRaises(ValueError):
                create("v1.0.10", "", apk, checksum)


if __name__ == "__main__":
    unittest.main()
