#!/bin/bash
# Install Microsoft's Visual C++ runtime inside a wrapper, downloaded from
# Microsoft's official link (aka.ms). Many Windows games need it. Never use
# redistributables bundled with downloaded game copies.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=../lib/common.sh
. "$ROOT/lib/common.sh"

VCREDIST_URL="https://aka.ms/vs/17/release/vc_redist.x64.exe"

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

WORK="$(mktemp -d "${TMPDIR:-/tmp}/gw.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT

info "Downloading vc_redist.x64.exe from $VCREDIST_URL (~25 MB)"
curl -fL --retry 3 --progress-bar -o "$WORK/vc_redist.x64.exe" "$VCREDIST_URL" || die "Download failed."
is_pe_exe "$WORK/vc_redist.x64.exe" || die "The download is not a Windows executable."

cp "$WORK/vc_redist.x64.exe" "$PFX/drive_c/vc_redist.x64.exe"
info "Installing (silent, about a minute)"
run_wine 'C:\vc_redist.x64.exe' /install /quiet /norestart >/dev/null 2>&1 || true
wineserver_wait >/dev/null 2>&1 || true
rm -f "$PFX/drive_c/vc_redist.x64.exe"
ok "Visual C++ runtime installed"
