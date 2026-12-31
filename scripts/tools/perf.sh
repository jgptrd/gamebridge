#!/bin/bash
# Live CPU and RAM usage of a wrapper's processes (the game, wineserver, etc.),
# one summary line per interval. Ctrl+C to stop. Complements the in-game Metal
# HUD (tools/hud.sh), which shows FPS, frame time and GPU use.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=../lib/common.sh
. "$ROOT/lib/common.sh"

usage() {
  cat <<EOF
Usage: tools/perf.sh --name NAME [--dir DIR] [--interval SECONDS] [--once] [--log FILE]

  --interval N   Seconds between samples (default 2)
  --once         Print one sample (with a per-process table) and exit
  --log FILE     Also append the summary lines to FILE
EOF
}

INTERVAL=2
ONCE=0
LOG=""
while [ $# -gt 0 ]; do
  case "$1" in
    --name)     APP_NAME="${2:?}"; shift 2 ;;
    --dir)      APP_DIR="${2:?}"; shift 2 ;;
    --interval) INTERVAL="${2:?}"; shift 2 ;;
    --once)     ONCE=1; shift ;;
    --log)      LOG="${2:?}"; shift 2 ;;
    -h|--help)  usage; exit 0 ;;
    *) die "Unknown argument: $1 (see --help)" ;;
  esac
done

set_app_paths
require_app

# Wine starts the game's processes from a winetemp-* folder, reparented to
# launchd, so the app path alone misses them. Take: processes with the app's
# path (launcher, wineserver), winetemp processes running something under this
# app's C:\Games\<name>, and - when no other wrapper is running - the rest of
# the winetemp Wine services (services.exe, explorer.exe, ...).
app_pids() {
  local path name
  path="$(re_escape "$APP_PATH")"; name="$(re_escape "$APP_NAME")"
  {
    pgrep -f "$path" 2>/dev/null
    pgrep -f "winetemp-.*Games.$name" 2>/dev/null
    local ours others
    ours="$(pgrep -f "$path.*wineserver|wineserver.*$path" 2>/dev/null | wc -l | tr -d ' ')"
    others="$(pgrep -f "SharedSupport/wine/.*wineserver" 2>/dev/null | wc -l | tr -d ' ')"
    if [ "$ours" -gt 0 ] && [ "$ours" = "$others" ]; then
      pgrep -f '/winetemp-' 2>/dev/null
    fi
  } | sort -un
}

sample() {
  local pids line total_cpu=0 total_rss=0 count=0
  pids="$(app_pids)"
  if [ -z "$pids" ]; then
    printf '%s  (not running)\n' "$(date +%H:%M:%S)"
    return 0
  fi
  while IFS= read -r line; do
    [ -n "$line" ] || continue
    count=$((count + 1))
    total_cpu=$(awk -v t="$total_cpu" -v c="$(echo "$line" | awk '{print $2}')" 'BEGIN { printf "%.1f", t + c }')
    total_rss=$(($(echo "$line" | awk '{print $3}') + total_rss))
    [ "$ONCE" = 1 ] && printf '    %6s  %5.1f%%  %6.0f MB  %s\n' \
      "$(echo "$line" | awk '{print $1}')" \
      "$(echo "$line" | awk '{print $2}')" \
      "$(echo "$line" | awk '{print $3 / 1024}')" \
      "$(echo "$line" | awk '{ $1=""; $2=""; $3=""; sub(/^ +/, ""); n=split($0, p, "/"); print p[n] }')"
  done < <(ps -o pid=,pcpu=,rss=,command= -p $(echo "$pids" | tr '\n' ',' | sed 's/,$//') 2>/dev/null || true)
  OUT="$(printf '%s  CPU %6s%%  RAM %5d MB  (%d processes)' \
    "$(date +%H:%M:%S)" "$total_cpu" "$((total_rss / 1024))" "$count")"
  echo "$OUT"
  [ -n "$LOG" ] && echo "$OUT" >>"$LOG"
  return 0
}

echo "$APP_PATH"
if [ "$ONCE" = 1 ]; then
  echo "   PID      CPU        RAM  process"
  sample
  exit 0
fi

note "One line every ${INTERVAL}s; Ctrl+C to stop. CPU% is the sum over all cores."
while :; do
  sample
  sleep "$INTERVAL"
done
