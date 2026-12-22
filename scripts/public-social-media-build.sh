# Source from official Android and Vercel production builds.
# Only local files are enabled; never pass a GIPHY key or flag here.
miau_public_media_args=()
if [[ "${MIAU_LOCAL_ATTACHMENTS_ENABLED:-false}" == true ]]; then
  miau_public_media_origin="${MIAU_LOCAL_ATTACHMENTS_ORIGIN:-}"
  if [[ "$miau_public_media_origin" =~ ^https://([a-z0-9-]+\.)+[a-z][a-z0-9-]*/?$ ]]; then
    miau_public_media_args+=(
      --dart-define=MIAU_SOCIAL_MEDIA_ENABLED=true
      "--dart-define=MIAU_SOCIAL_MEDIA_ORIGIN=$miau_public_media_origin"
      --dart-define=MIAU_SOCIAL_GIPHY_ENABLED=false
    )
  else
    echo "Local attachments remain off: set a dedicated HTTPS gateway origin." >&2
  fi
fi
