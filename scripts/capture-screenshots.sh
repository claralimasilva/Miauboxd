#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
theme="${1:-}"
screen="${2:-inicio}"
case "$theme" in
  light|dark) ;;
  *) echo "Uso: bash scripts/capture-screenshots.sh light|dark [inicio|descobrir|lista|diario|ajustes]" >&2; exit 2 ;;
esac
case "$screen" in
  inicio|descobrir|lista|diario|ajustes) ;;
  *) echo "Tela inválida" >&2; exit 2 ;;
esac
adb get-state >/dev/null
mkdir -p docs/screenshots
target="docs/screenshots/$screen-$theme.png"
tmp="$(mktemp)"
trap 'rm -f "$tmp"' EXIT
adb exec-out screencap -p > "$tmp"
python3 - "$tmp" <<'PY'
import sys
with open(sys.argv[1], 'rb') as image:
    if image.read(8) != b'\x89PNG\r\n\x1a\n':
        raise SystemExit('Captura inválida')
PY
mv "$tmp" "$target"
echo "Captura salva em $target. Confirme tema, tela e ausência de dados pessoais."
