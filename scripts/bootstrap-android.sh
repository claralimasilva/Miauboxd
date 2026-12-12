#!/usr/bin/env bash
set -euo pipefail
if [[ ! -f android/app/build.gradle.kts ]]; then
  tmp="$(mktemp -d)"
  trap 'rm -rf "$tmp"' EXIT
  flutter create --platforms=android --org com.clara --project-name miauboxd "$tmp/miauboxd"
  cp -a "$tmp/miauboxd/android" .
  cp "$tmp/miauboxd/.metadata" .metadata
fi
python3 - <<'PY'
from pathlib import Path
import re

settings = Path("android/settings.gradle.kts")
text = settings.read_text()
mirror = "https://maven-central.storage-download.googleapis.com/maven2/"
if mirror not in text:
    text, count = re.subn(
        r"(?m)^(\s*)mavenCentral\(\)\s*$",
        lambda match: (
            f'{match.group(1)}maven {{ url = uri("{mirror}") }}\n'
            f"{match.group(1)}mavenCentral()"
        ),
        text,
    )
    if count == 0:
        raise SystemExit(f"No mavenCentral() repositories found in {settings}")
    settings.write_text(text)
PY
python3 -c 'import PIL' || python3 -m pip install --user Pillow
python3 - <<'ASSETS'
from pathlib import Path
from PIL import Image, ImageOps, ImageDraw

res = Path("android/app/src/main/res")
icon = Image.open("assets/icon.png").convert("RGBA")
icon = icon.crop(icon.getbbox())
for density, size in {"mdpi":48,"hdpi":72,"xhdpi":96,"xxhdpi":144,"xxxhdpi":192}.items():
    folder = res / ("mipmap-" + density)
    folder.mkdir(parents=True, exist_ok=True)
    canvas = Image.new("RGBA", (size, size), (255, 220, 234, 255))
    art = ImageOps.contain(icon, (size, size), Image.Resampling.LANCZOS)
    canvas.alpha_composite(art, ((size-art.width)//2,(size-art.height)//2))
    canvas.save(folder / "ic_launcher.png")
    folder = res / ("drawable-" + density)
    folder.mkdir(parents=True, exist_ok=True)
    n = size // 2
    # Render a simple cat face at high resolution, then antialias to 24dp.
    mask = Image.new("RGBA", (96, 96))
    draw = ImageDraw.Draw(mask)
    white = (255, 255, 255, 255)
    draw.line([(17, 54), (17, 15), (36, 32), (60, 32), (79, 15), (79, 54)], fill=white, width=7, joint="curve")
    draw.arc((17, 27, 79, 80), 0, 180, fill=white, width=7)
    draw.ellipse((31, 46, 39, 54), fill=white)
    draw.ellipse((57, 46, 65, 54), fill=white)
    draw.line([(44, 59), (48, 63), (52, 59)], fill=white, width=5, joint="curve")
    mask.resize((n, n), Image.Resampling.LANCZOS).save(folder / "ic_notification.png")
    large = Image.new("RGBA", (size, size))
    art = ImageOps.contain(icon, (size, size), Image.Resampling.LANCZOS)
    large.alpha_composite(art, ((size-art.width)//2, (size-art.height)//2))
    large.save(folder / "ic_notification_large.png")
ASSETS
sed -i 's/android:label="miauboxd"/android:label="Miauboxd"/' android/app/src/main/AndroidManifest.xml
python3 - <<'PY'
from pathlib import Path
path = Path('android/app/src/main/AndroidManifest.xml')
text = path.read_text()
if 'android.permission.INTERNET' not in text:
    text = text.replace('<application', '<uses-permission android:name="android.permission.INTERNET" />\n    <application', 1)
    path.write_text(text)
PY

mkdir -p android/app/src/main/res/raw
cp android-res/raw/miau_alerta.wav android/app/src/main/res/raw/miau_alerta.wav
printf '%s\n' '<resources xmlns:tools="http://schemas.android.com/tools" tools:keep="@raw/miau_alerta" />' > android/app/src/main/res/raw/keep.xml

# Install native services into generated Android project.
cp android-res/kotlin/MainActivity.kt android/app/src/main/kotlin/com/clara/miauboxd/MainActivity.kt
python3 - <<'PY'
from pathlib import Path
path = Path('android/app/src/main/AndroidManifest.xml')
text = path.read_text()
for permission in ('POST_NOTIFICATIONS', 'VIBRATE', 'REQUEST_INSTALL_PACKAGES'):
    name = 'android.permission.' + permission
    if name not in text:
        text = text.replace('<application', '<uses-permission android:name="' + name + '" />\n    <application', 1)
path.write_text(text)
PY
