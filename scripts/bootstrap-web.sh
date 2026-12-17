#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
flutter pub get
dart run sqflite_common_ffi_web:setup --force
test -s web/sqlite3.wasm
test -s web/sqflite_sw.js
mkdir -p web/icons
python3 - <<'PY'
from PIL import Image
from pathlib import Path
source = Image.open('assets/icon.png').convert('RGBA')
source.save('web/icons/icon.png')
for size in (192, 512):
    image = source.copy()
    image.thumbnail((size, size), Image.Resampling.LANCZOS)
    canvas = Image.new('RGBA', (size, size), '#fff3f7')
    canvas.alpha_composite(image, ((size-image.width)//2, (size-image.height)//2))
    canvas.save(f'web/icons/icon-{size}.png')
    maskable = Image.new('RGBA', (size, size), '#fff3f7')
    safe = source.copy()
    safe.thumbnail((int(size * .64), int(size * .64)), Image.Resampling.LANCZOS)
    maskable.alpha_composite(safe, ((size-safe.width)//2, (size-safe.height)//2))
    maskable.save(f'web/icons/maskable-{size}.png')
PY
