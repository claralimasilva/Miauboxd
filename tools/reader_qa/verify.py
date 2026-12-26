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

def resolve_backup_resource(reference, resource_dump):
    """Verify the packaged resource reference and its exact default XML path.

    AAPT2's table output identifies the package, 32-bit resource ID, type/name
    and each configured value. Disallow overlays/qualifiers, aliases, alternate
    paths and unresolved values. Unknown tool formats fail closed.
    """
    package = None
    entry = None
    matches = []
    for line in resource_dump.splitlines():
        p = re.fullmatch(r"\s*Package name=(\S+) id=[0-9a-fA-F]+\s*", line)
        if p:
            package, entry = p.group(1), None
            continue
        r = re.match(r"\s*resource (0x[0-9a-fA-F]{8}) (\S+)(?:\s.*)?$", line)
        if r:
            entry = None
            if package == PACKAGE and r.group(2) in (
                "xml/readerqa_data_extraction",
                PACKAGE + ":xml/readerqa_data_extraction",
            ):
                entry = [r.group(1).lower(), []]
                matches.append(entry)
            continue
        if re.match(r"\s*type\s+", line):
            entry = None
            continue
        if entry is not None and line.strip():
            entry[1].append(line.strip())
    if len(matches) != 1:
        raise ValueError("Cannot uniquely resolve QA backup resource")
    resource_id, values = matches[0]
    if len(values) != 1:
        raise ValueError("QA backup resource must have exactly one default XML")
    value = re.fullmatch(
        r"\(\) \(file\) (res/(?:xml/readerqa_data_extraction|[A-Za-z0-9_-]{1,20})\.xml) type=XML",
        values[0],
    )
    if value is None:
        raise ValueError("QA backup resource is not the sole reviewed default XML")
    # AAPT2 release optimization may shorten the *physical* path; identity
    # remains the uniquely mapped package/name/id. The returned path is the
    # only XML that may be decoded and must still pass all exclusion checks.
    resource_path = value.group(1)
    named = (
        "@xml/readerqa_data_extraction",
        "@" + PACKAGE + ":xml/readerqa_data_extraction",
    )
    numeric = re.fullmatch(r"@(?:ref/)?(0x[0-9a-fA-F]{8})", reference or "")
    if reference not in named and (numeric is None or numeric.group(1).lower() != resource_id):
        raise ValueError("Manifest references a different/unresolved backup resource")
    return resource_path

def verify_manifest(raw, resource_dump):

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
    backup_path = resolve_backup_resource(attr(app, "dataExtractionRules"), resource_dump)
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
    return backup_path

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

def decode_verified_backup_rules(archive_path, apk, apkanalyzer, run=subprocess.check_output):
    # Resolve before decoding. Never accept a separately supplied XML file.
    with zipfile.ZipFile(apk) as archive:
        if archive.namelist().count(archive_path) != 1:
            raise ValueError("Mapped backup XML missing or duplicated in APK")
        if archive.getinfo(archive_path).file_size > 64 * 1024:
            raise ValueError("Mapped backup XML unexpectedly large")
    raw = run([str(apkanalyzer), "resources", "xml", "--file",
               "/" + archive_path, str(apk)])
    verify_backup_rules(raw)
    return raw

def verify_der_response(output, expected):
    # This is our own Java helper's deliberately fixed single-line response,
    # not the SDK CLI's human-readable signer formatting.
    if output != "QA_SIGNER_SHA256=" + expected + "\n":
        raise ValueError("QA certificate helper did not return exact verified fingerprint")
    return expected

def verify_der_signature(apksigner, apk, expected, run=subprocess.check_output):
    if not re.fullmatch(r"[0-9a-f]{64}", expected):
        raise ValueError("Invalid expected QA certificate fingerprint")
    jar = Path(apksigner).parent / "lib/apksigner.jar"
    helper = Path(__file__).resolve().with_name("VerifyQaApk.java")
    try:
        output = run(
            ["java", "--class-path", str(jar), str(helper), str(apk), expected],
            text=True,
        )
    except subprocess.CalledProcessError:
        raise ValueError("QA APK DER certificate verification failed") from None
    return verify_der_response(output, expected)

def verify_signature(apksigner, apk, keystore, run=subprocess.check_output):
    try:
        cert = run([
            "keytool", "-exportcert", "-keystore", str(keystore),
            "-storetype", "PKCS12", "-storepass", "android", "-alias", "androiddebugkey",
        ], stderr=subprocess.DEVNULL)
    except subprocess.CalledProcessError:
        raise ValueError("Unable to read disposable QA public certificate") from None
    if not cert:
        raise ValueError("Disposable QA public certificate is empty")
    expected = hashlib.sha256(cert).hexdigest()
    # Keep the SDK CLI's cryptographic verification gate. Its localized/
    # version-specific display text is irrelevant to signer identity.
    run([str(apksigner), "verify", str(apk)], text=True)
    return verify_der_signature(apksigner, apk, expected, run)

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
    apk, source, sha, manifest, rules, resources, apkanalyzer, apksigner, keystore = sys.argv[1:]
    apk, source, manifest = Path(apk), Path(source), Path(manifest)
    if not re.fullmatch(r"[0-9a-f]{40}", sha):
        raise ValueError("Invalid source SHA")
    backup_path = verify_manifest(manifest.read_bytes(), Path(resources).read_text())
    backup_rules = decode_verified_backup_rules(backup_path, apk, apkanalyzer)
    Path(rules).write_bytes(backup_rules)
    signature = verify_signature(apksigner, apk, Path(keystore))
    verify_contents(apk, source, sha)
    print("Verified package:", PACKAGE)
    print("Verified resolved backup XML:", backup_path)
    print("Verified source SHA:", sha)
    print("Verified QA certificate SHA-256:", signature)
    print("Verified APK SHA-256:", hashlib.sha256(apk.read_bytes()).hexdigest())
