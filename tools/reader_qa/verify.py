#!/usr/bin/env python3
"""Fail closed before making a Reader QA artifact available."""
import hashlib
import re
import subprocess
import sys
import zipfile
from pathlib import Path
from xml.etree import ElementTree as ET

PACKAGE = "com.clara.miauboxd.readerqa"
ANDROID = "{http://schemas.android.com/apk/res/android}"
LABEL = "Miauboxd Reader QA"

def attr(node, name):
    return node.get(ANDROID + name)

def verify_manifest(raw):
    root = ET.fromstring(raw)
    if root.get("package") != PACKAGE or attr(root, "sharedUserId") is not None:
        raise ValueError("QA package isolation failed")
    allowed_permission = PACKAGE + ".DYNAMIC_RECEIVER_NOT_EXPORTED_PERMISSION"
    for node in root:
        if node.tag.startswith("uses-permission") or node.tag == "permission":
            if attr(node, "name") != allowed_permission:
                raise ValueError("Unexpected permission: " + str(attr(node, "name")))
            if node.tag == "permission" and attr(node, "protectionLevel") not in ("signature", "0x2", "2"):
                raise ValueError("QA private permission must be signature only")
    app = root.find("application")
    if app is None or attr(app, "label") != LABEL:
        raise ValueError("QA label missing")
    for name in ("allowBackup", "fullBackupContent", "usesCleartextTraffic", "debuggable"):
        value = attr(app, name)
        if name == "debuggable" and value is None:
            continue
        if value != "false":
            raise ValueError("Unsafe application attribute: " + name)
    if not attr(app, "dataExtractionRules"):
        raise ValueError("Missing Android 12+ backup exclusions")
    for name in ("sharedUserId", "manageSpaceActivity", "backupAgent"):
        if attr(app, name) is not None:
            raise ValueError("Unexpected application capability: " + name)
    launcher = []
    for child in app:
        if child.tag not in ("activity", "activity-alias", "service", "receiver", "provider"):
            continue
        name = attr(child, "name") or ""
        exported = attr(child, "exported")
        if exported not in ("true", "false"):
            raise ValueError("Component export not explicit: " + name)
        if child.tag == "activity" and name in (".MainActivity", PACKAGE + ".MainActivity"):
            if exported != "true":
                raise ValueError("QA launcher unavailable")
            launcher.append(child)
        elif exported != "false":
            raise ValueError("Unexpected exported component: " + name)
        if child.tag == "provider" and attr(child, "grantUriPermissions") == "true":
            raise ValueError("Unexpected URI-sharing provider")
        if child not in launcher and child.findall("intent-filter"):
            raise ValueError("Unexpected non-launcher intent filter: " + name)
    if len(launcher) != 1:
        raise ValueError("Expected exactly one QA launcher")
    filters = launcher[0].findall("intent-filter")
    if len(filters) != 1 or [(n.tag, attr(n, "name")) for n in filters[0]] != [
        ("action", "android.intent.action.MAIN"), ("category", "android.intent.category.LAUNCHER")
    ]:
        raise ValueError("QA launcher must not accept deep links or shared files")

def verify_backup_rules(raw):
    root = ET.fromstring(raw)
    domains = {"root", "file", "database", "sharedpref", "external",
               "device_root", "device_file", "device_database", "device_sharedpref"}
    if root.tag != "data-extraction-rules" or [c.tag for c in root] != ["cloud-backup", "device-transfer"]:
        raise ValueError("Unexpected Android backup resource")
    for section in root:
        if any(child.tag != "exclude" or child.get("path") != "." for child in section):
            raise ValueError("Unexpected backup inclusion")
        if {child.get("domain") for child in section} != domains or len(section) != len(domains):
            raise ValueError("Backup resource does not exclude all local storage")

def verify_signature(apksigner, apk, keystore):
    cert = subprocess.check_output([
        "keytool", "-exportcert", "-keystore", str(keystore),
        "-storepass", "android", "-alias", "androiddebugkey",
    ])
    expected = hashlib.sha256(cert).hexdigest()
    output = subprocess.check_output(
        [str(apksigner), "verify", "--print-certs", str(apk)], text=True
    )
    signers = re.findall(r"Signer #\d+ certificate SHA-256 digest:\s*([0-9a-fA-F]+)", output)
    if [s.lower() for s in signers] != [expected]:
        raise ValueError("APK is not signed with exactly the local QA debug certificate")
    return expected

def verify_contents(apk, source, sha):
    # The isolated stage excludes the production cloud/integration modules.
    # Also scan the packaged uncompressed entries for their known embedded
    # credential/endpoint literals and common key shapes, without logging values.
    cloud = (source / "lib/cloud_backup.dart").read_text()
    forbidden = []
    for name in ("cloudKey", "cloudUrl"):
        values = re.findall(rf"const {name}\s*=\s*'([^']+)'", cloud)
        if len(values) != 1:
            raise ValueError("Could not establish credential exclusion baseline")
        forbidden.append(values[0])
    forbidden += ["miau-conta.vercel.app", "MIAU_DEV_PASSWORD_HASH", "google_app_id",
                  "firebase_messaging_auto_init_enabled"]
    prohibited_shapes = [
        rb"eyJ[A-Za-z0-9_-]{12,}\.[A-Za-z0-9_-]{12,}\.[A-Za-z0-9_-]{12,}",
        rb"AIza[0-9A-Za-z_-]{35}", rb"-----BEGIN (?:RSA |EC )?PRIVATE KEY-----",
    ]
    with zipfile.ZipFile(apk) as archive:
        source_seen = False
        seen = set()
        for item in archive.infolist():
            name = item.filename
            if name in seen:
                raise ValueError("Duplicate APK archive entry")
            seen.add(name)
            if item.file_size > 256 * 1024 * 1024:
                raise ValueError("Unexpected oversized APK entry")
            if any(w in name.lower() for w in ("google-services.json", "key.properties", ".jks", ".p12", ".pem")):
                raise ValueError("Unexpected credential file in APK")
            data = archive.read(item)
            if name.endswith("/libapp.so"):
                if sha.encode() not in data and sha.encode("utf-16-le") not in data:
                    raise ValueError("AOT application does not embed the QA source SHA")
                source_seen = True
            for token in forbidden:
                if token.encode() in data or token.encode("utf-16-le") in data:
                    raise ValueError("Production credential/config marker found in APK")
            if any(re.search(pattern, data) for pattern in prohibited_shapes):
                raise ValueError("Credential-like string found in APK")
        if not source_seen:
            raise ValueError("QA source SHA not embedded in AOT application")
        for name in ("host.html", "android_host.mjs", "bootstrap.mjs", "section_host.mjs",
                     "section_document.mjs", "transient_font_session.mjs"):
            relative = "web/epub_font_session/" + name
            bundled = "assets/flutter_assets/" + relative
            if bundled not in seen or archive.read(bundled) != (source / relative).read_bytes():
                raise ValueError("Reviewed renderer asset mismatch: " + name)
        # No production book/catalog assets or private document copies.
        prefix = "assets/flutter_assets/assets/"
        for name in seen:
            if name.startswith(prefix) and name not in (
                prefix + "fonts/Quicksand.ttf", prefix + "fonts/Nunito.ttf"
            ) and not name.endswith("/"):
                raise ValueError("Unexpected application asset: " + name)
    return True

if __name__ == "__main__":
    apk, source, sha, manifest, rules, apksigner, keystore = sys.argv[1:]
    apk, source, manifest = Path(apk), Path(source), Path(manifest)
    if not re.fullmatch(r"[0-9a-f]{40}", sha):
        raise ValueError("Invalid source SHA")
    verify_manifest(manifest.read_bytes())
    verify_backup_rules(Path(rules).read_bytes())
    signature = verify_signature(apksigner, apk, Path(keystore))
    verify_contents(apk, source, sha)
    print("Verified package:", PACKAGE)
    print("Verified source SHA:", sha)
    print("Verified QA certificate SHA-256:", signature)
    print("Verified APK SHA-256:", hashlib.sha256(apk.read_bytes()).hexdigest())
