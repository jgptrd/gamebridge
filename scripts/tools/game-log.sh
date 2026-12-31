#!/bin/bash
# List, show or follow the game's own log files inside a wrapper (for Unity
# games, Player.log; plus anything *.log under the game's folder).
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=../lib/common.sh
. "$ROOT/lib/common.sh"

usage() {
  cat <<EOF
Usage: tools/game-log.sh --name NAME [--dir DIR] [list|show|follow] [--lines N]

  list     All log files found, newest first (default)
  show     Print the last N lines of the newest log (default 40)
  follow   Follow the newest log live while playing (Ctrl+C to stop)
EOF
}

ACTION="list"
LINES=40
while [ $# -gt 0 ]; do
  case "$1" in
    list|show|follow) ACTION="$1"; shift ;;
    --name)  APP_NAME="${2:?}"; shift 2 ;;
    --dir)   APP_DIR="${2:?}"; shift 2 ;;
    --lines) LINES="${2:?}"; shift 2 ;;
    -h|--help) usage; exit 0 ;;
    *) die "Unknown argument: $1 (see --help)" ;;
  esac
done

set_app_paths
require_app

# Game logs live in the Windows user profile (AppData) or next to the game.
find_logs() {
  find "$PFX/drive_c/users" "$PFX/drive_c/Games" "$APP_LOGS" \
    -type f \( -iname '*.log' -o -iname 'output_log*.txt' \) 2>/dev/null |
    while IFS= read -r f; do stat -f '%m %N' "$f"; done | sort -rn | cut -d' ' -f2-
}

NEWEST="$(find_logs | head -n 1 || true)"
[ -n "$NEWEST" ] || die "No log files found yet. Run the game once first."

case "$ACTION" in
  list)
    find_logs | while IFS= read -r f; do
      printf '%s  %7s  %s\n' "$(stat -f '%Sm' -t '%Y-%m-%d %H:%M' "$f")" \
        "$(du -h "$f" | cut -f1 | tr -d ' ')" "$f"
    done
    ;;
  show)
    echo "$NEWEST"
    echo "---"
    tail -n "$LINES" "$NEWEST"
    ;;
  follow)
    note "Following $NEWEST (Ctrl+C to stop). The game overwrites it on each launch."
    tail -n 20 -f "$NEWEST"
    ;;
esac
