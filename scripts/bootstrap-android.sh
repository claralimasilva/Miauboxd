#!/usr/bin/env bash
set -euo pipefail
if [[ ! -f android/app/build.gradle.kts ]]; then
  tmp="$(mktemp -d)"
  trap 'rm -rf "$tmp"' EXIT
  flutter create --platforms=android --org com.clara --project-name miauboxd "$tmp/miauboxd"
  cp -a "$tmp/miauboxd/android" .
  cp "$tmp/miauboxd/.metadata" .metadata
fi
for target in android/app/src/main/res/mipmap-*/ic_launcher.png; do
  cp assets/icon.png "$target"
done
mkdir -p android/app/src/main/res/drawable
cp assets/notification.png android/app/src/main/res/drawable/ic_notification.png
sed -i 's/android:label="miauboxd"/android:label="Miauboxd"/' android/app/src/main/AndroidManifest.xml
