#!/usr/bin/env bash
# Renders the README visuals with headless Chrome:
#   docs/assets/src/banner.svg          -> docs/assets/banner.png          (2560 x 720, transparent corners)
#   docs/assets/src/social-preview.html -> docs/assets/social-preview.png  (1280 x 640)
# No network needed: the fonts (Inter, Nunito) are files of docs/assets/src/fonts/.
# Then pngquant (256 colours, dithered) brings each PNG from about 1 MB to about 200 kB; without it the script
# warns and leaves the large files (banner.png then exceeds the pre-commit size limit: do not commit it).
# Usage: docs/assets/src/render-visuals.sh        (CHROME=/path/to/chrome, PNGQUANT=/path/to/pngquant)
set -euo pipefail

CHROME=${CHROME:-/Applications/Google Chrome.app/Contents/MacOS/Google Chrome}
src=$(cd "$(dirname "$0")" && pwd)
assets=$(dirname "$src")

if [ ! -x "$CHROME" ] && ! command -v "$CHROME" >/dev/null 2>&1; then
  echo "ko: Chrome not found: $CHROME (set CHROME=...)" >&2
  exit 1
fi

# One drawing, two layouts: the motif block must be the same in both sources.
motif() { sed -n '/motif:begin/,/motif:end/p' "$src/$1"; }
if [ -z "$(motif banner.svg)" ] || [ "$(motif banner.svg)" != "$(motif social-preview.html)" ]; then
  echo "ko: the motif block differs between banner.svg and social-preview.html" >&2
  exit 1
fi

# Throwaway profile: the user's Chrome profile is left alone.
profile=$(mktemp -d "${TMPDIR:-/tmp}/render-visuals.XXXXXX")
trap 'rm -rf "$profile"' EXIT

NOSANDBOX=""
[ "$(id -u)" = 0 ] && NOSANDBOX=--no-sandbox # root in a container
# --run-all-compositor-stages-before-draw: without it about one screenshot in fifteen is taken before every tile is
# painted (a transparent hole in the picture).
shot() { # shot <source> <png> <width> <height> <scale> [extra flag]
  "$CHROME" ${NOSANDBOX:+"$NOSANDBOX"} --headless --disable-gpu --hide-scrollbars --user-data-dir="$profile" \
    --force-device-scale-factor="$5" --window-size="$3,$4" --virtual-time-budget=5000 --run-all-compositor-stages-before-draw ${6:+"$6"} \
    --screenshot="$assets/$2" "file://$src/$1" >/dev/null 2>&1
  [ -s "$assets/$2" ] || {
    echo "ko: $2 not rendered" >&2
    exit 1
  }
  echo "ok: $2"
}

shot banner.svg banner.png 1280 360 2 --default-background-color=00000000
shot social-preview.html social-preview.png 1280 640 1

PNGQUANT=${PNGQUANT:-pngquant}
if command -v "$PNGQUANT" >/dev/null 2>&1; then
  for png in banner.png social-preview.png; do
    "$PNGQUANT" --force --strip --speed 1 --quality 80-98 --output "$assets/$png" 256 "$assets/$png"
    echo "ok: $png quantised"
  done
else
  echo "warn: pngquant not found (brew install pngquant): the PNGs are left unquantised, too large to commit" >&2
fi
