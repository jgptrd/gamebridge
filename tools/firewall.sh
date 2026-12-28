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
# Reading PF needs root, so what was last done to the rules is noted here with the
# id of the current boot: a restart always clears them.
RULES_NOTE="$HOME/Library/Application Support/GameBridge/block-rules"

usage() {
  cat <<EOF
Usage: tools/firewall.sh [COMMAND] --name NAME [--dir DIR]

  allow     Let the app's games accept incoming connections without asking
            (permanent rule on wine-preloader; asks for your password once)
  ask       Remove that rule, so macOS asks again
  offline   Launch the app with NO internet access (asks for your password;
            lasts for that session's processes only)
  online    Remove the no-internet rules (next launches are normal again)
  test      Check that the no-internet block works, using curl, no game
  status    Show the firewall and no-internet state (default)
  state     The same as key=value lines, for GameBridge.app
EOF
}

ACTION="status"
while [ $# -gt 0 ]; do
  case "$1" in
    allow|ask|offline|online|test|status|state) ACTION="$1"; shift ;;
    --name) APP_NAME="${2:?}"; shift 2 ;;
    --dir)  APP_DIR="${2:?}"; shift 2 ;;
    -h|--help) usage; exit 0 ;;
    *) die "Unknown argument: $1 (see --help)" ;;
  esac
done

SFW=/usr/libexec/ApplicationFirewall/socketfilterfw
fw_on() { "$SFW" --getglobalstate 2>/dev/null | grep -q "enabled\|State = 1"; }
group_exists() { dscl . -read "/Groups/$OFFLINE_GROUP" >/dev/null 2>&1; }

group_id() { dscl . -read "/Groups/$OFFLINE_GROUP" PrimaryGroupID 2>/dev/null | awk '{print $2}'; }

# Firewall entries that cover this app, as "Allow<TAB>path" or "Block<TAB>path": its
# wine-preloader, or a per-launch copy that was allowed from macOS's own dialog.
# (socketfilterfw --getappblocked says "permitted" for programs without a rule too.)
incoming_rules() {
  local path kind
  "$SFW" --listapps 2>/dev/null |
    sed -nE -e '/^[0-9]+ : /{s/^[0-9]+ : (.*[^ ]) *$/\1/;h;}' -e '/^ +\((Allow|Block)/{s/^ +\((Allow|Block).*/\1/;G;s/\n/	/;p;}' |
    while IFS=$'\t' read -r kind path; do
      case "$path" in *wine-preloader|*/winetemp-*) ;; *) continue ;; esac
      if [ "$path" = "$PRELOADER" ] || cmp -s "$path" "$PRELOADER"; then printf '%s\t%s\n' "$kind" "$path"; fi
    done
}

# off (firewall off) | allowed | session (allowed in macOS's dialog, which only lasts
# while that copy of the game is open) | blocked | ask
incoming_state() {
  local rules
  fw_on || { echo off; return; }
  rules="$(incoming_rules)"
  if grep -q '^Block' <<<"$rules"; then echo blocked
  elif grep -q '^Allow.*/wine-preloader$' <<<"$rules"; then echo allowed
  elif [ -n "$rules" ]; then echo session
  else echo ask; fi
}

boot_id() { /usr/sbin/sysctl -n kern.bootsessionuuid; }
note_rules() { mkdir -p "${RULES_NOTE%/*}" && printf '%s %s\n' "$1" "$(boot_id)" >"$RULES_NOTE"; }
# loaded | none | unknown (used before this note existed, and not restarted since)
rules_state() {
  local state="" boot=""
  if [ ! -f "$RULES_NOTE" ]; then
    group_exists || { echo none; return; }
    note_rules unknown
  fi
  read -r state boot <"$RULES_NOTE" || true
  if [ "$boot" = "$(boot_id)" ]; then echo "$state"; else echo none; fi
}

# Groups of the app's Wine processes, one per line.
running_groups() {
  pgrep -f "$(re_escape "$APP_CONTENTS")/SharedSupport/wine/" | while read -r pid; do ps -o gid= -p "$pid"; done | tr -d ' ' | sort -u || true
}
# no | online | offline: what the open game has right now, whatever is chosen for the next launch
running_state() {
  local gids; gids="$(running_groups)"
  if [ -z "$gids" ]; then echo no
  elif [ "$gids" = "$(group_id)" ] && [ "$(rules_state)" != none ]; then echo offline
  else echo online; fi
}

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
  want="$(group_id)"
  for i in $(seq 60); do
    gids="$(running_groups)"
    if [ -n "$gids" ]; then
      [ -n "$want" ] && [ "$gids" = "$want" ] && return 0
      wineserver_kill
      pkill -f "$(re_escape "$APP_CONTENTS")/MacOS/" 2>/dev/null || true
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
: >"\$RULES.loaded"
pfctl -s info 2>/dev/null | grep -q 'Status: Enabled' || pfctl -q -e 2>/dev/null || true
EOF
}

case "$ACTION" in

status)
  if fw_on; then
    echo "macOS firewall (incoming): on"
    if [ -n "${APP_NAME:-}" ]; then
      set_app_paths
      require_app
      PRELOADER="$APP_CONTENTS/SharedSupport/wine/bin/wine-preloader"
      case "$(incoming_state)" in
        allowed) echo "Rule for this game:        allowed (tools/firewall.sh ask removes it)" ;;
        session) echo "Rule for this game:        allowed for now, from macOS's prompt ('allow' makes it permanent)" ;;
        blocked) echo "Rule for this game:        blocked ('allow' changes it)" ;;
        *)       echo "Rule for this game:        none, macOS will ask ('allow' adds one)" ;;
      esac
    fi
  else
    echo "macOS firewall (incoming): off (games will not be asked)"
  fi
  if group_exists; then
    echo "No-internet group:         $OFFLINE_GROUP exists"
  else
    echo "No-internet group:         not created yet (first 'offline' run creates it)"
  fi
  case "$(rules_state)" in
    loaded) echo "Block rules:               loaded until a restart or 'tools/firewall.sh online'" ;;
    none)   echo "Block rules:               not loaded" ;;
    *)      echo "Block rules:               unknown until a restart, 'test' or 'online'" ;;
  esac
  exit 0
  ;;

state)
  set_app_paths
  require_app
  PRELOADER="$APP_CONTENTS/SharedSupport/wine/bin/wine-preloader"
  echo "incoming=$(incoming_state)"
  echo "rules=$(rules_state)"
  echo "running=$(running_state)"
  G="$(group_id)"
  if [ -n "$G" ] && ps -axo gid= | tr -d ' ' | grep -qx "$G"; then echo "blocked_open=yes"; else echo "blocked_open=no"; fi
  ;;

ask)
  set_app_paths
  require_app
  PRELOADER="$APP_CONTENTS/SharedSupport/wine/bin/wine-preloader"
  CMD=""
  while IFS=$'\t' read -r _ path; do
    [ -n "$path" ] && CMD="$CMD$SFW --remove $(printf '%q' "$path"); "
  done <<EOF
$(incoming_rules)
EOF
  if [ -z "$CMD" ]; then ok "There is no rule to remove."; exit 0; fi
  WORK="$(mktemp -d "${TMPDIR:-/tmp}/gw.XXXXXX")"
  trap 'rm -rf "$WORK"' EXIT
  printf '%s\n' "$CMD" >"$WORK/root.sh"
  info "macOS will ask for your administrator password to remove the rule."
  run_privileged "$WORK/root.sh" >/dev/null 2>&1 || true
  [ -z "$(incoming_rules)" ] || die "Cancelled or failed; the rule is still there."
  ok "Rule removed: macOS will ask when a game wants to accept connections."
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
  # sudo starts with a clean environment; keep the FPS counter's setting only.
  HUD_ENV="$(env | grep -E '^GB_HUD=0$' | tr '\n' ' ' || true)"
  {
    echo "set -e"
    echo "RULES='$WORK/rules'"
    emit_setup
    printf 'sudo -H -u %q -g %q /usr/bin/env '"$HUD_ENV"'/usr/bin/nohup %q >/dev/null 2>&1 </dev/null &\n' "$USER" "$OFFLINE_GROUP" "$BIN"
    echo "echo GB_OFFLINE_OK"
  } >"$WORK/root.sh"
  info "macOS will ask for your administrator password to block the game's internet."
  OUT="$(run_privileged "$WORK/root.sh" 2>/dev/null || true)"
  [ -f "$WORK/rules.loaded" ] && note_rules loaded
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
  [ -f "$WORK/rules.loaded" ] && note_rules loaded
  mac_online() { /usr/bin/curl -sm 6 https://captive.apple.com >/dev/null 2>&1; }
  if ! mac_online && ! mac_online; then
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
    *GB_ONLINE_OK*) note_rules none; ok "No-internet rules removed; everything launches normally again." ;;
    *)              die "Cancelled or failed; the rules (if any) are still loaded." ;;
  esac
  ;;

esac
