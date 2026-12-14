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
# On CI route Maven Central through Google's public mirror; keep the
# official plugin portal for plugin markers and Gradle-specific artifacts.
if [[ "${CI:-}" == "true" ]]; then
mkdir -p "${GRADLE_USER_HOME:-$HOME/.gradle}/init.d"
cat > "${GRADLE_USER_HOME:-$HOME/.gradle}/init.d/miau-maven-mirror.gradle" <<'GRADLE'
import org.gradle.api.artifacts.repositories.MavenArtifactRepository

def centralMirror = "https://maven-central.storage-download.googleapis.com/maven2/"
def redirectCentral = { repositories ->
    repositories.withType(MavenArtifactRepository).all { repo ->
        if (repo.url?.host in ['repo.maven.apache.org', 'repo1.maven.org']) {
            repo.url = uri(centralMirror)
        }
    }
}
beforeSettings { settings ->
    def repositories = settings.pluginManagement.repositories
    // Do not search Central for Gradle's own plugin marker or implementation.
    repositories.maven {
        url = uri(centralMirror)
        content { excludeGroupByRegex('org[.]gradle[.]kotlin([.].*)?') }
    }
    repositories.gradlePluginPortal()
    repositories.google()
    redirectCentral(repositories)
    redirectCentral(settings.dependencyResolutionManagement.repositories)
}
gradle.settingsEvaluated { settings ->
    redirectCentral(settings.pluginManagement.repositories)
    redirectCentral(settings.dependencyResolutionManagement.repositories)
    settings.pluginManagement.repositories.withType(MavenArtifactRepository).all { repo ->
        if (repo.url?.host == 'maven-central.storage-download.googleapis.com') {
            repo.content { excludeGroupByRegex('org[.]gradle[.]kotlin([.].*)?') }
        }
    }
}
gradle.beforeProject { project ->
    redirectCentral(project.buildscript.repositories)
    redirectCentral(project.repositories)
}
GRADLE
fi
python3 -c 'import PIL' 2>/dev/null || python3 -m pip install --user Pillow
python3 - <<'ASSETS'
from pathlib import Path
from PIL import Image, ImageOps, ImageDraw, ImageChops

res = Path("android/app/src/main/res")
icon = Image.open("assets/icon.png").convert("RGBA")
icon = icon.crop(icon.getbbox())
# Remove uniform opaque white/near-white edge padding from legacy art.
# Retain internal white fur and details by cropping only the outer rectangle.
white_bg = Image.new('RGBA', icon.size, (255, 255, 255, 255))
visible = Image.alpha_composite(white_bg, icon).convert('RGB')
diff = ImageChops.difference(visible, Image.new('RGB', icon.size, 'white')).convert('L')
bounds = diff.point(lambda p: 255 if p > 18 else 0).getbbox()
if bounds:
    icon = icon.crop(bounds)
for density, size in {"mdpi":48,"hdpi":72,"xhdpi":96,"xxhdpi":144,"xxxhdpi":192}.items():
    folder = res / ("mipmap-" + density)
    folder.mkdir(parents=True, exist_ok=True)
    canvas = Image.new("RGBA", (size, size), (255, 220, 234, 255))
    art = ImageOps.fit(icon, (size, size), Image.Resampling.LANCZOS)
    canvas.alpha_composite(art)
    canvas.save(folder / "ic_launcher.png")
    canvas.save(folder / "ic_launcher_round.png")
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
ASSETS
sed -i 's/android:label="miauboxd"/android:label="Miauboxd"/' android/app/src/main/AndroidManifest.xml
python3 - <<'PY'
from pathlib import Path
path = Path('android/app/src/main/AndroidManifest.xml')
text = path.read_text()
# Use the same full-bleed launcher bitmap for OEM round-icon selection.
if 'android:roundIcon=' not in text:
    text = text.replace('android:icon="@mipmap/ic_launcher"', 'android:icon="@mipmap/ic_launcher" android:roundIcon="@mipmap/ic_launcher_round"')
if 'android.permission.INTERNET' not in text:
    text = text.replace('<application', '<uses-permission android:name="android.permission.INTERNET" />\n    <application', 1)
    path.write_text(text)
PY

mkdir -p android/app/src/main/res/raw
cp android-res/raw/miau_alerta.wav android/app/src/main/res/raw/miau_alerta.wav
printf '%s\n' '<resources xmlns:tools="http://schemas.android.com/tools" tools:keep="@raw/miau_alerta" />' > android/app/src/main/res/raw/keep.xml

# Install native services into generated Android project.
cp android-res/kotlin/*.kt android/app/src/main/kotlin/com/clara/miauboxd/
python3 - <<'PY'
from pathlib import Path
path = Path('android/app/src/main/AndroidManifest.xml')
text = path.read_text()
for permission in ('POST_NOTIFICATIONS', 'VIBRATE', 'REQUEST_INSTALL_PACKAGES', 'RECEIVE_BOOT_COMPLETED'):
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
