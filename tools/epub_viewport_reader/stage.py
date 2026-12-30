#!/usr/bin/env python3
"""Create the separate QA project: stage.py DESTINATION BOOK.epub

It copies only the parser, the isolated reader and a synthetic book. There is no
production module, credential, permission or signing key in the result.
"""
import shutil
import subprocess
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
PACKAGE = 'com.clara.miauboxd.viewportqa'
LIB = ('epub_viewport_book', 'epub_viewport_reader', 'epub_viewport_page',
       'miau_spacing', 'local_epub', 'epub_kosync_anchor', 'ao3_import_metadata',
       'epub_embedded_font', 'epub_renderer_snapshot', 'local_book_css',
       'epub_anchor_codec')
PUBSPEC = '''name: viewportqa
publish_to: none
version: 0.0.1+1
environment:
  sdk: '>=3.8.0 <4.0.0'
dependencies:
  flutter:
    sdk: flutter
  archive: ^4.7.1
  crypto: ^3.0.7
  html: ^0.15.6
  xml: ^7.2.0
flutter:
  uses-material-design: true
  assets:
    - assets/livro.epub
    - assets/epub_viewport/
    - web/epub_font_session/
'''
MANIFEST = '''<manifest xmlns:android="http://schemas.android.com/apk/res/android">
    <application android:label="Miau Viewport QA" android:name="${applicationName}"
        android:icon="@mipmap/ic_launcher" android:allowBackup="false"
        android:usesCleartextTraffic="false">
        <activity android:name=".MainActivity" android:exported="true"
            android:launchMode="singleTop" android:theme="@style/LaunchTheme"
            android:hardwareAccelerated="true"
            android:configChanges="orientation|keyboardHidden|keyboard|screenSize|smallestScreenSize|locale|layoutDirection|fontScale|screenLayout|density|uiMode">
            <meta-data android:name="io.flutter.embedding.android.NormalTheme"
                android:resource="@style/NormalTheme" />
            <intent-filter>
                <action android:name="android.intent.action.MAIN" />
                <category android:name="android.intent.category.LAUNCHER" />
            </intent-filter>
        </activity>
        <meta-data android:name="flutterEmbedding" android:value="2" />
    </application>
</manifest>
'''


def main():
    out, book = Path(sys.argv[1]).resolve(), Path(sys.argv[2]).resolve()
    if out.exists() or ROOT in out.parents:
        raise SystemExit('Use a new directory outside the repository')
    subprocess.run(['flutter', 'create', '--no-pub', '--platforms=android', '--org',
                    'com.clara.miauboxd', '--project-name', 'viewportqa', str(out)], check=True)
    shutil.rmtree(out / 'test')
    (out / 'pubspec.yaml').write_text(PUBSPEC)
    for name in LIB:
        shutil.copy(ROOT / f'lib/{name}.dart', out / f'lib/{name}.dart')
    shutil.copy(HERE / 'app/main.dart.in', out / 'lib/main.dart')
    shutil.copytree(ROOT / 'assets/epub_viewport', out / 'assets/epub_viewport')
    session = out / 'web/epub_font_session'
    session.mkdir(parents=True)
    shutil.copy(ROOT / 'web/epub_font_session/transient_font_session.mjs', session)
    shutil.copy(book, out / 'assets/livro.epub')
    source = out / 'android/app/src'
    kotlin = source / 'main/kotlin' / PACKAGE.replace('.', '/')
    if not (kotlin / 'MainActivity.kt').exists():
        raise SystemExit('Unexpected Flutter Android template')
    shutil.copy(HERE / 'app/MainActivity.kt.in', kotlin / 'MainActivity.kt')
    gate = (ROOT / 'android-res/kotlin/ReaderVolumeKeyGate.kt').read_text()
    (kotlin / 'ReaderVolumeKeyGate.kt').write_text(
        gate.replace('package com.clara.miauboxd\n', f'package {PACKAGE}\n', 1))
    view = (ROOT / 'android-res/kotlin/EpubViewportView.kt').read_text()
    (kotlin / 'EpubViewportView.kt').write_text(
        view.replace('package com.clara.miauboxd\n', f'package {PACKAGE}\n', 1))
    (source / 'main/AndroidManifest.xml').write_text(MANIFEST)
    # The template asks for INTERNET in these two; no variant may have it.
    for flavor in ('debug', 'profile'):
        (source / flavor / 'AndroidManifest.xml').unlink(missing_ok=True)


if __name__ == '__main__':
    main()
