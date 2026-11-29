#!/usr/bin/env bash
# Builds "Print Archive.app" from the Swift package.
#   ./scripts/build-app.sh            → build/Print Archive.app
#   ./scripts/build-app.sh --install  → also copies it to /Applications
set -euo pipefail

cd "$(dirname "$0")/.."
ROOT="$(pwd)"
APP_NAME="Print Archive"
APP="$ROOT/build/$APP_NAME.app"

echo "▸ Compiling (release)…"
swift build -c release
BIN_DIR="$(swift build -c release --show-bin-path)"

echo "▸ Assembling bundle…"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN_DIR/PrintArchive" "$APP/Contents/MacOS/PrintArchive"
cp "$ROOT/Support/Info.plist" "$APP/Contents/Info.plist"

# Icon: build an .icns from Support/AppIcon.png
if [[ -f "$ROOT/Support/AppIcon.png" ]]; then
  ICONSET="$ROOT/build/AppIcon.iconset"
  rm -rf "$ICONSET" && mkdir -p "$ICONSET"
  for size in 16 32 128 256 512; do
    sips -z $size $size "$ROOT/Support/AppIcon.png" --out "$ICONSET/icon_${size}x${size}.png" >/dev/null
    sips -z $((size * 2)) $((size * 2)) "$ROOT/Support/AppIcon.png" --out "$ICONSET/icon_${size}x${size}@2x.png" >/dev/null
  done
  iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"
  rm -rf "$ICONSET"
fi

echo "▸ Ad-hoc signing…"
codesign --force --deep --sign - "$APP" >/dev/null

echo "✓ Built: $APP"

if [[ "${1:-}" == "--install" ]]; then
  rm -rf "/Applications/$APP_NAME.app"
  cp -R "$APP" "/Applications/"
  echo "✓ Installed to /Applications/$APP_NAME.app"
fi
