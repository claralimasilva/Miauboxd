import tempfile
import unittest
from pathlib import Path

from dependency_audit import audit, license_inventory


class DependencyAuditTest(unittest.TestCase):
    def setUp(self):
        self.deps = {"packages": [
            {"name": "app", "version": "1", "kind": "root", "source": "root"},
            {"name": "archive", "version": "4.7.1", "kind": "direct", "source": "hosted"},
            {"name": "flutter", "version": "0.0.0", "kind": "direct", "source": "sdk"},
        ]}

    def test_license_files_and_exact_versions(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            (root / "LICENSE").write_text("License notice", encoding="utf-8")
            (root / "other.txt").write_text("Ignore", encoding="utf-8")
            def lookup(queries):
                self.assertEqual(queries, [
                    {"package": {"name": "archive", "ecosystem": "Pub"}, "version": "4.7.1"}
                ])
                return [{"vulns": [{"id": "GHSA-example"}]}]
            report = audit(self.deps, {"archive": root}, lookup)
            self.assertTrue(report["scan_complete"])
            self.assertEqual(report["resolved_packages"], 2)
            self.assertEqual(report["packages"][0]["advisories"], ["GHSA-example"])
            self.assertEqual(report["packages"][0]["licenses"][0]["text"], "License notice")
            self.assertEqual(len(license_inventory(root)), 1)
            self.assertEqual(report["packages"][1]["advisory_status"], "out_of_scope")

    def test_network_failure_not_clean(self):
        def lookup(_):
            raise OSError("offline")
        report = audit(self.deps, {}, lookup)
        self.assertFalse(report["scan_complete"])
        self.assertEqual(report["packages"][0]["advisory_status"], "unavailable")

    def test_empty_result_is_clean_only_for_checked_package(self):
        report = audit(self.deps, {}, lambda _: [{}])
        self.assertTrue(report["scan_complete"])
        self.assertEqual(report["packages"][0]["advisory_status"], "no_known_advisory")


if __name__ == "__main__":
    unittest.main()
