"""Create an immutable, build-specific manifest of public app-shell assets."""
import hashlib
import json
import re
from pathlib import Path

root = Path("build/web")
# flutter.js loads exactly one of these for the `canvaskit` renderer: the
# chromium one when the browser is Blink with ImageDecoder, v8BreakIterator and
# Segmenter, the full one otherwise. The service worker precaches just that one.
engines = {
    "full": ["canvaskit/canvaskit.js", "canvaskit/canvaskit.wasm"],
    "chromium": ["canvaskit/chromium/canvaskit.js", "canvaskit/chromium/canvaskit.wasm"],
}
required = {"index.html", "main.dart.js", "flutter_bootstrap.js", "manifest.json",
            "miau-push.js", "miau-sw.js", "sqlite3.wasm", "sqflite_sw.js"}
required.update(name for names in engines.values() for name in names)
missing = {name for name in required if not (root / name).is_file()}
if missing:
    raise SystemExit("Missing PWA files: " + ", ".join(sorted(missing)))
# A skwasm build would need engine files that are not listed here.
renderers = set(re.findall(r'"renderer":"(\w+)"', (root / "flutter_bootstrap.js").read_text()))
if renderers - {"canvaskit"}:
    raise SystemExit("Offline cache does not support renderer: " + ", ".join(sorted(renderers)))


def digest(name):
    return hashlib.sha256((root / name).read_bytes()).hexdigest()


assets = {}
for f in sorted(root.rglob("*")):
    name = f.relative_to(root).as_posix()
    if not f.is_file() or name.endswith(".symbols") or name == "miau-sw.js":
        continue
    # Other files under canvaskit/ still work: the worker leaves them to the network.
    if name.startswith(("assets/", "icons/")) or name in {"flutter.js", "version.json"} or (
        name in required and not name.startswith("canvaskit/")
    ):
        assets[name] = digest(name)
engine_hashes = {key: {name: digest(name) for name in names} for key, names in engines.items()}
# The worker is part of the version, so a worker-only change gets its own cache.
version = hashlib.sha256(
    json.dumps([assets, engine_hashes, digest("miau-sw.js")]).encode()
).hexdigest()[:20]
(root / "miau-offline-manifest.js").write_text(
    "self.MIAU_BUILD = " + json.dumps(version) + ";\n" +
    "self.MIAU_PUBLIC_ASSETS = " + json.dumps(assets) + ";\n" +
    "self.MIAU_ENGINES = " + json.dumps(engine_hashes) + ";\n"
)
print("Public app-shell build", version, len(assets), "assets")
