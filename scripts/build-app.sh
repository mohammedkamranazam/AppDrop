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

# Build the standard macOS icon set from the editable SVG source.
ICON_TEMP_DIR="$(mktemp -d)"
trap 'rm -rf "$ICON_TEMP_DIR"' EXIT
ICONSET_DIR="$ICON_TEMP_DIR/AppDrop.iconset"
mkdir -p "$ICONSET_DIR"
sips -s format png Support/AppIcon.svg --out "$ICON_TEMP_DIR/AppIcon-master.png" >/dev/null
for size in 16 32 128 256 512; do
    double_size=$((size * 2))
    sips -z "$size" "$size" "$ICON_TEMP_DIR/AppIcon-master.png" \
        --out "$ICONSET_DIR/icon_${size}x${size}.png" >/dev/null
    sips -z "$double_size" "$double_size" "$ICON_TEMP_DIR/AppIcon-master.png" \
        --out "$ICONSET_DIR/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil -c icns "$ICONSET_DIR" -o "$APP/Contents/Resources/AppDrop.icns"

codesign --force --sign - --identifier local.AppDrop "$APP"
codesign --verify --strict "$APP"
echo "Built $(pwd)/$APP"
