#!/usr/bin/env python3
"""Create a separate QA project.

    stage.py DESTINATION BOOK.epub    one synthetic book, open to DevTools
    stage.py DESTINATION --arquivo    opens a file the person picks

Both copy only the parser and the isolated reader. There is no production
module, credential, permission or signing key in the result. The second one
never enables WebView debugging, because it may hold somebody's own book.
"""
import shutil
import subprocess
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
TEMPLATE_PACKAGE = 'com.clara.miauboxd.viewportqa'
INSPECT = 'WebView.setWebContentsDebuggingEnabled(true)'
LIB = ('epub_viewport_book', 'epub_viewport_reader', 'epub_viewport_page',
       'miau_spacing', 'local_epub', 'epub_kosync_anchor', 'ao3_import_metadata',
       'epub_embedded_font', 'epub_renderer_snapshot', 'local_book_css')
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


# A library must not be able to bring the permission back in the merge.
NO_NETWORK = '''<manifest xmlns:android="http://schemas.android.com/apk/res/android"
    xmlns:tools="http://schemas.android.com/tools">
    <uses-permission android:name="android.permission.INTERNET" tools:node="remove" />
    <uses-permission android:name="android.permission.ACCESS_NETWORK_STATE" tools:node="remove" />
'''


def swap(text, old, new):
    if text.count(old) != 1:
        raise SystemExit(f'Expected exactly one: {old}')
    return text.replace(old, new)


def file_manifest():
    text = swap(MANIFEST, MANIFEST.split('\n', 1)[0] + '\n', NO_NETWORK)
    text = swap(text, 'Miau Viewport QA', 'Miau EPUB QA')
    text = swap(text, '.MainActivity', '.FileActivity')
    # A 32 MiB book is held twice while it crosses to Flutter.
    return swap(text, 'android:allowBackup="false"', 'android:allowBackup="false" android:largeHeap="true"')


def main():
    own_file = sys.argv[2] == '--arquivo'
    name = 'viewportarquivo' if own_file else 'viewportqa'
    package = f'com.clara.miauboxd.{name}'
    out = Path(sys.argv[1]).resolve()
    if out.exists() or ROOT in out.parents:
        raise SystemExit('Use a new directory outside the repository')
    subprocess.run(['flutter', 'create', '--no-pub', '--platforms=android', '--org',
                    'com.clara.miauboxd', '--project-name', name, str(out)], check=True)
    shutil.rmtree(out / 'test')
    pubspec = PUBSPEC
    if own_file:
        pubspec = swap(pubspec, 'name: viewportqa', f'name: {name}')
        pubspec = swap(pubspec, '    - assets/livro.epub\n', '')
        pubspec = swap(pubspec, 'flutter:\n  uses-', 'dev_dependencies:\n  flutter_test:\n    sdk: flutter\nflutter:\n  uses-')
    (out / 'pubspec.yaml').write_text(pubspec)
    for module in LIB:
        shutil.copy(ROOT / f'lib/{module}.dart', out / f'lib/{module}.dart')
    shutil.copy(HERE / ('arquivo' if own_file else 'app') / 'main.dart.in', out / 'lib/main.dart')
    shutil.copytree(ROOT / 'assets/epub_viewport', out / 'assets/epub_viewport')
    session = out / 'web/epub_font_session'
    session.mkdir(parents=True)
    shutil.copy(ROOT / 'web/epub_font_session/transient_font_session.mjs', session)
    source = out / 'android/app/src'
    kotlin = source / 'main/kotlin' / package.replace('.', '/')
    if not (kotlin / 'MainActivity.kt').exists():
        raise SystemExit('Unexpected Flutter Android template')

    def native(path, old=TEMPLATE_PACKAGE):
        return swap(path.read_text(), f'package {old}', f'package {package}')

    activity = native(HERE / 'app/MainActivity.kt.in')
    if own_file:
        activity = swap(activity, INSPECT, INSPECT.replace('true', 'false'))
        (kotlin / 'FileActivity.kt').write_text(native(HERE / 'arquivo/FileActivity.kt.in'))
        java = source / 'main/java' / package.replace('.', '/')
        java.mkdir(parents=True)
        for helper in ('BoundedBook', 'BookPick'):
            (java / f'{helper}.java').write_text(native(HERE / f'arquivo/{helper}.java'))
        (out / 'test').mkdir()
        shutil.copy(HERE / 'arquivo/arquivo_test.dart.in', out / 'test/arquivo_test.dart')
    else:
        shutil.copy(Path(sys.argv[2]).resolve(), out / 'assets/livro.epub')
    (kotlin / 'MainActivity.kt').write_text(activity)
    for shared in ('ReaderVolumeKeyGate', 'EpubViewportView'):
        (kotlin / f'{shared}.kt').write_text(
            native(ROOT / f'android-res/kotlin/{shared}.kt', 'com.clara.miauboxd'))
    (source / 'main/AndroidManifest.xml').write_text(file_manifest() if own_file else MANIFEST)
    # The template asks for INTERNET in these two; no variant may have it.
    for flavor in ('debug', 'profile'):
        (source / flavor / 'AndroidManifest.xml').unlink(missing_ok=True)


if __name__ == '__main__':
    main()
