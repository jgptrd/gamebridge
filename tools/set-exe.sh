#!/bin/bash
# Point a wrapper at a (different) game executable inside its C: drive.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=../lib/common.sh
. "$ROOT/lib/common.sh"

usage() {
  cat <<EOF
Usage: tools/set-exe.sh --name NAME [--dir DIR] [--args "FLAGS"] 'C:\\Games\\Foo\\foo.exe'

With no path, lists the game-looking .exe files found in the wrapper's C: drive.
EOF
}

TARGET=""
GAME_ARGS=""
ARGS_SET=0
while [ $# -gt 0 ]; do
  case "$1" in
    --name) APP_NAME="${2:?}"; shift 2 ;;
    --dir)  APP_DIR="${2:?}"; shift 2 ;;
    --args) GAME_ARGS="${2:?}"; ARGS_SET=1; shift 2 ;;
    -h|--help) usage; exit 0 ;;
    *) TARGET="$1"; shift ;;
  esac
done

set_app_paths
require_app

if [ -z "$TARGET" ]; then
  echo "Current: C:$(printf '%s' "$(get_program || echo ' (not set)')" | tr '/' '\\')"
  echo "Candidates found in C:\\ :"
  find_game_exes "$PFX/drive_c" | grep -Ev "/drive_c/(windows|Program Files( \(x86\))?/(Internet Explorer|Windows Media Player|Windows NT))/" |
    sed "s|^$PFX/drive_c|  C:|" | tr '/' '\\' | head -n 20 || true
  exit 0
fi

WIN_PATH="${TARGET#C:}"; WIN_PATH="${WIN_PATH#c:}"
PROGRAM="$(printf '%s' "$WIN_PATH" | tr '\\' '/')"
case "$PROGRAM" in /*) ;; *) PROGRAM="/$PROGRAM" ;; esac
[ -f "$PFX/drive_c$PROGRAM" ] || die "No such file inside the wrapper: C:$(printf '%s' "$PROGRAM" | tr '/' '\\')"
is_pe_exe "$PFX/drive_c$PROGRAM" || die "That file is not a Windows executable."

set_program "$PROGRAM"
ok "App set to run C:$(printf '%s' "$PROGRAM" | tr '/' '\\')"
[ "$ARGS_SET" = 1 ] && { set_program_flags "$GAME_ARGS"; ok "Arguments: $GAME_ARGS"; }
if app_is_running; then
  warn "$APP_NAME is running. Quit it and open it again for the change to apply."
fi
