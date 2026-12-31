#!/bin/bash
# Builds dist/GameBridge.dmg: opening it shows the app next to the Applications folder.
# The window's look is in app/dmg/template.dmg (see app/dmg/make-template.sh).
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
OUT="$ROOT/dist/GameBridge.dmg"

"$ROOT/app/build-app.sh"
codesign --verify --deep --strict "$ROOT/dist/GameBridge.app"

echo "Creating the disk image..."
WORK="$(mktemp -d "${TMPDIR:-/tmp}/gw.XXXXXX")"
trap 'hdiutil detach -quiet "$WORK/disk" 2>/dev/null || true; rm -rf "$WORK"' EXIT
hdiutil convert -quiet "$ROOT/app/dmg/template.dmg" -format UDRW -o "$WORK/image.dmg"
hdiutil attach -quiet -nobrowse -mountpoint "$WORK/disk" "$WORK/image.dmg"
ditto "$ROOT/dist/GameBridge.app" "$WORK/disk/GameBridge.app"
codesign --verify --deep --strict "$WORK/disk/GameBridge.app"
hdiutil detach -quiet "$WORK/disk"
rm -f "$OUT"
hdiutil convert -quiet "$WORK/image.dmg" -format UDZO -imagekey zlib-level=9 -o "$OUT"
hdiutil verify -quiet "$OUT"
echo "Done: $OUT"
