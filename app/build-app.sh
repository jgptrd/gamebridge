#!/bin/bash
# Builds GameBridge.app (the mini UI) with the scripts bundled inside.
# Needs the Xcode Command Line Tools: xcode-select --install
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
OUT="${1:-$ROOT}"
APP="$OUT/GameBridge.app"
MACOS_MIN="14.6"
VERSION="$(sed -n 's/^GW_VERSION="\(.*\)"$/\1/p' "$ROOT/lib/common.sh")"

command -v swiftc >/dev/null || {
  echo "swiftc not found. Install the Command Line Tools: xcode-select --install" >&2
  exit 1
}

echo "Compiling the app..."
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Helpers" "$APP/Contents/Resources/scripts"

swiftc -O -parse-as-library \
  -target "arm64-apple-macosx${MACOS_MIN%.*}.0" \
  -o "$APP/Contents/MacOS/GameBridge" \
  "$ROOT/app/GameBridge.swift" "$ROOT/app/Monitor.swift" "$ROOT/app/Style.swift" \
  "$ROOT/app/Commands.swift" "$ROOT/app/SMC.swift" "$ROOT/app/Fan.swift" "$ROOT/app/FanControl.swift"

# The only part that runs as administrator, and only while a fan mode is chosen.
swiftc -O -parse-as-library \
  -target "arm64-apple-macosx${MACOS_MIN%.*}.0" \
  -o "$APP/Contents/Helpers/gamebridge-fan" \
  "$ROOT/app/SMC.swift" "$ROOT/app/Fan.swift" "$ROOT/app/FanHelper.swift"

echo "Bundling scripts..."
cp "$ROOT/install.sh" "$ROOT/uninstall.sh" "$APP/Contents/Resources/scripts/"
cp -R "$ROOT/lib" "$ROOT/tools" "$APP/Contents/Resources/scripts/"
[ -f "$ROOT/app/assets/AppIcon.icns" ] && cp "$ROOT/app/assets/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"

cat >"$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>GameBridge</string>
  <key>CFBundleDisplayName</key><string>GameBridge</string>
  <key>CFBundleIdentifier</key><string>com.jgptrd.gamebridge</string>
  <key>CFBundleExecutable</key><string>GameBridge</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>$VERSION</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>LSMinimumSystemVersion</key><string>$MACOS_MIN</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.games</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSAppleEventsUsageDescription</key>
  <string>GameBridge asks Finder to move uninstalled games to the Trash.</string>
</dict>
</plist>
PLIST

codesign --force --deep -s - "$APP" 2>/dev/null || true
echo "Done: $APP"
