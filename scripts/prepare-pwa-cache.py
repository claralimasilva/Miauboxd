"""Create an immutable, build-specific manifest of public app-shell assets."""
import hashlib
import json
from pathlib import Path

root = Path("build/web")
required = {"index.html", "main.dart.js", "flutter_bootstrap.js", "manifest.json",
            "miau-push.js", "sqlite3.wasm", "sqflite_sw.js"}
files = []
for f in sorted(root.rglob("*")):
    if not f.is_file():
        continue
    name = f.relative_to(root).as_posix()
    if name in {"miau-sw.js", "miau-offline-manifest.js", "flutter_service_worker.js"}:
        continue
    if name.startswith(("assets/", "canvaskit/", "icons/")) or name in required or name in {
        "flutter.js", "version.json", "main.dart.wasm", "main.dart.mjs", "flutter_bootstrap.js"
    }:
        files.append((name, hashlib.sha256(f.read_bytes()).hexdigest()))
missing = required - {name for name, _ in files}
if missing:
    raise SystemExit("Missing PWA files: " + ", ".join(sorted(missing)))
version = hashlib.sha256(json.dumps(files).encode()).hexdigest()[:20]
(root / "miau-offline-manifest.js").write_text(
    "self.MIAU_BUILD = " + json.dumps(version) + ";\n" +
    "self.MIAU_PUBLIC_ASSETS = " + json.dumps([name for name, _ in files]) + ";\n"
)
print("Public app-shell build", version, len(files), "assets")
