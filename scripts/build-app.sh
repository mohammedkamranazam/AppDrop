#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
swift build -c release
BIN_DIR="$(swift build -c release --show-bin-path)"
APP="build/AppDrop.app"
mkdir -p "$APP/Contents/MacOS"
cp "$BIN_DIR/AppDrop" "$APP/Contents/MacOS/AppDrop"
cp Support/Info.plist "$APP/Contents/Info.plist"
codesign --force --sign - --identifier local.AppDrop "$APP"
codesign --verify --strict "$APP"
echo "Built $(pwd)/$APP"
