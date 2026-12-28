# shellcheck shell=bash
# Shared settings and helpers, sourced by install.sh, uninstall.sh and tools/*.sh.
# Written for the bash 3.2 that ships with macOS (no associative arrays, no mapfile).
#
# Derived from github.com/jgptrd/warframe-macos-wrapper (MIT), generalized to
# wrap any Windows game.

GW_VERSION="0.5.0"

# --- Pinned upstream components ------------------------------------------------
# Downloaded from Sikarugir's official GitHub releases at install time. They are
# never redistributed by this project. Hashes match GitHub's published digests.
TEMPLATE_NAME="Template-1.0.27"
TEMPLATE_URL="https://github.com/Sikarugir-App/Template/releases/download/v1.0/${TEMPLATE_NAME}.tar.xz"
TEMPLATE_SHA256="dd0778f7b553d63df9b0f4e2cda3f3c6c005aabb75588c84d604afe80cdedbb9"

# Wine engine built from CodeWeavers' open-source CrossOver 24.0.7 tree.
ENGINE_NAME="WS12WineCX24.0.7_7"
ENGINE_URL="https://github.com/Sikarugir-App/Engines/releases/download/v1.0/${ENGINE_NAME}.tar.xz"
ENGINE_SHA256="203f9e9fd6c2cc77e6525d798a434ced326145db34a356355e05659d3445fd1c"

# --- Locations -----------------------------------------------------------------
# Same cache folders Sikarugir Creator uses, so both tools share downloads.
SIKARUGIR_SUPPORT="$HOME/Library/Application Support/Sikarugir"
APP_DIR="${GW_APP_DIR:-$HOME/Applications/GameBridge}"
APP_NAME="${GW_APP_NAME:-}"

MIN_MACOS="14.6"   # Sikarugir template minimum

# --- Output --------------------------------------------------------------------
if [ -t 1 ]; then
  C_BOLD=$'\033[1m'; C_DIM=$'\033[2m'; C_RED=$'\033[31m'
  C_GRN=$'\033[32m'; C_YEL=$'\033[33m'; C_OFF=$'\033[0m'
else
  C_BOLD=""; C_DIM=""; C_RED=""; C_GRN=""; C_YEL=""; C_OFF=""
fi

info() { printf '%s==>%s %s\n' "$C_BOLD" "$C_OFF" "$*"; }
ok()   { printf '%s ✓%s %s\n' "$C_GRN" "$C_OFF" "$*"; }
note() { printf '%s   %s%s\n' "$C_DIM" "$*" "$C_OFF"; }
warn() { printf '%s ! %s%s\n' "$C_YEL" "$*" "$C_OFF" >&2; }
die()  { printf '%s ✗ %s%s\n' "$C_RED" "$*" "$C_OFF" >&2; exit 1; }

STEP_TOTAL=0
STEP_NUM=0
step() { STEP_NUM=$((STEP_NUM + 1)); printf '\n%s[%d/%d] %s%s\n' "$C_BOLD" "$STEP_NUM" "$STEP_TOTAL" "$*" "$C_OFF"; }

# confirm "Question?" -> 0 for yes. Honors ASSUME_YES=1.
confirm() {
  [ "${ASSUME_YES:-0}" = 1 ] && return 0
  [ -t 0 ] || die "Not running in an interactive terminal; re-run with --yes to continue."
  local reply
  printf '%s [y/N] ' "$1"
  read -r reply || reply=""
  case "$reply" in y|Y|yes|YES|Yes|s|S|si|SI|Si|sí|Sí) return 0 ;; *) return 1 ;; esac
}

# --- Paths inside a wrapper ----------------------------------------------------
set_app_paths() {
  [ -n "$APP_NAME" ] || die "No app name. Pass --name \"My Game\"."
  case "$APP_NAME" in */*) die "Invalid app name: '$APP_NAME'" ;; esac
  APP_PATH="$APP_DIR/$APP_NAME.app"
  APP_CONTENTS="$APP_PATH/Contents"
  APP_PLIST="$APP_CONTENTS/Info.plist"
  PFX="$APP_CONTENTS/SharedSupport/prefix"
  WINE_BIN="$APP_CONTENTS/SharedSupport/wine/bin"
  APP_LOGS="$APP_CONTENTS/SharedSupport/Logs"
}

require_app() {
  [ -f "$APP_PLIST" ] || die "No wrapper found at $APP_PATH (use --name/--dir if you installed it elsewhere)."
}

# --- Info.plist ----------------------------------------------------------------
PLISTBUDDY=/usr/libexec/PlistBuddy

plist_get() { "$PLISTBUDDY" -c "Print ':$1'" "$APP_PLIST" 2>/dev/null; }

# plutil, because PlistBuddy cannot take a value with an apostrophe.
plist_set_string() { plutil -replace "$1" -string "$2" "$APP_PLIST"; }

plist_set_int() {
  "$PLISTBUDDY" -c "Set ':$1' $2" "$APP_PLIST" 2>/dev/null ||
    "$PLISTBUDDY" -c "Add ':$1' integer $2" "$APP_PLIST"
}

# The program the app runs, as a path under drive_c (e.g. /Games/Foo/Foo.exe).
set_program()       { plist_set_string "Program Name and Path" "$1"; }
get_program()       { plist_get "Program Name and Path"; }
set_program_flags() { plist_set_string "Program Flags" "$1"; }

# --- Graphics backend ----------------------------------------------------------
# Sikarugir picks D3DMetal when D3DMETAL=1, DXVK when DXVK=1, and DXMT otherwise.
get_renderer() {
  if [ "$(plist_get D3DMETAL)" = "1" ]; then echo "d3dmetal"
  elif [ "$(plist_get DXVK)" = "1" ]; then echo "dxvk"
  else echo "dxmt"
  fi
}

set_renderer() {
  case "$1" in
    dxmt)
      plist_set_int D3DMETAL 0; plist_set_int DXVK 0 ;;
    d3dmetal)
      [ "$(uname -m)" = "arm64" ] || die "D3DMetal only works on Apple Silicon Macs."
      plist_set_int D3DMETAL 1; plist_set_int DXVK 0 ;;
    dxvk)
      plist_set_int D3DMETAL 0; plist_set_int DXVK 1 ;;
    *) die "Unknown renderer '$1' (use dxmt, d3dmetal or dxvk)." ;;
  esac
}

renderer_label() {
  case "$1" in
    dxmt)     echo "DXMT (open source, DirectX 11 → Metal)" ;;
    d3dmetal) echo "D3DMetal (Apple, DirectX 11/12 → Metal)" ;;
    dxvk)     echo "DXVK (DirectX 11 → Vulkan → MoltenVK)" ;;
    *)        echo "$1" ;;
  esac
}

# --- Wine ----------------------------------------------------------------------
# Running the engine directly needs the template's bundled libraries on the path.
wine_env() {
  env WINEPREFIX="$PFX" WINEDEBUG="${WINEDEBUG:--all}" \
    DYLD_FALLBACK_LIBRARY_PATH="$APP_CONTENTS/Frameworks:/usr/lib" "$@"
}
run_wine()        { wine_env "$WINE_BIN/wine" "$@"; }
wineserver_wait() { wine_env "$WINE_BIN/wineserver" -w; }
wineserver_kill() { wine_env "$WINE_BIN/wineserver" -k >/dev/null 2>&1 || true; }

# A path as a literal pattern for pgrep/pkill: names can have parentheses, "+"...
re_escape() { printf '%s' "$1" | sed 's/[][(){}.*+?^$|\\]/\\&/g'; }

# Match the app's own Wine processes (wineserver runs whenever the app does), not
# any process with a path inside the app.
app_is_running() { pgrep -f "$(re_escape "$APP_CONTENTS")/SharedSupport/wine/" >/dev/null 2>&1; }

# Remove the Z: drive (a link to the Mac's whole disk) so the game only sees C:.
# Wine may recreate it on engine updates; tools/status.sh reports its state.
sandbox_prefix() {
  if [ -L "$PFX/dosdevices/z:" ] || [ -e "$PFX/dosdevices/z:" ]; then
    rm -f "$PFX/dosdevices/z:"
  fi
}

# --- Game executables ------------------------------------------------------------
is_pe_exe() {
  case "$(file -b "$1" 2>/dev/null)" in PE32*executable*) return 0 ;; *) return 1 ;; esac
}

# Helpers, installers and redistributables that are never the game itself.
NON_GAME_EXE_RE='UnityCrashHandler|crashpad_handler|CrashReportClient|CrashSender|vc_?redist|vcredist|dxsetup|DXSETUP|dotNet|oalinst|unins[0-9]*|UnityPlayer|install|setup|launcher_cleanup|EasyAntiCheat|BattlEye'

# Print game-looking .exe files under a folder, best candidates first (shallow before deep).
find_game_exes() {
  find "$1" -type f -iname '*.exe' 2>/dev/null |
    grep -Ev "/($NON_GAME_EXE_RE)[^/]*\.exe\$|/_CommonRedist/|/Redist/|/redist/" |
    awk '{ print gsub("/","/"), $0 }' | sort -n | cut -d' ' -f2-
}

# Unreal Engine games: the small bootstrap exe in the game's root fails its
# VC++ runtime check under Wine even when the runtime is installed, so run the
# Shipping exe directly. The game itself still needs the runtime (install_vcredist).
find_ue_shipping_exe() {
  find "$1" -type f -iname '*-Shipping.exe' -path '*/Binaries/Win64/*' 2>/dev/null | head -n 1
}

# Microsoft's official short link to the current VC++ x64 redistributable.
VCREDIST_URL="https://aka.ms/vs/17/release/vc_redist.x64.exe"

install_vcredist() {
  local work exe
  work="$(mktemp -d "${TMPDIR:-/tmp}/gw.XXXXXX")"
  exe="$work/vc_redist.x64.exe"
  info "Downloading vc_redist.x64.exe from $VCREDIST_URL (~25 MB)"
  curl -fL --retry 3 --progress-bar -o "$exe" "$VCREDIST_URL" || { rm -rf "$work"; die "Download failed: $VCREDIST_URL"; }
  is_pe_exe "$exe" || { rm -rf "$work"; die "The download is not a Windows executable."; }
  cp "$exe" "$PFX/drive_c/vc_redist.x64.exe"
  info "Installing the Visual C++ runtime (silent, about a minute)"
  run_wine 'C:\vc_redist.x64.exe' /install /quiet /norestart >/dev/null 2>&1 || true
  wineserver_wait >/dev/null 2>&1 || true
  rm -f "$PFX/drive_c/vc_redist.x64.exe"
  rm -rf "$work"
  ok "Visual C++ runtime installed"
}

anticheat_warn() {
  if find "$1" -maxdepth 3 \( -iname '*EasyAntiCheat*' -o -iname '*BattlEye*' \) -print -quit 2>/dev/null | grep -q .; then
    warn "This game ships EasyAntiCheat/BattlEye. Kernel anti-cheat does not work under Wine; online modes will likely fail."
  fi
}

# --- Misc ----------------------------------------------------------------------
sha256_of() { shasum -a 256 "$1" | awk '{print $1}'; }

free_gb() { df -k "$HOME" | awk 'NR==2 { print int($4 / 1024 / 1024) }'; }

dir_size_gb() { du -sk "$1" 2>/dev/null | awk '{ print int($1 / 1024 / 1024) + 1 }'; }

# version_ge A B -> 0 when A >= B (numeric, dot separated, up to 3 parts)
version_ge() {
  local IFS=.
  # shellcheck disable=SC2206
  local -a a=($1) b=($2)
  local i x y
  for i in 0 1 2; do
    x=${a[$i]:-0}; y=${b[$i]:-0}
    if ((10#$x > 10#$y)); then return 0; fi
    if ((10#$x < 10#$y)); then return 1; fi
  done
  return 0
}

# download_verified URL DEST SHA256 (reuses DEST when it already matches)
download_verified() {
  local url=$1 dest=$2 sha=$3 name
  name=$(basename "$dest")
  if [ -f "$dest" ] && [ "$(sha256_of "$dest")" = "$sha" ]; then
    ok "$name (already downloaded)"
    return 0
  fi
  mkdir -p "$(dirname "$dest")"
  info "Downloading $name"
  curl -fL --retry 3 --progress-bar -o "$dest.part" "$url" || { rm -f "$dest.part"; die "Download failed: $url"; }
  if [ "$(sha256_of "$dest.part")" != "$sha" ]; then
    rm -f "$dest.part"
    die "Checksum mismatch for $name. Upstream may have changed; please open an issue."
  fi
  mv "$dest.part" "$dest"
  ok "$name"
}

# Paths Mole (https://mole.fit) must never clean while the wrapper is in use.
mole_patterns() {
  printf '%s\n' \
    "$APP_PATH" \
    "$APP_PATH/*" \
    "$SIKARUGIR_SUPPORT*" \
    "/private/var/folders/*/*/T/winetemp-*" \
    "/var/folders/*/*/T/winetemp-*" \
    "/private/var/folders/*/*/T/.wine-*" \
    "/var/folders/*/*/T/.wine-*" \
    "/private/tmp/.wine-*" \
    "/tmp/.wine-*"
}

# Adds the patterns to an existing Mole whitelist. Creating the file from scratch
# would replace Mole's built-in protections, so in that case we only explain.
mole_protect() {
  local wl="$HOME/.config/mole/whitelist" line added=0
  if [ -f "$wl" ]; then
    while IFS= read -r line; do
      if ! grep -qxF "$line" "$wl"; then
        [ "$added" = 0 ] && printf '\n# GameBridge (%s)\n' "$APP_NAME" >>"$wl"
        printf '%s\n' "$line" >>"$wl"
        added=$((added + 1))
      fi
    done < <(mole_patterns)
    if [ "$added" -gt 0 ]; then ok "Mole: protected the wrapper in $wl"; else ok "Mole: wrapper already protected"; fi
  elif command -v mo >/dev/null 2>&1; then
    warn "Mole is installed but has no custom whitelist. Run 'mo clean --whitelist' and add:"
    mole_patterns | sed 's/^/      /' >&2
  fi
}
