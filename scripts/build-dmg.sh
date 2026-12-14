#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
bash scripts/build-app.sh

WORK="$(mktemp -d)"
VOLUME="$WORK/volume"
DMG="build/AppDrop.dmg"
mounted=false
cleanup() {
    if [[ "$mounted" == true ]]; then
        hdiutil detach "$VOLUME" || return
    fi
    rm -rf "$WORK"
}
trap cleanup EXIT

# Use Finder's rendering of the app icon, including the system mask.
set_installer_icon() {
    swift -e '
    import AppKit
    let workspace = NSWorkspace.shared
    let icon = workspace.icon(forFile: CommandLine.arguments[1])
    let target = CommandLine.arguments[2]
    guard workspace.setIcon(icon, forFile: target, options: []) else {
        print("Could not set the icon for \(target)")
        exit(1)
    }
    ' "$PWD/build/AppDrop.app" "$1"
}

hdiutil create -volname AppDrop -fs HFS+ -size 32m "$WORK/writable.dmg"
hdiutil attach -nobrowse -mountpoint "$VOLUME" "$WORK/writable.dmg"
mounted=true
ditto build/AppDrop.app "$VOLUME/AppDrop.app"
ln -s /Applications "$VOLUME/Applications"
set_installer_icon "$VOLUME"
hdiutil detach "$VOLUME"
mounted=false
hdiutil convert "$WORK/writable.dmg" -format UDZO -ov -o "$DMG"
set_installer_icon "$PWD/$DMG"
echo "Built $PWD/$DMG"
