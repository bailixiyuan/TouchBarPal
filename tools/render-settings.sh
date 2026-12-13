#!/bin/bash
#
# Renders the settings window to PNGs for the docs (one per page, plus a
# dark-mode shot) and prints the measured page geometry.
#
#   ./tools/render-settings.sh                 → docs/images/settings-*.png
#   VERBOSE=1 ./tools/render-settings.sh       → also dump the view tree
#   ./tools/render-settings.sh /tmp/shots      → write somewhere else
#
set -euo pipefail
cd "$(dirname "$0")/.."

OUT="${1:-docs/images}"
mkdir -p "$OUT"

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

# A multi-file executable needs its entry point to be called main.swift.
cp tools/render-settings.swift "$TMP/main.swift"

SOURCES=$(ls Sources/*.swift | grep -v '/main.swift$')
/usr/bin/swiftc \
  -swift-version 5 \
  -target "$(uname -m)-apple-macos13.0" \
  -import-objc-header Sources/PrivateTouchBar.h \
  -framework AppKit \
  -framework CoreGraphics \
  -framework QuartzCore \
  -framework CoreImage \
  -o "$TMP/render" \
  $SOURCES "$TMP/main.swift"

# The renderer must live inside an .app bundle: the built-in pet's spritesheet
# is looked up in Bundle.main, so a bare binary shows an empty first tile.
BUNDLE="$TMP/Renderer.app"
mkdir -p "$BUNDLE/Contents/MacOS" "$BUNDLE/Contents/Resources"
mv "$TMP/render" "$BUNDLE/Contents/MacOS/Renderer"
cp Resources/spritesheet.webp "$BUNDLE/Contents/Resources/"
cat > "$BUNDLE/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>Renderer</string>
<key>CFBundleIdentifier</key><string>local.touchbarpal.renderer</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>NSHighResolutionCapable</key><true/>
</dict></plist>
PLIST

SHOT_DIR="$OUT" "$BUNDLE/Contents/MacOS/Renderer"
