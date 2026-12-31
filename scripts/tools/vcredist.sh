#!/bin/bash
# Install Microsoft's Visual C++ runtime inside a wrapper, downloaded from
# Microsoft's official link (aka.ms). Many Windows games need it. Never use
# redistributables bundled with downloaded game copies.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=../lib/common.sh
. "$ROOT/lib/common.sh"

usage() { echo "Usage: tools/vcredist.sh --name NAME [--dir DIR]"; }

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
app_is_running && die "$APP_NAME is running. Quit it first."

install_vcredist
