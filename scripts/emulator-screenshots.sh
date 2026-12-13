#!/usr/bin/env bash
set -euo pipefail
adb shell wm size 1080x2400
adb shell wm density 440
adb shell settings put system font_scale 1.0
adb install -r build/app/outputs/flutter-apk/app-debug.apk
adb shell pm grant com.clara.miauboxd android.permission.POST_NOTIFICATIONS || true
mkdir -p docs/screenshots
python3 - <<'PY'
import json
import xml.etree.ElementTree as ET
entries = [
    dict(id='demo-series', title='Série de demonstração', kind='series', status='active', total=24, progress=8),
    dict(id='demo-film', title='Filme de demonstração', kind='film', status='active'),
    dict(id='demo-anime', title='Anime de demonstração', kind='anime', status='active', total=12, progress=3),
    dict(id='demo-game', title='Jogo de demonstração', kind='game', status='active'),
]
for entry in entries:
    entry.setdefault('synopsis', '')
    entry.setdefault('total', 0)
    entry.setdefault('progress', 0)
    entry.setdefault('rating', 0)
    entry.setdefault('review', '')
for theme in ('light', 'dark'):
    root = ET.Element('map')
    ET.SubElement(root, 'string', name='flutter.theme_mode').text = theme
    ET.SubElement(root, 'string', name='flutter.library_v1').text = json.dumps(entries, ensure_ascii=False)
    ET.ElementTree(root).write('/tmp/miauboxd-' + theme + '.xml', encoding='utf-8', xml_declaration=True)
PY
for theme in light dark; do
  adb shell am force-stop com.clara.miauboxd
  adb shell run-as com.clara.miauboxd mkdir -p shared_prefs
  adb shell -T run-as com.clara.miauboxd sh -c "'cat > shared_prefs/FlutterSharedPreferences.xml'" < "/tmp/miauboxd-$theme.xml"
  adb shell am start -W -n com.clara.miauboxd/.MainActivity
  sleep 12
  adb shell uiautomator dump /sdcard/miauboxd-window.xml
  adb pull /sdcard/miauboxd-window.xml "/tmp/miauboxd-$theme-window.xml"
  grep -qi 'Lançamentos' "/tmp/miauboxd-$theme-window.xml"
  grep -qi 'Série de demonstração' "/tmp/miauboxd-$theme-window.xml"
  bash scripts/capture-screenshots.sh "$theme" inicio
done
python3 - <<'PY'
from PIL import Image, ImageChops
a = Image.open('docs/screenshots/inicio-light.png').convert('RGB')
b = Image.open('docs/screenshots/inicio-dark.png').convert('RGB')
assert a.size == b.size
assert ImageChops.difference(a, b).getbbox(), 'Screenshots identical'
PY
