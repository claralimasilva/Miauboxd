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
for palette in ('original', 'neutral'):
    for theme in ('light', 'dark'):
        root = ET.Element('map')
        ET.SubElement(root, 'string', name='flutter.theme_mode').text = theme
        ET.SubElement(root, 'string', name='flutter.miau_palette').text = palette
        ET.SubElement(root, 'string', name='flutter.library_v1').text = json.dumps(entries, ensure_ascii=False)
        ET.ElementTree(root).write(f'/tmp/miauboxd-{palette}-{theme}.xml', encoding='utf-8', xml_declaration=True)
PY
for palette in original neutral; do
for theme in light dark; do
  label="$palette-$theme"
  adb shell am force-stop com.clara.miauboxd
  adb shell run-as com.clara.miauboxd mkdir -p shared_prefs
  adb shell -T 'run-as com.clara.miauboxd sh -c "cat > shared_prefs/FlutterSharedPreferences.xml"' < "/tmp/miauboxd-$label.xml"
  adb shell run-as com.clara.miauboxd cat shared_prefs/FlutterSharedPreferences.xml | grep -Fq 'demo-series'
  adb shell am start -W -n com.clara.miauboxd/.MainActivity
  mkdir -p screenshot-diagnostics
  ready=0
  for attempt in $(seq 1 12); do
    sleep 5
    adb shell uiautomator dump /sdcard/miauboxd-window.xml || continue
    adb pull /sdcard/miauboxd-window.xml "screenshot-diagnostics/$label.xml" || continue
    # The debug APK has an older version than the published release.
    # Dismiss the real update dialog without downloading anything.
    if grep -Fq 'Nova versão' "screenshot-diagnostics/$label.xml"; then
      coords="$(python3 - "screenshot-diagnostics/$label.xml" <<'PY'
import re
import sys
import xml.etree.ElementTree as ET
for node in ET.parse(sys.argv[1]).iter('node'):
    if 'Depois' in (node.get('text'), node.get('content-desc')):
        x1, y1, x2, y2 = map(int, re.findall(r'\d+', node.get('bounds')))
        print((x1 + x2) // 2, (y1 + y2) // 2)
        break
PY
)"
      if [[ -n "$coords" ]]; then
        read -r x y <<< "$coords"
        adb shell input tap "$x" "$y"
      fi
      continue
    fi
    if grep -qi 'Lançamentos' "screenshot-diagnostics/$label.xml" &&
       grep -qi 'Série de demonstração' "screenshot-diagnostics/$label.xml"; then
      ready=1
      break
    fi
  done
  if [[ "$ready" != 1 ]]; then
    adb exec-out screencap -p > "screenshot-diagnostics/$label.png"
    adb logcat -d -t 1500 > "screenshot-diagnostics/$label.log"
    echo "::error::Expected app content not found for $theme; inspect screenshot-diagnostics"
    exit 1
  fi
  bash scripts/capture-screenshots.sh "$theme" inicio "$palette"
done
done
python3 - <<'PY'
from PIL import Image, ImageChops
from itertools import combinations
paths = ['inicio-light.png', 'inicio-dark.png', 'inicio-light-neutral.png', 'inicio-dark-neutral.png']
images = [Image.open('docs/screenshots/' + path).convert('RGB') for path in paths]
for a, b in combinations(images, 2):
    assert a.size == b.size
    assert ImageChops.difference(a, b).getbbox(), 'Screenshots identical'
PY
