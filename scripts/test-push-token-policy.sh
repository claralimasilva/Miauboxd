#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
temp="$(mktemp -d)"
trap 'rm -rf "$temp"' EXIT
kotlinc android-res/kotlin/PushTokenPolicy.kt \
  android-res/test-kotlin/PushTokenPolicyTest.kt -include-runtime -d "$temp/tests.jar"
java -jar "$temp/tests.jar"
