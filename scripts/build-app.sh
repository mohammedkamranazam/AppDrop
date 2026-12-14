#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
swift build -c release
BIN_DIR="$(swift build -c release --show-bin-path)"
APP="build/AppDrop.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN_DIR/AppDrop" "$APP/Contents/MacOS/AppDrop"
cp Support/Info.plist "$APP/Contents/Info.plist"

# Use the full-bleed master so macOS can apply its own icon mask.
ICON_TEMP_DIR="$(mktemp -d)"
trap 'rm -rf "$ICON_TEMP_DIR"' EXIT
ICONSET_DIR="$ICON_TEMP_DIR/AppDrop.iconset"
mkdir -p "$ICONSET_DIR"
for size in 16 32 128 256 512; do
    double_size=$((size * 2))
    sips -z "$size" "$size" Support/AppIcon.png \
        --out "$ICONSET_DIR/icon_${size}x${size}.png" >/dev/null
    sips -z "$double_size" "$double_size" Support/AppIcon.png \
        --out "$ICONSET_DIR/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil -c icns "$ICONSET_DIR" -o "$APP/Contents/Resources/AppDrop.icns"

codesign --force --sign - --identifier local.AppDrop "$APP"
codesign --verify --strict "$APP"
echo "Built $(pwd)/$APP"
