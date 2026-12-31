#!/bin/bash
# Run a Wine program inside a wrapper's prefix: winecfg, regedit, cmd, an
# installer already copied into C:, etc. The app must not be running.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=../lib/common.sh
. "$ROOT/lib/common.sh"

usage() {
  cat <<EOF
Usage: tools/wine-cmd.sh --name NAME [--dir DIR] COMMAND [ARGS...]

Examples:
  tools/wine-cmd.sh --name "My Game" winecfg
  tools/wine-cmd.sh --name "My Game" reg query 'HKCU\\Software'
  tools/wine-cmd.sh --name "My Game" 'C:\\vc_redist.x64.exe' /install /quiet /norestart
EOF
}

while [ $# -gt 0 ]; do
  case "$1" in
    --name) APP_NAME="${2:?}"; shift 2 ;;
    --dir)  APP_DIR="${2:?}"; shift 2 ;;
    -h|--help) usage; exit 0 ;;
    *) break ;;
  esac
done
[ $# -gt 0 ] || { usage; exit 1; }

set_app_paths
require_app

run_wine "$@"
wineserver_wait || true
