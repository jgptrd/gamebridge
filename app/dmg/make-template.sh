#!/bin/bash
# Makes app/dmg/template.dmg: the .dmg window without the app in it. Only needed to change
# its look; build-dmg.sh copies the app into the saved template. (Finder ties a background
# to the volume it was set on, so it cannot simply be copied to a new image.)
# Needs: pip install ds_store mac_alias (set PYTHON to use a virtual environment)
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
[ ! -e /Volumes/GameBridge ] || { echo "Eject the GameBridge disk first." >&2; exit 1; }
WORK="$(mktemp -d "${TMPDIR:-/tmp}/gw.XXXXXX")"
trap 'hdiutil detach -quiet /Volumes/GameBridge 2>/dev/null || true; rm -rf "$WORK"' EXIT

mkdir -p "$WORK/disk/.background"
chmod 755 "$WORK/disk"
swift "$HERE/background.swift" "$WORK/disk/.background/background.tiff"
ln -s /Applications "$WORK/disk/Applications"
hdiutil create -quiet -volname GameBridge -srcfolder "$WORK/disk" -fs HFS+ -size 40m -format UDRW "$WORK/template.dmg"
hdiutil attach -quiet -nobrowse "$WORK/template.dmg"
"${PYTHON:-python3}" "$HERE/layout.py" /Volumes/GameBridge "$WORK/layout"
cp "$WORK/layout" /Volumes/GameBridge/.DS_Store

# The disk's own icon: a file with this name, and the "has a custom icon" mark on the volume.
swift "$HERE/disk-icon.swift" "$HERE/../assets/AppIcon.icns" "$WORK/disk.iconset"
iconutil -c icns "$WORK/disk.iconset" -o /Volumes/GameBridge/.VolumeIcon.icns
xattr -wx com.apple.FinderInfo "0000000000000000040000000000000000000000000000000000000000000000" /Volumes/GameBridge
hdiutil detach -quiet /Volumes/GameBridge
rm -f "$HERE/template.dmg"
hdiutil convert -quiet "$WORK/template.dmg" -format UDZO -imagekey zlib-level=9 -o "$HERE/template.dmg"
echo "Done: $HERE/template.dmg"
