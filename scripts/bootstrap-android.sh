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
python3 -c 'import PIL' 2>/dev/null || python3 -m pip install --user Pillow
python3 - <<'ASSETS'
from pathlib import Path
from PIL import Image, ImageOps, ImageDraw, ImageChops

res = Path("android/app/src/main/res")
# Full-resolution art for launcher layers; assets/icon.png is the smaller in-app copy.
icon = Image.open("android-res/icon.png").convert("RGBA")
icon = icon.crop(icon.getbbox())
# Remove uniform opaque white/near-white edge padding from legacy art.
# Retain internal white fur and details by cropping only the outer rectangle.
white_bg = Image.new('RGBA', icon.size, (255, 255, 255, 255))
visible = Image.alpha_composite(white_bg, icon).convert('RGB')
diff = ImageChops.difference(visible, Image.new('RGB', icon.size, 'white')).convert('L')
bounds = diff.point(lambda p: 255 if p > 18 else 0).getbbox()
if bounds:
    icon = icon.crop(bounds)
# Android 8+ adaptive icons use a 108dp layer with a 72dp nominal
# visible viewport. Providing explicit layers avoids OEMs wrapping the
# legacy square bitmap in an additional white, padded icon.
launcher_bg = (255, 220, 234, 255)
adaptive = res / "mipmap-anydpi-v26"
adaptive.mkdir(parents=True, exist_ok=True)
values = res / "values"
values.mkdir(parents=True, exist_ok=True)
(values / "miauboxd_launcher_colors.xml").write_text(
    '<resources><color name="miauboxd_launcher_background">#FFDCEA</color></resources>\n'
)
adaptive_xml = """<adaptive-icon xmlns:android="http://schemas.android.com/apk/res/android">
    <background android:drawable="@color/miauboxd_launcher_background" />
    <foreground android:drawable="@mipmap/ic_launcher_foreground" />
</adaptive-icon>
"""
for name in ("ic_launcher", "ic_launcher_round"):
    (adaptive / (name + ".xml")).write_text(adaptive_xml)

for density, size in {"mdpi":48,"hdpi":72,"xhdpi":96,"xxhdpi":144,"xxxhdpi":192}.items():
    folder = res / ("mipmap-" + density)
    folder.mkdir(parents=True, exist_ok=True)
    # Legacy launcher fallback: keep the colored background edge-to-edge.
    canvas = Image.new("RGBA", (size, size), launcher_bg)
    art = ImageOps.fit(icon, (size, size), Image.Resampling.LANCZOS)
    canvas.alpha_composite(art)
    canvas.save(folder / "ic_launcher.png")
    canvas.save(folder / "ic_launcher_round.png")
    # 66dp of artwork within the nominal 72dp viewport; the surrounding
    # 108dp layer is transparent for the system's adaptive mask/parallax.
    layer_size = round(size * 108 / 48)
    art_size = round(size * 66 / 48)
    foreground = Image.new("RGBA", (layer_size, layer_size))
    art = ImageOps.contain(icon, (art_size, art_size), Image.Resampling.LANCZOS)
    foreground.alpha_composite(
        art, ((layer_size - art.width) // 2, (layer_size - art.height) // 2)
    )
    foreground.save(folder / "ic_launcher_foreground.png")
    # Guard against accidental double insets and nontransparent layers.
    assert foreground.size == (layer_size, layer_size)
    alpha_bounds = foreground.getchannel("A").point(lambda p: 255 if p > 32 else 0).getbbox()
    assert alpha_bounds is not None
    assert max(alpha_bounds[2] - alpha_bounds[0], alpha_bounds[3] - alpha_bounds[1]) >= art_size * 0.88
    assert foreground.getpixel((0, 0))[3] == 0
    folder = res / ("drawable-" + density)
    folder.mkdir(parents=True, exist_ok=True)
    n = size // 2
    # Approved happy cat: rounded head, closed eyes, smile and whiskers.
    # Draw at 4x or higher and preserve a single transparent pixel of safety.
    mask = Image.new("RGBA", (192, 192))
    draw = ImageDraw.Draw(mask)
    white = (255, 255, 255, 255)
    def curve(p0, p1, p2, p3):
        return [tuple(round((1-t)**3*p0[j] + 3*(1-t)**2*t*p1[j] +
                            3*(1-t)*t*t*p2[j] + t**3*p3[j]) for j in (0, 1))
                for t in (i/32 for i in range(33))]
    def stroke(points, width=11):
        draw.line(points, fill=white, width=width, joint="curve")
        for x, y in (points[0], points[-1]):
            r = width / 2
            draw.ellipse((x-r, y-r, x+r, y+r), fill=white)
    outline = []
    for segment in [
        ((25,77),(20,54),(21,15),(36,16)),
        ((36,16),(50,17),(65,32),(77,42)),
        ((77,42),(91,38),(101,38),(115,42)),
        ((115,42),(130,29),(147,13),(160,16)),
        ((160,16),(174,18),(172,57),(168,77)),
        ((168,77),(205,151),(155,178),(96,178)),
        ((96,178),(37,178),(-13,151),(25,77)),
    ]:
        outline.extend(curve(*segment))
    stroke(outline, 12)
    stroke(curve((47,96),(53,76),(67,76),(74,96)), 10)
    stroke(curve((118,96),(125,76),(139,76),(145,96)), 10)
    stroke([(92,108),(100,108)], 8)
    stroke(curve((82,116),(85,126),(96,116),(96,112)), 8)
    stroke(curve((96,112),(96,116),(107,126),(110,116)), 8)
    stroke(curve((88,123),(89,145),(103,145),(104,123)), 8)
    for points in [[(36,111),(48,114)],[(36,128),(48,124)],
                   [(144,114),(156,111)],[(144,124),(156,128)]]:
        stroke(points, 8)
    bounds = mask.getbbox()
    mask = mask.crop(bounds)
    art = ImageOps.contain(mask, (n-2, n-2), Image.Resampling.LANCZOS)
    small = Image.new("RGBA", (n, n))
    small.alpha_composite(art, ((n-art.width)//2, (n-art.height)//2))
    small.save(folder / "ic_notification.png")
    large = Image.new("RGBA", (size, size))
    art = ImageOps.contain(icon, (size, size), Image.Resampling.LANCZOS)
    large.alpha_composite(art, ((size-art.width)//2, (size-art.height)//2))
    large.save(folder / "ic_notification_large.png")
# Optimize PNGs without changing decoded pixels or removing original files from
# the repository. This runs in the build workspace before Flutter bundles them.
from io import BytesIO
for path in Path("assets").glob("*.png"):
    with Image.open(path) as original:
        if original.is_animated or original.info.get("icc_profile"):
            continue
        output = BytesIO()
        original.save(output, format="PNG", optimize=True)
        data = output.getvalue()
        if len(data) >= path.stat().st_size:
            continue
        with Image.open(BytesIO(data)) as candidate:
            if candidate.convert("RGBA").tobytes() != original.convert("RGBA").tobytes():
                continue
    path.write_bytes(data)
ASSETS
sed -i 's/android:label="miauboxd"/android:label="Miauboxd"/' android/app/src/main/AndroidManifest.xml
python3 - <<'PY'
from pathlib import Path
path = Path('android/app/src/main/AndroidManifest.xml')
text = path.read_text()
# Both names resolve to explicit adaptive layers on Android 8+ and\n# density-specific PNGs on older devices.
if 'android:roundIcon=' not in text:
    text = text.replace('android:icon="@mipmap/ic_launcher"', 'android:icon="@mipmap/ic_launcher" android:roundIcon="@mipmap/ic_launcher_round"')
if 'android.permission.INTERNET' not in text:
    text = text.replace('<application', '<uses-permission android:name="android.permission.INTERNET" />\n    <application', 1)
# Limit visibility to the official package needed for an explicit search Intent.
if 'android:name="app.clarals.mangaswipe"' not in text:
    if '</queries>' not in text:
        text = text.replace('</manifest>', '    <queries></queries>\n</manifest>', 1)
    text = text.replace('</queries>', '    <package android:name="app.clarals.mangaswipe" />\n    </queries>', 1)
path.write_text(text)
PY

mkdir -p android/app/src/main/res/raw
cp android-res/raw/miau_alerta.wav android/app/src/main/res/raw/miau_alerta.wav
printf '%s\n' '<resources xmlns:tools="http://schemas.android.com/tools" tools:keep="@raw/miau_alerta" />' > android/app/src/main/res/raw/keep.xml

# Install native services into generated Android project.
cp android-res/kotlin/*.kt android/app/src/main/kotlin/com/clara/miauboxd/
mkdir -p android/app/src/main/java/com/clara/miauboxd
cp android-res/java/MiauyomiReceiverTrust.java android/app/src/main/java/com/clara/miauboxd/
python3 - <<'PY'
from pathlib import Path
path = Path('android/app/src/main/AndroidManifest.xml')
text = path.read_text()
for permission in ('POST_NOTIFICATIONS', 'VIBRATE', 'REQUEST_INSTALL_PACKAGES', 'RECEIVE_BOOT_COMPLETED', 'ACCESS_NETWORK_STATE'):
    name = 'android.permission.' + permission
    if name not in text:
        text = text.replace('<application', '<uses-permission android:name="' + name + '" />\n    <application', 1)
if 'android:name=".ReleaseReceiver"' not in text:
    text = text.replace('</application>', '''<receiver android:name=".ReleaseReceiver" android:exported="false">
            <intent-filter>
                <action android:name="android.intent.action.BOOT_COMPLETED" />
                <action android:name="android.intent.action.MY_PACKAGE_REPLACED" />
                <action android:name="android.intent.action.TIME_SET" />
                <action android:name="android.intent.action.TIMEZONE_CHANGED" />
            </intent-filter>
        </receiver>
    </application>''', 1)
path.write_text(text)
PY

# FCM client configuration is public SDK configuration, not a service account.
# Without it the APK still builds and the optional push feature is unavailable.
python3 - <<'PY_FCM'
import json, os
from pathlib import Path
from xml.sax.saxutils import escape
gradle = Path('android/app/build.gradle.kts')
text = gradle.read_text()
dependency = 'implementation("com.google.firebase:firebase-messaging:26.0.3")'
if dependency not in text:
    text += '\n\ndependencies {\n    ' + dependency + '\n}\n'
    gradle.write_text(text)
manifest = Path('android/app/src/main/AndroidManifest.xml')
text = manifest.read_text()
if 'android:name=".SocialPushService"' not in text:
    text = text.replace('</application>', '''<service android:name=".SocialPushService" android:exported="false">
            <intent-filter><action android:name="com.google.firebase.MESSAGING_EVENT" /></intent-filter>
        </service>
        <service android:name=".SocialPushTokenJob" android:exported="false" android:permission="android.permission.BIND_JOB_SERVICE" />
        <meta-data android:name="firebase_messaging_auto_init_enabled" android:value="false" />
    </application>''', 1)
    manifest.write_text(text)
values = Path('android/app/src/main/res/values/miau_firebase.xml')
raw = os.environ.get('MIAU_FIREBASE_ANDROID_CONFIG', '')
if raw:
    data = json.loads(raw)
    project = data['project_info']
    client = next(c for c in data['client'] if c['client_info']['android_client_info']['package_name'] == 'com.clara.miauboxd')
    fields = {'google_app_id': client['client_info']['mobilesdk_app_id'],
              'gcm_defaultSenderId': project['project_number'],
              'project_id': project['project_id'],
              'google_api_key': client['api_key'][0]['current_key']}
    values.write_text('<resources>' + ''.join('<string name="' + k + '" translatable="false">' + escape(str(v)) + '</string>' for k,v in fields.items()) + '</resources>')
elif values.exists():
    values.unlink()
PY_FCM

# Install widget layouts, provider metadata and resources.
cp -a android-res/widgets/res/. android/app/src/main/res/
python3 - <<'PY_WIDGETS'
from pathlib import Path
path = Path('android/app/src/main/AndroidManifest.xml')
text = path.read_text()
providers = {
    'NextEpisodeWidget': 'widget_episode',
    'WeeklyReleasesWidget': 'widget_week',
    'WorkProgressWidget': 'widget_progress',
    'GameAchievementsWidget': 'widget_achievements',
    'ReadingNowWidget': 'widget_reading',
}
if 'android:name=".WidgetChoiceActivity"' not in text:
    text = text.replace('</application>', '<activity android:name=".WidgetChoiceActivity" android:exported="false" android:theme="@android:style/Theme.Material.Light.Dialog.Alert" />\n    </application>', 1)
for cls, resource in providers.items():
    if f'android:name=".{cls}"' not in text:
        text = text.replace('</application>', f'''<receiver android:name=".{cls}" android:label="@string/{resource}" android:exported="false">
            <intent-filter>
                <action android:name="android.appwidget.action.APPWIDGET_UPDATE" />
                <action android:name="android.intent.action.MY_PACKAGE_REPLACED" />
            </intent-filter>
            <meta-data android:name="android.appwidget.provider" android:resource="@xml/{resource}" />
        </receiver>
    </application>''', 1)
path.write_text(text)
PY_WIDGETS


# Optional verified OAuth App Link. Unset in normal production builds until
# the client, origin, assetlinks.json and authorization policies are approved.
python3 - <<'PY_OAUTH'
import os
import re
from pathlib import Path
from urllib.parse import urlsplit
from xml.sax.saxutils import quoteattr

redirect = os.environ.get('MIAU_OAUTH_ANDROID_REDIRECT', '')
if redirect:
    uri = urlsplit(redirect)
    if (uri.scheme != 'https' or not re.fullmatch(r'[A-Za-z0-9.-]+', uri.netloc)
            or not re.fullmatch(r'/[A-Za-z0-9/_-]+', uri.path)
            or uri.query or uri.fragment):
        raise SystemExit('Invalid OAuth Android redirect')
    path = Path('android/app/src/main/AndroidManifest.xml')
    text = path.read_text()
    marker = '<!-- Miau OAuth App Link -->'
    if marker not in text:
        activity_end = text.index('</activity>', text.index('android:name=".MainActivity"'))
        block = f'''
            {marker}
            <meta-data android:name="flutter_deeplinking_enabled" android:value="false" />
            <intent-filter android:autoVerify="true">
                <action android:name="android.intent.action.VIEW" />
                <category android:name="android.intent.category.DEFAULT" />
                <category android:name="android.intent.category.BROWSABLE" />
                <data android:scheme="https" android:host={quoteattr(uri.hostname)} android:path={quoteattr(uri.path)} />
            </intent-filter>
        '''
        text = text[:activity_end] + block + text[activity_end:]
        path.write_text(text)
PY_OAUTH

# Social invitations are separate from OAuth and never carry credentials.
python3 - <<'PY_PROFILE'
from pathlib import Path
path = Path('android/app/src/main/AndroidManifest.xml')
text = path.read_text()
marker = '<!-- Miauboxd profile invitations -->'
if marker not in text:
    activity_end = text.index('</activity>', text.index('android:name=".MainActivity"'))
    metadata = '' if 'android:name="flutter_deeplinking_enabled"' in text else '<meta-data android:name="flutter_deeplinking_enabled" android:value="false" />'
    block = f'''
            {marker}
            {metadata}
            <intent-filter>
                <action android:name="android.intent.action.VIEW" />
                <category android:name="android.intent.category.DEFAULT" />
                <category android:name="android.intent.category.BROWSABLE" />
                <data android:scheme="miauboxd" android:host="profile" />
            </intent-filter>
            <intent-filter>
                <action android:name="android.intent.action.VIEW" />
                <category android:name="android.intent.category.DEFAULT" />
                <category android:name="android.intent.category.BROWSABLE" />
                <data android:scheme="miauboxd" android:host="work" />
            </intent-filter>
            <intent-filter android:autoVerify="true">
                <action android:name="android.intent.action.VIEW" />
                <category android:name="android.intent.category.DEFAULT" />
                <category android:name="android.intent.category.BROWSABLE" />
                <data android:scheme="https" android:host="miau-conta.vercel.app" android:path="/miauboxd/abrir" />
            </intent-filter>
        '''
    text = text[:activity_end] + block + text[activity_end:]
    path.write_text(text)
PY_PROFILE

# Receive a single CSV from Android Sharesheet. The input is validated in MainActivity.
python3 - <<'PY_CSV_SHARE'
from pathlib import Path
path = Path('android/app/src/main/AndroidManifest.xml')
text = path.read_text()
marker = '<!-- Miauboxd incoming CSV -->'
if marker not in text:
    end = text.index('</activity>', text.index('android:name=".MainActivity"'))
    block = '''
            <!-- Miauboxd incoming CSV -->
            <intent-filter>
                <action android:name="android.intent.action.SEND" />
                <category android:name="android.intent.category.DEFAULT" />
                <data android:mimeType="text/csv" />
                <data android:mimeType="text/comma-separated-values" />
                <data android:mimeType="application/csv" />
                <data android:mimeType="application/vnd.ms-excel" />
                <data android:mimeType="application/octet-stream" />
                <data android:mimeType="text/plain" />
            </intent-filter>
        '''
    path.write_text(text[:end] + block + text[end:])
PY_CSV_SHARE
