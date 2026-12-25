#!/bin/bash
# GameBridge — Windows games bridge for macOS: builds <Name>.app from Sikarugir's
# template and a CrossOver-based Wine engine, then puts a game inside it,
# either by copying an already-installed game folder or by running its installer.
#
# Derived from github.com/jgptrd/warframe-macos-wrapper (MIT).
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib/common.sh
. "$ROOT/lib/common.sh"

usage() {
  cat <<EOF
GameBridge — Windows games bridge for macOS (v$GW_VERSION)

Usage:
  ./install.sh --name NAME --game-dir DIR [--exe FILE.exe]    # copy an installed (portable) game
  ./install.sh --name NAME --installer FILE.exe|.msi          # run a game's installer (interactive)
  ./install.sh --name NAME --skip-install                     # build an empty wrapper only

Options:
  --name NAME        App name (required) → NAME.app
  --dir DIR          Folder for the app (default: $APP_DIR)
  --game-dir DIR     Folder of an already-installed game; copied into the wrapper
  --exe PATH         The game's .exe: relative to --game-dir, or a C:\\ path after --installer
  --args "FLAGS"     Command-line arguments for the game
  --installer FILE   A .exe or .msi installer to run inside the wrapper
  --renderer R       Graphics backend: dxmt (default), d3dmetal or dxvk
  --hud              Show the FPS counter (Metal HUD); off by default
  --sandbox          Remove the Z: drive so the game cannot see the Mac's files
  --skip-install     Only build the wrapper; add a game later
  --launch           Open the app when the install finishes
  -y, --yes          Don't ask for confirmation
  -h, --help         Show this help
EOF
}

GAME_DIR=""
GAME_EXE=""
GAME_ARGS=""
INSTALLER=""
RENDERER="dxmt"
HUD=0
SANDBOX=0
SKIP_INSTALL=0
LAUNCH=0
ASSUME_YES=0

while [ $# -gt 0 ]; do
  case "$1" in
    --name)         APP_NAME="${2:?--name needs a value}"; shift 2 ;;
    --dir)          APP_DIR="${2:?--dir needs a value}"; shift 2 ;;
    --game-dir)     GAME_DIR="${2:?--game-dir needs a folder}"; shift 2 ;;
    --exe)          GAME_EXE="${2:?--exe needs a path}"; shift 2 ;;
    --args)         GAME_ARGS="${2:?--args needs a value}"; shift 2 ;;
    --installer)    INSTALLER="${2:?--installer needs a file}"; shift 2 ;;
    --renderer)     RENDERER="${2:?--renderer needs a value}"; shift 2 ;;
    --hud)          HUD=1; shift ;;
    --sandbox)      SANDBOX=1; shift ;;
    --skip-install) SKIP_INSTALL=1; shift ;;
    --launch)       LAUNCH=1; shift ;;
    -y|--yes)       ASSUME_YES=1; shift ;;
    -h|--help)      usage; exit 0 ;;
    *)              die "Unknown option: $1 (see --help)" ;;
  esac
done

set_app_paths
case "$RENDERER" in dxmt|d3dmetal|dxvk) ;; *) die "Unknown renderer '$RENDERER' (use dxmt, d3dmetal or dxvk)." ;; esac

MODES=0
[ -n "$GAME_DIR" ] && MODES=$((MODES + 1))
[ -n "$INSTALLER" ] && MODES=$((MODES + 1))
[ "$SKIP_INSTALL" = 1 ] && MODES=$((MODES + 1))
[ "$MODES" = 1 ] || die "Pick exactly one of --game-dir, --installer or --skip-install (see --help)."

UE_GAME=0
if [ -n "$GAME_DIR" ]; then
  [ -d "$GAME_DIR" ] || die "No such folder: $GAME_DIR"
  GAME_DIR="$(cd "$GAME_DIR" && pwd)"
  UE_SHIPPING="$(find_ue_shipping_exe "$GAME_DIR" || true)"
  [ -n "$UE_SHIPPING" ] && UE_GAME=1
  if [ -n "$GAME_EXE" ]; then
    [ -f "$GAME_DIR/$GAME_EXE" ] || die "No such file: $GAME_DIR/$GAME_EXE (give --exe relative to --game-dir)"
    is_pe_exe "$GAME_DIR/$GAME_EXE" || die "$GAME_EXE is not a Windows executable."
  elif [ "$UE_GAME" = 1 ]; then
    # Unreal Engine: skip the root bootstrap (its runtime check fails under
    # Wine) and run the Shipping executable directly.
    GAME_EXE="${UE_SHIPPING#"$GAME_DIR/"}"
  else
    GAME_EXE="$(find_game_exes "$GAME_DIR" | head -n 1 || true)"
    [ -n "$GAME_EXE" ] || die "No .exe found in $GAME_DIR. Point --exe at the game's executable."
    GAME_EXE="${GAME_EXE#"$GAME_DIR/"}"
  fi
fi
if [ -n "$INSTALLER" ]; then
  [ -f "$INSTALLER" ] || die "No such file: $INSTALLER"
  INSTALLER="$(cd "$(dirname "$INSTALLER")" && pwd)/$(basename "$INSTALLER")"
  case "$(file -b "$INSTALLER")" in
    *"MSI Installer"*|PE32*executable*) ;;
    *) die "$INSTALLER is not a Windows installer (.exe or .msi)." ;;
  esac
fi

TEMPLATE_TARBALL="$SIKARUGIR_SUPPORT/Template/$TEMPLATE_NAME.tar.xz"
ENGINE_TARBALL="$SIKARUGIR_SUPPORT/Engines/$ENGINE_NAME.tar.xz"
STEP_TOTAL=6
[ "$SKIP_INSTALL" = 1 ] && STEP_TOTAL=5

printf '%sGameBridge — Windows games bridge for macOS%s v%s\n' "$C_BOLD" "$C_OFF" "$GW_VERSION"
note "Running Windows games through Wine is unsupported by their publishers. Only use games you own."

# 1 ---------------------------------------------------------------------------
step "Checking this Mac"
[ "$(uname -s)" = "Darwin" ] || die "This only runs on macOS."
OS_VERSION="$(sw_vers -productVersion)"
version_ge "$OS_VERSION" "$MIN_MACOS" || die "macOS $MIN_MACOS or later is required (this Mac has $OS_VERSION)."
ARCH="$(uname -m)"
if [ "$ARCH" = "arm64" ]; then
  if ! /usr/bin/arch -x86_64 /usr/bin/true 2>/dev/null; then
    die "Rosetta 2 is not installed. Install it, then run this script again:
      softwareupdate --install-rosetta --agree-to-license"
  fi
else
  warn "Intel Mac: not tested. DXMT may work; D3DMetal does not."
  [ "$RENDERER" = "d3dmetal" ] && die "D3DMetal needs Apple Silicon."
fi
FREE="$(free_gb)"
NEED_GB=3   # template + engine + prefix
if [ -n "$GAME_DIR" ]; then
  GAME_GB="$(dir_size_gb "$GAME_DIR")"
  NEED_GB=$((NEED_GB + GAME_GB))
fi
[ "$FREE" -ge "$NEED_GB" ] || die "Only $FREE GB free; about $NEED_GB GB are needed."
[ ! -e "$APP_PATH" ] || die "$APP_PATH already exists. Pick another --name, or remove it first with ./uninstall.sh"
ok "macOS $OS_VERSION ($ARCH), $FREE GB free"
[ -n "$GAME_DIR" ] && anticheat_warn "$GAME_DIR"

cat <<EOF

This will:
  • download Sikarugir's wrapper template ($TEMPLATE_NAME, ~96 MB) and the
    CrossOver-based Wine engine ($ENGINE_NAME, ~172 MB) from github.com/Sikarugir-App
    (skipped if already cached)
  • build $APP_PATH
EOF
[ -n "$GAME_DIR" ]  && echo "  • copy $GAME_DIR (~${GAME_GB} GB) into it and set it to run $GAME_EXE"
[ "$UE_GAME" = 1 ]  && echo "  • install Microsoft's Visual C++ runtime (vc_redist.x64.exe, ~25 MB from aka.ms),
    which Unreal Engine games need"
[ -n "$INSTALLER" ] && echo "  • run $(basename "$INSTALLER") inside it (its windows will open; click through them)"
[ "$SANDBOX" = 1 ]  && echo "  • remove the Z: drive, so the game cannot see the Mac's files"
echo
confirm "Continue?" || { echo "Cancelled."; exit 0; }

WORK="$(mktemp -d "${TMPDIR:-/tmp}/gw.XXXXXX")"
APP_CREATED=0
cleanup() {
  local rc=$?
  rm -rf "$WORK"
  if [ "$rc" -ne 0 ] && [ "$APP_CREATED" = 1 ]; then
    warn "Install did not finish. Logs: $APP_LOGS"
    warn "To remove the partial app: ./uninstall.sh --name \"$APP_NAME\" --dir \"$APP_DIR\""
  fi
}
trap cleanup EXIT

# 2 ---------------------------------------------------------------------------
step "Downloading the wrapper template and Wine engine"
download_verified "$TEMPLATE_URL" "$TEMPLATE_TARBALL" "$TEMPLATE_SHA256"
download_verified "$ENGINE_URL" "$ENGINE_TARBALL" "$ENGINE_SHA256"

# 3 ---------------------------------------------------------------------------
step "Building $APP_NAME.app"
tar -xJf "$TEMPLATE_TARBALL" -C "$WORK"
tar -xJf "$ENGINE_TARBALL" -C "$WORK"
[ -d "$WORK/$TEMPLATE_NAME.app/Contents" ] || die "Unexpected template layout in $TEMPLATE_NAME."
[ -x "$WORK/wswine.bundle/bin/wine" ] || die "Unexpected engine layout in $ENGINE_NAME."
mv "$WORK/wswine.bundle" "$WORK/$TEMPLATE_NAME.app/Contents/SharedSupport/wine"
mkdir -p "$APP_DIR"
mv "$WORK/$TEMPLATE_NAME.app" "$APP_PATH"
APP_CREATED=1
mkdir -p "$APP_LOGS"
INSTALL_LOG="$APP_LOGS/gw-install.log"
{ echo "game-wrapper $GW_VERSION install on $(date)"; echo "macOS $OS_VERSION $ARCH"; } >"$INSTALL_LOG"

# CFBundleIdentifier is left alone: Sikarugir's launcher assigns its own on first run.
plist_set_string CFBundleName "$APP_NAME"
plist_set_string GWVersion "$GW_VERSION"
plist_set_string GWEngine "$ENGINE_NAME"
ok "Engine: $(cat "$APP_CONTENTS/SharedSupport/wine/version" 2>/dev/null || echo "$ENGINE_NAME")"

# 4 ---------------------------------------------------------------------------
step "Creating the Windows environment (about 1–2 minutes)"
"$APP_CONTENTS/MacOS/wineskinlauncher" WSS-wineprefixcreate >>"$INSTALL_LOG" 2>&1 || true
[ -d "$PFX/drive_c/windows/system32" ] || die "Wine prefix was not created (see $INSTALL_LOG)."
ok "Prefix ready"

# 5 ---------------------------------------------------------------------------
if [ -n "$GAME_DIR" ]; then
  step "Copying the game into the wrapper (~${GAME_GB} GB)"
  DEST="$PFX/drive_c/Games/$APP_NAME"
  mkdir -p "$(dirname "$DEST")"
  ditto "$GAME_DIR" "$DEST" || die "Copy failed."
  PROGRAM="/Games/$APP_NAME/$GAME_EXE"
  set_program "$PROGRAM"
  ok "Game at C:\\Games\\$APP_NAME, runs ${GAME_EXE}"
  if [ "$UE_GAME" = 1 ]; then
    note "Unreal Engine game detected: using the Shipping exe and installing the VC++ runtime."
    install_vcredist
  fi
elif [ -n "$INSTALLER" ]; then
  step "Running the installer (click through its windows; close it when it finishes)"
  INST_NAME="$(basename "$INSTALLER")"
  cp "$INSTALLER" "$PFX/drive_c/$INST_NAME"
  MARKER="$WORK/before-install"
  touch "$MARKER"
  case "$INST_NAME" in
    *.msi|*.MSI) run_wine msiexec /i "C:\\$INST_NAME" >>"$INSTALL_LOG" 2>&1 || true ;;
    *)           run_wine "C:\\$INST_NAME" >>"$INSTALL_LOG" 2>&1 || true ;;
  esac
  wineserver_wait >>"$INSTALL_LOG" 2>&1 || true
  rm -f "$PFX/drive_c/$INST_NAME"
  if [ -n "$GAME_EXE" ]; then
    WIN_PATH="${GAME_EXE#C:}"; WIN_PATH="${WIN_PATH#c:}"
    PROGRAM="$(printf '%s' "$WIN_PATH" | tr '\\' '/')"
    case "$PROGRAM" in /*) ;; *) PROGRAM="/$PROGRAM" ;; esac
    [ -f "$PFX/drive_c$PROGRAM" ] || die "After the install, C:$WIN_PATH does not exist (check the paths under $PFX/drive_c)."
    set_program "$PROGRAM"
  else
    # Look only at what the installer just wrote, so Wine's own files don't match.
    NEW_EXE="$(find "$PFX/drive_c" -type f -iname '*.exe' -newer "$MARKER" \
      ! -path "*/windows/*" 2>/dev/null | grep -Ev "/($NON_GAME_EXE_RE)[^/]*\.exe\$" |
      awk '{ print gsub("/","/"), $0 }' | sort -n | cut -d' ' -f2- | head -n 1 || true)"
    if [ -n "$NEW_EXE" ]; then
      PROGRAM="${NEW_EXE#"$PFX/drive_c"}"
      set_program "$PROGRAM"
    else
      warn "Could not tell which .exe the installer created. Set it later with: tools/set-exe.sh 'C:\\path\\to\\game.exe'"
      PROGRAM=""
    fi
  fi
  [ -n "$PROGRAM" ] && ok "App set to run C:$(printf '%s' "$PROGRAM" | tr '/' '\\')"
fi

# 6 ---------------------------------------------------------------------------
step "Applying settings"
if [ -n "${PROGRAM:-}" ]; then
  if "$ROOT/tools/icon.sh" from-exe --name "$APP_NAME" --dir "$APP_DIR" >>"$INSTALL_LOG" 2>&1; then
    ok "App icon taken from the game's exe"
  fi
fi
set_renderer "$RENDERER"
ok "Graphics: $(renderer_label "$RENDERER")"
plist_set_int METAL_HUD "$HUD"
[ "$HUD" = 1 ] && ok "FPS counter (Metal HUD) on"
[ -n "$GAME_ARGS" ] && { set_program_flags "$GAME_ARGS"; ok "Arguments: $GAME_ARGS"; }
if [ "$SANDBOX" = 1 ]; then
  sandbox_prefix
  ok "Z: drive removed (the game only sees C:)"
fi
mole_protect
if ! "$ROOT/tools/firewall.sh" allow --name "$APP_NAME" --dir "$APP_DIR"; then
  true  # declined or failed: the game still runs, macOS will just ask
fi

echo
printf '%sDone.%s %s\n' "$C_GRN" "$C_OFF" "$APP_PATH"
if [ "$SKIP_INSTALL" = 0 ]; then
  cat <<EOF

Next:
  1. Open $APP_NAME.app (Finder → $(dirname "$APP_PATH" | sed "s|^$HOME|your home folder|")).
  2. If the game opens in exclusive fullscreen and misbehaves, switch it to
     windowed or borderless in its own video settings.

Switch graphics backend:  tools/renderer.sh --name "$APP_NAME" d3dmetal   (or dxmt, dxvk)
Play with no internet:    tools/firewall.sh offline --name "$APP_NAME"
Status and logs:          tools/status.sh --name "$APP_NAME"
Change the game's exe:    tools/set-exe.sh --name "$APP_NAME" 'C:\\Games\\...\\game.exe'
EOF
  [ "$LAUNCH" = 1 ] && open "$APP_PATH"
fi
exit 0
