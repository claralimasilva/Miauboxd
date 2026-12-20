#!/usr/bin/env bash
set -euo pipefail
mkdir -p integration_test
cp scripts/qa/android_epub_reader.dart integration_test/android_epub_reader_test.dart
python3 - <<'PY'
from pathlib import Path
p=Path("pubspec.yaml")
s=p.read_text()
if "\n  integration_test:" not in s:
    assert s.count("dev_dependencies:\n")==1
    p.write_text(s.replace("dev_dependencies:\n", "dev_dependencies:\n  integration_test:\n    sdk: flutter\n", 1))
PY
flutter pub get
bash scripts/bootstrap-android.sh
flutter test integration_test/android_epub_reader_test.dart -d emulator-5554
