#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
temp="$(mktemp -d)"
trap 'rm -rf "$temp"' EXIT
kotlinc android-res/kotlin/ReaderVolumeKeyGate.kt \
  android-res/test-kotlin/ReaderVolumeKeyGateTest.kt -include-runtime -d "$temp/tests.jar"
java -jar "$temp/tests.jar"
