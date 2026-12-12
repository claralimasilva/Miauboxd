import os
from pathlib import Path

path = Path("android/app/build.gradle.kts")
text = path.read_text()
marker = "android {"
debug = 'signingConfig = signingConfigs.getByName("debug")'
if marker not in text or debug not in text:
    raise SystemExit("Unexpected Flutter Android template; inspect signing configuration")
config = """android {
    signingConfigs {
        create("release") {
            storeFile = file(System.getenv("RUNNER_TEMP") + "/miauboxd.jks")
            storePassword = System.getenv("STORE_PASSWORD")
            keyAlias = System.getenv("KEY_ALIAS")
            keyPassword = System.getenv("KEY_PASSWORD")
        }
    }
"""
path.write_text(text.replace(marker, config, 1).replace(debug, 'signingConfig = signingConfigs.getByName("release")'))
