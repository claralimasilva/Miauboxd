#!/usr/bin/env bash
set -euo pipefail
log="$(mktemp)"
trap 'rm -f "$log"' EXIT
for attempt in 1 2 3; do
  if flutter build apk "$@" 2>&1 | tee "$log"; then
    exit 0
  fi
  if [[ "$attempt" == 3 ]] || ! grep -Eiq '429|Too Many Requests|Read timed out|Connection reset|502 Bad Gateway|503 Service Unavailable|504 Gateway Timeout|Plugin .*com[.]android[.]application.*was not found|Could not resolve plugin artifact' "$log"; then
    exit 1
  fi
  sleep "$((attempt * 90))"
done
exit 1
