#!/bin/bash
# Show or switch the Metal performance HUD (the FPS counter drawn by macOS).
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=../lib/common.sh
. "$ROOT/lib/common.sh"

usage() {
  cat <<EOF
Usage: tools/hud.sh [status|on|off|hook] --name NAME [--dir DIR]

  status     Show whether the FPS counter is on (default)
  on         Show the FPS counter (Metal performance HUD) in the game
  off        Hide it
  hook       Let GameBridge.app replace it with its own panel when it opens the
             game (GB_HUD in the environment); other launches are not affected

Changes apply the next time the app is opened.
EOF
}

ACTION="status"
while [ $# -gt 0 ]; do
  case "$1" in
    status|on|off|hook) ACTION="$1"; shift ;;
    --name) APP_NAME="${2:?}"; shift 2 ;;
    --dir)  APP_DIR="${2:?}"; shift 2 ;;
    -h|--help) usage; exit 0 ;;
    *) die "Unknown argument: $1 (see --help)" ;;
  esac
done

set_app_paths
require_app

hud_label() { [ "$(plist_get METAL_HUD)" = "1" ] && echo "on" || echo "off"; }

if [ "$ACTION" = "status" ]; then
  echo "$APP_PATH"
  echo "FPS counter (Metal HUD): $(hud_label)"
  exit 0
fi

# Sikarugir runs these commands and then "MTL_HUD_ENABLED=… wine …", so the value
# can only be replaced from inside the wine call. Written with plutil because
# PlistBuddy drops the quotes.
if [ "$ACTION" = "hook" ]; then
  # shellcheck disable=SC2016
  HOOK='wine() { MTL_HUD_ENABLED="${GB_HUD:-$MTL_HUD_ENABLED}" command wine "$@"; };'
  CURRENT="$(plist_get "CLI Custom Commands" || true)"
  case "$CURRENT" in
    *"$HOOK"*) ;;
    *) plutil -replace "CLI Custom Commands" -string "$HOOK$CURRENT" "$APP_PLIST" ;;
  esac
  exit 0
fi

if [ "$ACTION" = "on" ]; then plist_set_int METAL_HUD 1; else plist_set_int METAL_HUD 0; fi
ok "FPS counter (Metal HUD) turned $ACTION"
if app_is_running; then
  warn "$APP_NAME is running. Quit it and open it again for the change to apply."
fi
