#!/usr/bin/env python3
"""Stage a separate offline QA APK from exactly reviewed reader sources.

No production bootstrap is used. The reader body is extracted byte-for-byte;
only unrelated account/attachment revision notifiers and sync record types are
provided in a local test facade. No storage or transport implementation exists.
"""
import hashlib
import re
import shutil
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
TEMPLATES = Path(__file__).resolve().parent
EXPECTED = {
    "lib/local_epub_reader.dart": "fba85dea2d1fcc7e2bbbf0d696fb60c7454d3b2c",
    "lib/reader_volume_keys.dart": "f97290d910eb03923cc5eb501e559a9120c2638e",
    "lib/local_epub.dart": "3d09566176048e2b8d8f7342cff31dbe592268bc",
    "lib/epub_kosync_anchor.dart": "d3eb0c65b7698dc20e0e8b6e5ff6b0356db4bd3e",
    "lib/ao3_import_metadata.dart": "6ac64e2d88017eef96ca32530545c8916b3138d8",
    "lib/epub_embedded_font.dart": "b2b10c8029b5c70d1d5b51f78dd29252c7d85157",
    "lib/epub_renderer_snapshot.dart": "f062bb7b16e1f6007de5aa9c0ee0ff8f10a01e51",
    "lib/local_book_css.dart": "d996911bd8d546fee2b64dc98fc65a571c2b607b",
    "lib/epub_reading_viewport.dart": "c03710203ccafc3bb18166c1d246800eb99dfc28",
    "lib/epub_native_paginated_viewport.dart": "112cd28f9b213bf8d6c716c46837d3e95d59afb8",
    "lib/epub_native_flow.dart": "1ace8cf50b3fb17e926699b58dad10c6b0600f52",
    "lib/epub_renderer_host_android.dart": "09319ac3fee77e093cb105fbfee3323708f5d3ce",
    "lib/miau_spacing.dart": "a7d9d047d38e7669908d2b706c043538b12ce92f",
    "android-res/kotlin/EpubFontView.kt": "e46bbc1404d7fe0b56dea90ed0dc5f849f6ec753",
    "android-res/kotlin/ReaderFocusBars.kt": "6966d54e3b28833cb5c8362bd0e5b45cb182288f",
    "web/epub_font_session/host.html": "674d60e8b6641f3673edda125ac9a2edf33d920a",
    "web/epub_font_session/android_host.mjs": "5f759c44bf6918e8f5c9d2aef6bd1da43beef58e",
    "web/epub_font_session/bootstrap.mjs": "5b2fb7e31681e5a655de8d00fb2d9b4d228b6f3f",
    "web/epub_font_session/section_host.mjs": "0ae9f40ff071e263e4c1d4d89f1f832590089519",
    "web/epub_font_session/section_document.mjs": "809ca8e63dec1ea458c3c2186ab4dfb0fe5eb1ef",
    "web/epub_font_session/transient_font_session.mjs": "5abf45ae192ebc2f62424eb8624e0b540ef4ccbe",
    "assets/fonts/Quicksand.ttf": "03482442e553ad861f9aa370b0a257483b137f2c",
    "assets/fonts/Nunito.ttf": "2ec1f4b0676c83ef33049db87b311171699e9192"
}
PACKAGE = "com.clara.miauboxd.readerqa"
ORIGINAL_PACKAGE = "com.clara.miauboxd"
READER_MARKER = b"enum _KoSyncReaderAction { lookup, send }\n"

READER_IMPORTS = b"""// ignore_for_file: deprecated_member_use
import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart' as reader_gestures
    show DragStartBehavior, PointerDeviceKind, PointerDownEvent, PointerEvent, PointerMoveEvent;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart'
    show RenderAbstractViewport, RenderParagraph, ScrollDirection;
import 'package:flutter/semantics.dart' show CustomSemanticsAction;
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'epub_renderer_snapshot.dart';
import 'epub_renderer_host_android.dart';
import 'epub_native_paginated_viewport.dart';
import 'epub_reading_viewport.dart';
import 'local_book_css.dart';
import 'local_epub.dart';
import 'miau_spacing.dart';
import 'reader_volume_keys.dart';
import 'qa_local_state.dart';

"""

LOCAL_FACADE = """// QA-only inert revisions, and type-only records for null callbacks.
// No account or attachment store; no sync implementation.
import 'package:flutter/foundation.dart';

class MiauCloud {
  static final localAccountRevision = ValueNotifier<int>(0);
}

class EpubShelf {
  static final revision = ValueNotifier<int>(0);
}

enum KoSyncPreviewStatus { found, empty, account, incompatible, unavailable }
enum KoSyncPushStatus { sent, account, incompatible, stale, unconfirmed }

typedef KoSyncPreview = ({
  KoSyncPreviewStatus status,
  double? fraction,
  DateTime? updatedAt,
  String? pointer,
});

typedef KoSyncSendDraft = ({
  bool exact,
  KoSyncPreview remote,
  Future<KoSyncPushStatus> Function(bool allowApproximate) submit,
});
"""

PUBSPEC = """name: miauboxd_readerqa
description: Offline isolated Miauboxd reader QA.
publish_to: none
version: 0.0.1+1
environment:
  sdk: '>=3.14.0 <4.0.0'
dependencies:
  flutter:
    sdk: flutter
  flutter_localizations:
    sdk: flutter
  shared_preferences: ^2.5.3
  archive: ^4.7.1
  crypto: ^3.0.7
  xml: ^7.2.0
  html: ^0.15.6
flutter:
  uses-material-design: true
  assets:
    - web/epub_font_session/
  fonts:
    - family: Quicksand
      fonts:
        - asset: assets/fonts/Quicksand.ttf
    - family: Nunito
      fonts:
        - asset: assets/fonts/Nunito.ttf
"""

MANIFEST = """<manifest xmlns:android="http://schemas.android.com/apk/res/android"
    xmlns:tools="http://schemas.android.com/tools">
    <application android:label="Miauboxd Reader QA"
        android:name="${applicationName}" android:icon="@mipmap/ic_launcher"
        android:allowBackup="false" android:fullBackupContent="false"
        android:dataExtractionRules="@xml/readerqa_data_extraction"
        android:usesCleartextTraffic="false">
        <activity android:name=".MainActivity" android:exported="true"
            android:launchMode="singleTop" android:taskAffinity=""
            android:theme="@style/LaunchTheme" android:hardwareAccelerated="true"
            android:windowSoftInputMode="adjustResize"
            android:configChanges="orientation|keyboardHidden|keyboard|screenSize|smallestScreenSize|locale|layoutDirection|fontScale|screenLayout|density|uiMode">
            <meta-data android:name="io.flutter.embedding.android.NormalTheme"
                android:resource="@style/NormalTheme" />
            <intent-filter>
                <action android:name="android.intent.action.MAIN" />
                <category android:name="android.intent.category.LAUNCHER" />
            </intent-filter>
        </activity>
        <!-- Unneeded AndroidX profile install command receiver in QA. -->
        <receiver android:name="androidx.profileinstaller.ProfileInstallReceiver" tools:node="remove" />
        <meta-data android:name="flutterEmbedding" android:value="2" />
    </application>
</manifest>
"""

def git_blob(data):
    return hashlib.sha1(b"blob " + str(len(data)).encode() + b"\0" + data).hexdigest()

def checked(path):
    data = (ROOT / path).read_bytes()
    if git_blob(data) != EXPECTED[path]:
        raise ValueError("Reviewed reader input changed: " + path)
    return data

def bind_qa_signing(gradle_text):
    """Binding inside the generated QA project only; no official Gradle edits."""
    expected = 'signingConfig = signingConfigs.getByName("debug")'
    if gradle_text.count(expected) != 1 or gradle_text.count("android {\n") != 1:
        raise ValueError("Unexpected generated Android debug signing configuration")
    injected = '''android {
    signingConfigs.getByName("debug").apply {
        storeFile = project.file(System.getenv("READER_QA_KEYSTORE") ?: error("QA signing key missing"))
        storePassword = "android"
        keyAlias = "androiddebugkey"
        keyPassword = "android"
        storeType = "PKCS12"
    }
'''
    result = gradle_text.replace("android {\n", injected, 1)
    if result.count(expected) != 1 or result.count("READER_QA_KEYSTORE") != 1:
        raise ValueError("QA signing configuration not uniquely bound")
    return result

def generate_qa_debug_keystore(destination):
    key = destination.with_name(destination.name + "-signing.jks")
    if key.exists():
        raise ValueError("QA signing keystore must be newly generated")
    # Standard disposable Android debug credentials, never production or user
    # secrets. Suppress keytool's command/diagnostic output; do not upload key.
    result = subprocess.run([
        "keytool", "-genkeypair", "-noprompt", "-keystore", str(key),
        "-storetype", "PKCS12", "-alias", "androiddebugkey",
        "-keyalg", "RSA", "-keysize", "2048", "-validity", "3650",
        "-dname", "CN=Miauboxd Reader QA Debug,O=Local QA,C=BR",
        "-storepass", "android", "-keypass", "android",
    ], capture_output=True)
    if result.returncode != 0 or not key.is_file():
        raise ValueError("Could not generate disposable QA debug keystore")
    key.chmod(0o600)
    return key

def stage(destination):
    destination = destination.resolve()
    if destination == ROOT or ROOT in destination.parents or destination.exists():
        raise ValueError("Use a new disposable directory outside the checkout")
    for path in EXPECTED:
        checked(path)
    subprocess.run([
        "flutter", "create", "--no-pub", "--platforms=android", "--org", "com.clara",
        "--project-name", "miauboxd_readerqa", str(destination),
    ], check=True)
    (destination / "pubspec.yaml").write_text(PUBSPEC)
    # The template test imports its generated MyApp, not the QA application.
    shutil.rmtree(destination / "test", ignore_errors=True)
    (destination / "analysis_options.yaml").unlink(missing_ok=True)

    for path in EXPECTED:
        if path == "lib/local_epub_reader.dart" or path == "lib/reader_volume_keys.dart":
            continue
        data = checked(path)
        if path.startswith("android-res/kotlin/"):
            target = destination / "android/app/src/main/kotlin/com/clara/miauboxd/readerqa" / Path(path).name
            marker = ("package " + ORIGINAL_PACKAGE + "\n").encode()
            if not data.startswith(marker):
                raise ValueError("Unexpected Kotlin package")
            data = ("package " + PACKAGE + "\n").encode() + data[len(marker):]
        else:
            target = destination / path
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_bytes(data)

    original = checked("lib/local_epub_reader.dart")
    if original.count(READER_MARKER) != 1:
        raise ValueError("Reader extraction boundary changed")
    body = original[original.index(READER_MARKER):]
    extracted = destination / "lib/local_epub_reader.dart"
    extracted.write_bytes(READER_IMPORTS + body)
    if not extracted.read_bytes().endswith(body):
        raise ValueError("Reader extraction changed source body")
    # Exact ReaderVolumeKeys implementation; only offline revision facade import.
    volume = checked("lib/reader_volume_keys.dart")
    old_import = b"import 'cloud_backup.dart';"
    if volume.count(old_import) != 1:
        raise ValueError("Unexpected volume dependency")
    (destination / "lib/reader_volume_keys.dart").write_bytes(
        volume.replace(old_import, b"import 'qa_local_state.dart';")
    )
    (destination / "lib/qa_local_state.dart").write_text(LOCAL_FACADE)
    shutil.copyfile(TEMPLATES / "main.dart.in", destination / "lib/main.dart")

    android = destination / "android/app"
    generated_kotlin = android / "src/main/kotlin/com/clara/miauboxd_readerqa"
    shutil.rmtree(generated_kotlin)
    activity = android / "src/main/kotlin/com/clara/miauboxd/readerqa/MainActivity.kt"
    shutil.copyfile(TEMPLATES / "MainActivity.kt.in", activity)
    gradle = android / "build.gradle.kts"
    text = gradle.read_text()
    for field in ("namespace", "applicationId"):
        text, count = re.subn(
            rf'({field}\s*=\s*)"com\.clara\.miauboxd_readerqa"',
            rf'\1"{PACKAGE}"', text,
        )
        if count != 1:
            raise ValueError("Unexpected generated Android Gradle " + field)
    # Bind the generated release variant's existing debug signing assignment
    # to our newly generated disposable QA certificate, not HOME's default.
    gradle.write_text(bind_qa_signing(text))
    generate_qa_debug_keystore(destination)
    (android / "src/main/AndroidManifest.xml").write_text(MANIFEST)
    for flavor in ("debug", "profile"):
        # The generated template adds INTERNET in these manifests. No such
        # capability must exist in any QA variant; only release-AOT is shipped.
        (android / "src" / flavor / "AndroidManifest.xml").unlink(missing_ok=True)
    xml_dir = android / "src/main/res/xml"
    xml_dir.mkdir(parents=True, exist_ok=True)
    domains = ("root", "file", "database", "sharedpref", "external",
               "device_root", "device_file", "device_database", "device_sharedpref")
    exclusions = "".join(f'<exclude domain="{d}" path="." />' for d in domains)
    (xml_dir / "readerqa_data_extraction.xml").write_text(
        "<data-extraction-rules><cloud-backup>" + exclusions + "</cloud-backup>"
        "<device-transfer>" + exclusions + "</device-transfer></data-extraction-rules>"
    )
    return hashlib.sha256(body).hexdigest()

if __name__ == "__main__":
    digest = stage(Path(sys.argv[1]))
    print("Exact reader body SHA-256:", digest)
