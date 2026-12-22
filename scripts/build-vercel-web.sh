#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
# Keep the same pinned SDK as GitHub quality checks.
sdk="$PWD/.vercel-flutter"
if [[ ! -x "$sdk/bin/flutter" ]]; then
  git clone --depth 1 --branch 3.50.3 https://github.com/flutter/flutter.git "$sdk"
fi
export PATH="$sdk/bin:$PATH"
flutter --version
flutter config --no-analytics
python3 -m venv /tmp/miauboxd-python
source /tmp/miauboxd-python/bin/activate
python -m pip install 'Pillow==12.1.1'
bash scripts/bootstrap-web.sh
oauth=false
push=false
awards=false
# Only canonical production builds may enable account/push. Preview stays local.
if [[ "${VERCEL_ENV:-}" == production ]]; then
  oauth="${MIAU_OAUTH_WEB_ENABLED:-false}"
  push="${MIAU_WEB_PUSH_ENABLED:-false}"
  awards="${MIAU_AWARDS_ENABLED:-true}"
fi
client="${MIAU_OAUTH_WEB_CLIENT_ID:-9ba73ad7-6021-4119-a689-2ab14e2b6b27}"
public_key="${MIAU_WEB_PUSH_PUBLIC_KEY:-BGlJoQp1u1OBMt9NxcNkll7fJPxyk3C68kLyadJfKMJvDXq2OtSQ_6tFx1d7WzmgHJUkfkZInqKng5c1R4oeH7A}"
[[ "$oauth" == true || "$oauth" == false ]]
[[ "$push" == true || "$push" == false ]]
[[ "$awards" == true || "$awards" == false ]]
if [[ "$oauth" == true ]]; then
  [[ "$client" =~ ^[a-fA-F0-9]{8}-[a-fA-F0-9]{4}-[a-fA-F0-9]{4}-[a-fA-F0-9]{4}-[a-fA-F0-9]{12}$ ]]
  case "${client,,}" in
    47128ba6-85fd-4eae-b1b3-fba54ce7138a|f590cad9-3865-4b04-bd93-b539bae0d34f) exit 1;;
  esac
fi
if [[ "$push" == true ]]; then
  [[ "$oauth" == true && "$public_key" =~ ^[A-Za-z0-9_-]{87}$ ]]
fi
# Social attachments and the GIPHY client key are Preview-only.
# Do not enable login or override production settings for this pilot.
preview_media_args=()
if [[ "${VERCEL_ENV:-}" == preview && "${MIAU_SOCIAL_MEDIA_PREVIEW_ENABLED:-false}" == true ]]; then
  media_origin="${MIAU_SOCIAL_MEDIA_ORIGIN:-}"
  if [[ ! "$media_origin" =~ ^https://([a-z0-9-]+\.)+[a-z][a-z0-9-]*/?$ ]]; then
    echo 'Set the HTTPS media gateway origin before building this Preview.' >&2
    exit 1
  fi
  preview_media_args+=(
    --dart-define=MIAU_SOCIAL_MEDIA_ENABLED=true
    "--dart-define=MIAU_SOCIAL_MEDIA_ORIGIN=$media_origin"
  )
  giphy_key="${MIAU_GIPHY_WEB_CLIENT_KEY:-}"
  if [[ -n "$giphy_key" ]]; then
    if [[ ! "$giphy_key" =~ ^[A-Za-z0-9_-]{12,128}$ ]]; then
      echo 'The GIPHY Preview client key has an invalid format.' >&2
      exit 1
    fi
    preview_media_args+=(
      --dart-define=MIAU_SOCIAL_GIPHY_ENABLED=true
      "--dart-define=MIAU_GIPHY_WEB_CLIENT_KEY=$giphy_key"
    )
  fi
fi
miau_public_media_args=()
if [[ "${VERCEL_ENV:-}" == production ]]; then
  source scripts/public-social-media-build.sh
fi
flutter build web --release --base-href / "${preview_media_args[@]}" "${miau_public_media_args[@]}" \
  --dart-define="MIAU_OAUTH_WEB_ENABLED=$oauth" \
  --dart-define="MIAU_OAUTH_WEB_CLIENT_ID=$client" \
  --dart-define="MIAU_WEB_PUSH_ENABLED=$push" \
  --dart-define="MIAU_WEB_PUSH_PUBLIC_KEY=$public_key" \
  --dart-define="MIAU_AWARDS_ENABLED=$awards" \
  --dart-define="MIAU_SHARED_CATALOG_ENABLED=${MIAU_SHARED_CATALOG_ENABLED:-true}" \
  --dart-define="MIAU_PRICE_ALERTS_ENABLED=${MIAU_PRICE_ALERTS_ENABLED:-false}"
python3 scripts/prepare-pwa-cache.py
