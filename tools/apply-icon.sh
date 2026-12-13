#!/bin/bash
#
# Turns one 1024×1024 PNG into an .icns for the app bundle.
#
#   tools/apply-icon.sh <png> [output.icns]
#
# Default output is Resources/AppIcon.icns, which is what build.sh copies into
# TouchBarPal.app. Run `./build.sh` (or ./install.sh) afterwards to refresh the
# Dock / Finder icon.
#
set -euo pipefail
cd "$(dirname "$0")/.."

SRC="${1:-}"
OUT="${2:-Resources/AppIcon.icns}"

if [ -z "$SRC" ] || [ ! -f "$SRC" ]; then
  echo "usage: tools/apply-icon.sh <1024.png> [output.icns]" >&2
  exit 2
fi

WIDTH="$(/usr/bin/sips -g pixelWidth "$SRC" | /usr/bin/awk '/pixelWidth/ {print $2}')"
HEIGHT="$(/usr/bin/sips -g pixelHeight "$SRC" | /usr/bin/awk '/pixelHeight/ {print $2}')"
if [ "$WIDTH" != "1024" ] || [ "$HEIGHT" != "1024" ]; then
  echo "error: source must be 1024x1024 (got ${WIDTH}x${HEIGHT})" >&2
  exit 1
fi

WORK="$(/usr/bin/mktemp -d)"
trap '/bin/rm -rf "$WORK"' EXIT
ICONSET="$WORK/AppIcon.iconset"
/bin/mkdir -p "$ICONSET"

# name:pixels
for spec in \
  icon_16x16.png:16 icon_16x16@2x.png:32 \
  icon_32x32.png:32 icon_32x32@2x.png:64 \
  icon_128x128.png:128 icon_128x128@2x.png:256 \
  icon_256x256.png:256 icon_256x256@2x.png:512 \
  icon_512x512.png:512 icon_512x512@2x.png:1024
do
  name="${spec%%:*}"
  px="${spec##*:}"
  /usr/bin/sips -z "$px" "$px" "$SRC" --out "$ICONSET/$name" >/dev/null
done

/usr/bin/iconutil -c icns "$ICONSET" -o "$OUT"
echo "wrote $OUT"
echo "next: ./build.sh && ./install.sh   (or just ./install.sh)"