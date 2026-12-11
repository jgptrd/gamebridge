#!/bin/bash
# Show what a wrapper is set to run and with which engine and backend.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=../lib/common.sh
. "$ROOT/lib/common.sh"

usage() { echo "Usage: tools/status.sh --name NAME [--dir DIR]"; }

while [ $# -gt 0 ]; do
  case "$1" in
    --name) APP_NAME="${2:?}"; shift 2 ;;
    --dir)  APP_DIR="${2:?}"; shift 2 ;;
    -h|--help) usage; exit 0 ;;
    *) die "Unknown argument: $1 (see --help)" ;;
  esac
done

set_app_paths
require_app

echo "$APP_PATH"
echo "Wrapper:   v$(plist_get GWVersion)"
echo "Engine:    $(cat "$APP_CONTENTS/SharedSupport/wine/version" 2>/dev/null || plist_get GWEngine)"
echo "Graphics:  $(renderer_label "$(get_renderer)")"
echo "FPS HUD:   $([ "$(plist_get METAL_HUD)" = "1" ] && echo on || echo off)"
PROGRAM="$(get_program || true)"
if [ -n "$PROGRAM" ]; then
  echo "Runs:      C:$(printf '%s' "$PROGRAM" | tr '/' '\\')"
  FLAGS="$(plist_get 'Program Flags' || true)"
  [ -n "$FLAGS" ] && echo "Arguments: $FLAGS"
else
  echo "Runs:      (not set — use tools/set-exe.sh)"
fi
if [ -e "$PFX/dosdevices/z:" ]; then
  echo "Z: drive:  present (the game can see the Mac's files)"
else
  echo "Z: drive:  removed (the game only sees C:)"
fi
echo "Size:      $(du -sh "$APP_PATH" 2>/dev/null | cut -f1)"
echo "Running:   $(app_is_running && echo yes || echo no)"
LOG="$APP_LOGS/LastRunWine.log"
[ ! -f "$LOG" ] || echo "Last log:  $LOG"
