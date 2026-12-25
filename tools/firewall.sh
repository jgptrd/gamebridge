#!/bin/bash
# Firewall control for a wrapper's games: let them through the macOS firewall
# (incoming), or play with no internet at all (outgoing and incoming).
#
# allow — Wine starts each game from a per-launch copy of wine-preloader in a
# random temp path, so the firewall's "Allow" is never remembered and macOS
# asks again every session. The copies are byte-identical to wine-preloader,
# and the firewall matches by content hash, so one rule on wine-preloader
# covers every game and every launch (until the Wine engine is updated).
#
# offline — macOS has no built-in per-app block for outgoing connections, so
# this uses the packet filter (PF): a dedicated group (_gamebridge_offline),
# PF rules that drop that group's traffic, and the app launched under that
# group. Nothing is persistent: the rules live until "online" or a reboot,
# and only processes launched through "offline" are ever blocked.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=../lib/common.sh
. "$ROOT/lib/common.sh"

OFFLINE_GROUP="_gamebridge_offline"
PF_ANCHOR="gamebridge_offline"

usage() {
  cat <<EOF
Usage: tools/firewall.sh [COMMAND] --name NAME [--dir DIR]

  allow     Let the app's games accept incoming connections without asking
            (permanent rule on wine-preloader; asks for your password once)
  offline   Launch the app with NO internet access (asks for your password;
            lasts for that session's processes only)
  online    Remove the no-internet rules (next launches are normal again)
  test      Check that the no-internet block works, using curl, no game
  status    Show the firewall and no-internet state (default)
EOF
}

ACTION="status"
while [ $# -gt 0 ]; do
  case "$1" in
    allow|offline|online|test|status) ACTION="$1"; shift ;;
    --name) APP_NAME="${2:?}"; shift 2 ;;
    --dir)  APP_DIR="${2:?}"; shift 2 ;;
    -h|--help) usage; exit 0 ;;
    *) die "Unknown argument: $1 (see --help)" ;;
  esac
done

SFW=/usr/libexec/ApplicationFirewall/socketfilterfw
fw_on() { "$SFW" --getglobalstate 2>/dev/null | grep -q "enabled\|State = 1"; }
group_exists() { dscl . -read "/Groups/$OFFLINE_GROUP" >/dev/null 2>&1; }

# Run a generated script as root, with the password asked by macOS itself.
run_privileged() {
  /usr/bin/osascript -e "do shell script \"/bin/bash $(printf '%q' "$1")\" with administrator privileges"
}

pf_rules() {
  printf 'pass quick on lo0 all\nblock return out quick group %s\nblock return in quick group %s\n' \
    "$OFFLINE_GROUP" "$OFFLINE_GROUP"
}

# PF only blocks processes that kept the offline group. Wait for the app's Wine
# processes and close the game rather than let it run online unnoticed.
confirm_offline() {
  local want gids i
  want="$(dscl . -read "/Groups/$OFFLINE_GROUP" PrimaryGroupID 2>/dev/null | awk '{print $2}')"
  for i in $(seq 60); do
    gids="$(pgrep -f "$APP_CONTENTS/SharedSupport/wine/" | while read -r pid; do ps -o gid= -p "$pid"; done | tr -d ' ' | sort -u || true)"
    if [ -n "$gids" ]; then
      [ -n "$want" ] && [ "$gids" = "$want" ] && return 0
      wineserver_kill
      pkill -f "$APP_CONTENTS/MacOS/" 2>/dev/null || true
      die "The block could not be applied to $APP_NAME, so it was closed."
    fi
    sleep 0.5
  done
  die "$APP_NAME did not start."
}

# Root-side setup shared by offline and test: group + PF rules + PF enabled.
emit_setup() {
  cat <<EOF
dseditgroup -o read '$OFFLINE_GROUP' >/dev/null 2>&1 ||
  dseditgroup -o create -r 'GameBridge offline play' '$OFFLINE_GROUP'
{ cat /etc/pf.conf
  echo 'anchor "$PF_ANCHOR" all'
  echo "load anchor \"$PF_ANCHOR\" from \"\$RULES\""
} >"\$RULES.full"
pfctl -q -f "\$RULES.full"
pfctl -s info 2>/dev/null | grep -q 'Status: Enabled' || pfctl -q -e 2>/dev/null || true
EOF
}

case "$ACTION" in

status)
  if fw_on; then
    echo "macOS firewall (incoming): on — tools/firewall.sh allow adds the permanent rule"
  else
    echo "macOS firewall (incoming): off (games will not be asked)"
  fi
  if group_exists; then
    echo "No-internet group:         $OFFLINE_GROUP exists"
  else
    echo "No-internet group:         not created yet (first 'offline' run creates it)"
  fi
  echo "Block rules state:         run 'tools/firewall.sh test' to verify (needs your password)"
  exit 0
  ;;

allow)
  set_app_paths
  require_app
  PRELOADER="$APP_CONTENTS/SharedSupport/wine/bin/wine-preloader"
  [ -f "$PRELOADER" ] || die "wine-preloader not found in $APP_NAME.app"
  if ! fw_on; then
    ok "The macOS firewall is off; no rule needed."
    exit 0
  fi
  info "macOS will ask for your administrator password (Cancel just skips this)."
  if /usr/bin/osascript -e "do shell script \"$SFW --add '$PRELOADER' && $SFW --unblockapp '$PRELOADER'\" with administrator privileges" >/dev/null 2>&1; then
    ok "Firewall rule added: games in this wrapper accept connections without asking."
  else
    warn "Skipped. macOS will keep asking when a game listens for other players."
    warn "Run later: tools/firewall.sh allow --name \"$APP_NAME\""
    exit 1
  fi
  ;;

offline)
  set_app_paths
  require_app
  app_is_running && die "$APP_NAME is already running with normal internet. Quit it first, then run offline again."
  BIN_NAME="$(plist_get CFBundleExecutable || true)"; BIN_NAME="${BIN_NAME:-Sikarugir}"
  BIN="$APP_CONTENTS/MacOS/$BIN_NAME"
  [ -x "$BIN" ] || die "App binary not found: $BIN"
  WORK="$(mktemp -d "${TMPDIR:-/tmp}/gw.XXXXXX")"
  trap 'rm -rf "$WORK"' EXIT
  pf_rules >"$WORK/rules"
  # sudo starts with a clean environment; keep the FPS counter's settings only.
  HUD_ENV="$(env | grep -E '^(GB_HUD=[01]|MTL_HUD_LOG_ENABLED=1)$' | tr '\n' ' ' || true)"
  {
    echo "set -e"
    echo "RULES='$WORK/rules'"
    emit_setup
    printf 'sudo -H -u %q -g %q /usr/bin/env '"$HUD_ENV"'/usr/bin/nohup %q >/dev/null 2>&1 </dev/null &\n' "$USER" "$OFFLINE_GROUP" "$BIN"
    echo "echo GB_OFFLINE_OK"
  } >"$WORK/root.sh"
  info "macOS will ask for your administrator password to block the game's internet."
  OUT="$(run_privileged "$WORK/root.sh" 2>/dev/null || true)"
  case "$OUT" in
    *GB_OFFLINE_OK*)
      confirm_offline
      ok "$APP_NAME launched with no internet access."
      note "Only this launch (and the rules) are offline; normal opens from Finder keep internet."
      note "Rules last until 'tools/firewall.sh online' or a reboot." ;;
    *)
      die "Cancelled or failed; nothing was launched." ;;
  esac
  ;;

test)
  WORK="$(mktemp -d "${TMPDIR:-/tmp}/gw.XXXXXX")"
  trap 'rm -rf "$WORK"' EXIT
  pf_rules >"$WORK/rules"
  {
    echo "set -e"
    echo "RULES='$WORK/rules'"
    emit_setup
    printf 'if sudo -u %q -g %q /usr/bin/curl -sm 6 https://captive.apple.com >/dev/null 2>&1; then echo GB_LEAK; else echo GB_BLOCKED; fi\n' \
      "$USER" "$OFFLINE_GROUP"
  } >"$WORK/root.sh"
  info "macOS will ask for your administrator password to run the check."
  OUT="$(run_privileged "$WORK/root.sh" 2>/dev/null || true)"
  if ! /usr/bin/curl -sm 6 https://captive.apple.com >/dev/null 2>&1; then
    warn "This Mac seems to have no internet right now; the test cannot tell anything."
    exit 1
  fi
  case "$OUT" in
    *GB_BLOCKED*) ok "Block works: a process in $OFFLINE_GROUP cannot reach the internet (this Mac can)." ;;
    *GB_LEAK*)    die "Block did NOT work: the test process reached the internet." ;;
    *)            die "Cancelled or failed; nothing was checked." ;;
  esac
  note "Rules are loaded now; remove them with 'tools/firewall.sh online' or keep them for offline play."
  ;;

online)
  WORK="$(mktemp -d "${TMPDIR:-/tmp}/gw.XXXXXX")"
  trap 'rm -rf "$WORK"' EXIT
  printf 'pfctl -q -f /etc/pf.conf\necho GB_ONLINE_OK\n' >"$WORK/root.sh"
  info "macOS will ask for your administrator password to remove the rules."
  OUT="$(run_privileged "$WORK/root.sh" 2>/dev/null || true)"
  case "$OUT" in
    *GB_ONLINE_OK*) ok "No-internet rules removed; everything launches normally again." ;;
    *)              die "Cancelled or failed; the rules (if any) are still loaded." ;;
  esac
  ;;

esac
