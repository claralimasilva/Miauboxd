import json
import re
import shutil
import subprocess
import sys
import tempfile
import unittest
from hashlib import sha256
from pathlib import Path

repo = Path(__file__).resolve().parent.parent
script = repo / "scripts/prepare-pwa-cache.py"
files = [
    "index.html", "main.dart.js", "manifest.json", "miau-push.js", "miau-sw.js",
    "sqlite3.wasm", "sqflite_sw.js", "assets/a.png", "icons/icon-192.png",
    "canvaskit/canvaskit.js", "canvaskit/canvaskit.wasm", "canvaskit/canvaskit.js.symbols",
    "canvaskit/chromium/canvaskit.js", "canvaskit/chromium/canvaskit.wasm",
    "canvaskit/skwasm.wasm", "canvaskit/webparagraph/canvaskit.wasm",
]


class PwaManifestTest(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.cwd = Path(folder.name)
        self.web = self.cwd / "build/web"
        for name in files:
            path = self.web / name
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_text(name)
        self.renderer("canvaskit")

    def renderer(self, name):
        (self.web / "flutter_bootstrap.js").write_text(f'{{"builds":[{{"renderer":"{name}"}},{{}}]}}')

    def run_script(self):
        return subprocess.run([sys.executable, script], cwd=self.cwd, capture_output=True, text=True)

    def manifest(self):
        result = self.run_script()
        self.assertEqual(result.returncode, 0, result.stderr)
        text = (self.web / "miau-offline-manifest.js").read_text()
        return {key: json.loads(value) for key, value in re.findall(r"self\.(\w+) = (.*);", text)}

    def test_hashes_only_the_files_this_renderer_uses(self):
        data = self.manifest()
        assets = data["MIAU_PUBLIC_ASSETS"]
        self.assertEqual(assets["assets/a.png"], sha256(b"assets/a.png").hexdigest())
        self.assertFalse([name for name in assets if name.startswith("canvaskit/")])
        self.assertNotIn("miau-sw.js", assets)
        self.assertEqual(
            {key: sorted(value) for key, value in data["MIAU_ENGINES"].items()},
            {
                "full": ["canvaskit/canvaskit.js", "canvaskit/canvaskit.wasm"],
                "chromium": ["canvaskit/chromium/canvaskit.js", "canvaskit/chromium/canvaskit.wasm"],
            },
        )

    def test_build_id_follows_content_and_worker(self):
        first = self.manifest()["MIAU_BUILD"]
        self.assertEqual(self.manifest()["MIAU_BUILD"], first)
        (self.web / "miau-sw.js").write_text("other worker")
        second = self.manifest()["MIAU_BUILD"]
        self.assertNotEqual(second, first)
        (self.web / "canvaskit/chromium/canvaskit.wasm").write_text("other engine")
        self.assertNotEqual(self.manifest()["MIAU_BUILD"], second)

    def test_refuses_missing_engine_or_other_renderer(self):
        self.renderer("skwasm")
        self.assertNotEqual(self.run_script().returncode, 0)
        self.renderer("canvaskit")
        (self.web / "canvaskit/canvaskit.wasm").unlink()
        self.assertIn("canvaskit/canvaskit.wasm", self.run_script().stderr)


class PwaWorkerTest(unittest.TestCase):
    @unittest.skipUnless(shutil.which("node"), "node not available")
    def test_worker_and_notice(self):
        result = subprocess.run(
            ["node", "--test", "test/pwa_update_test.js"], cwd=repo, capture_output=True, text=True
        )
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)


if __name__ == "__main__":
    unittest.main()
