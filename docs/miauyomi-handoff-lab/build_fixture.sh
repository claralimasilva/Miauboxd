#!/usr/bin/env bash
set -euo pipefail
root="$(cd "$(dirname "$0")/../.." && pwd)"
lab="$root/docs/miauyomi-handoff-lab"
out="${1:?new disposable output dir}"
case "$out" in "$RUNNER_TEMP/"*) ;; *) echo 'Output must be runner temporary directory' >&2; exit 1;; esac
test ! -e "$out"
mkdir -p "$out"
sdk="${ANDROID_HOME:?}"
bt="$sdk/build-tools/35.0.0"
jar="$sdk/platforms/android-35/android.jar"
for cmd in "$bt/aapt2" "$bt/d8" "$bt/zipalign" "$bt/apksigner" kotlinc javac keytool jar zip; do
  command -v "$cmd" >/dev/null || { echo "Missing build prerequisite: $cmd" >&2; exit 1; }
done
test -f "$jar"
test "$(git -C "$root" hash-object android-res/kotlin/MiauyomiSearchHandoff.kt)" = 22f8273b6179e736b5837ccbc05c9517dd1c153f
test "$(git -C "$root" hash-object android-res/java/MiauyomiReceiverTrust.java)" = 8ddb5437e682ed7e55a52d20832810384d86b2f0
test "$(git -C "$root" hash-object docs/miauyomi-handoff-lab/HandoffLabSender.kt)" = a6404d0d05a9dc8b613e8979905f5df002632a9d
test "$(git -C "$root" hash-object docs/miauyomi-handoff-lab/LabReceiver.kt)" = f4e18b91a4ed403b4c6183aef10cc6c4b2cb943a
keystore="$out/fixture.p12"
keytool -genkeypair -noprompt -keystore "$keystore" -storetype PKCS12 \
  -storepass android -keypass android -alias synthetic -keyalg RSA -keysize 2048 \
  -validity 1 -dname 'CN=Disposable Handoff Fixture,O=Local QA,C=BR' >/dev/null 2>&1
for app in sender receiver; do
  dir="$out/$app"
  mkdir -p "$dir/classes" "$dir/dex"
  if [[ "$app" == sender ]]; then
    javac --release 8 -d "$dir/classes" "$root/android-res/java/MiauyomiReceiverTrust.java"
    kotlinc -jvm-target 1.8 -cp "$jar:$dir/classes" -include-runtime -d "$dir/code.jar" \
      "$root/android-res/kotlin/MiauyomiSearchHandoff.kt" "$lab/HandoffLabSender.kt"
    jar uf "$dir/code.jar" -C "$dir/classes" .
  else
    kotlinc -jvm-target 1.8 -cp "$jar" -include-runtime -d "$dir/code.jar" "$lab/LabReceiver.kt"
  fi
  "$bt/d8" --min-api 24 --lib "$jar" --output "$dir/dex" "$dir/code.jar"
  "$bt/aapt2" link -I "$jar" --manifest "$lab/$app.xml" --min-sdk-version 24 \
    --target-sdk-version 35 -o "$dir/unaligned.apk"
  zip -q -j "$dir/unaligned.apk" "$dir/dex/"*.dex
  "$bt/zipalign" -f 4 "$dir/unaligned.apk" "$dir/aligned.apk"
  "$bt/apksigner" sign --ks "$keystore" --ks-key-alias synthetic \
      --ks-pass pass:android --key-pass pass:android --out "$out/$app.apk" "$dir/aligned.apk"
  "$bt/apksigner" verify "$out/$app.apk"
  "$bt/aapt2" dump badging "$out/$app.apk" > "$dir/badging.txt"
  grep -F "package: name='com.clara.handofflab.$app'" "$dir/badging.txt"
  if grep -E '^uses-permission' "$dir/badging.txt"; then
    echo 'Fixture unexpectedly requests Android permission' >&2
    exit 1
  fi
done
sha256sum "$out/sender.apk" "$out/receiver.apk"
