#!/bin/bash
# Permission to control the Mac's fan. Changing the fan needs administrator rights, so
# this installs a small service once; GameBridge.app then uses it without asking again.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=../lib/common.sh
. "$ROOT/lib/common.sh"

LABEL="com.jgptrd.gamebridge.fan"
SERVICE="/Library/PrivilegedHelperTools/$LABEL"
PLIST="/Library/LaunchDaemons/$LABEL.plist"
SOCKET="/var/run/$LABEL.sock"

usage() {
  cat <<EOT
Usage: tools/fan.sh [status|allow|remove]

  status   Show whether GameBridge may control the fan (default)
  allow    Install the fan service (asks for your password, once)
  remove   Uninstall it; macOS controls the fan again (asks for your password)

The service only runs while GameBridge.app is using the fan, accepts only speeds
within the hardware's own range and can only be used by the user who installs it.
EOT
}

ACTION="status"
while [ $# -gt 0 ]; do
  case "$1" in
    status|allow|remove) ACTION="$1"; shift ;;
    -h|--help) usage; exit 0 ;;
    *) die "Unknown argument: $1 (see --help)" ;;
  esac
done

service_plist() {
  cat <<EOT
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key><string>$LABEL</string>
  <key>ProgramArguments</key><array><string>$SERVICE</string><string>serve</string></array>
  <key>KeepAlive</key><dict><key>SuccessfulExit</key><false/></dict>
  <key>ThrottleInterval</key><integer>1</integer>
  <key>ProcessType</key><string>Interactive</string>
  <key>Sockets</key>
  <dict>
    <key>fan</key>
    <dict>
      <key>SockPathName</key><string>$SOCKET</string>
      <key>SockPathOwner</key><integer>$(id -u)</integer>
      <key>SockPathMode</key><integer>384</integer>
    </dict>
  </dict>
</dict>
</plist>
EOT
}

as_admin() {
  /usr/bin/osascript -e 'on run argv' \
    -e 'do shell script "/bin/bash " & quoted form of (item 1 of argv) with prompt (item 2 of argv) with administrator privileges' \
    -e 'end run' "$1" "$2" >/dev/null 2>&1
}

case "$ACTION" in

status)
  if [ -x "$SERVICE" ] && [ -f "$PLIST" ]; then
    echo "Fan permission: given (service version $("$SERVICE" version 2>/dev/null || echo unknown))"
    [ -S "$SOCKET" ] || warn "The service is not loaded. Check System Settings > General > Login Items."
  else
    echo "Fan permission: not given (tools/fan.sh allow)"
  fi
  ;;

allow)
  # Inside the app the scripts are in Contents/Resources/scripts; in the repo, in dist/.
  HELPER="$ROOT/../../Helpers/gamebridge-fan"
  [ -x "$HELPER" ] || HELPER="$ROOT/../dist/GameBridge.app/Contents/Helpers/gamebridge-fan"
  [ -x "$HELPER" ] || die "The fan service was not found. Build the app first: app/build-app.sh"
  WORK="$(mktemp -d "${TMPDIR:-/tmp}/gw.XXXXXX")"
  trap 'rm -rf "$WORK"' EXIT
  service_plist >"$WORK/service.plist"
  {
    echo "set -e"
    echo "launchctl bootout system/$LABEL 2>/dev/null || true"
    echo "install -d -o root -g wheel -m 755 /Library/PrivilegedHelperTools"
    printf 'install -o root -g wheel -m 755 %q %q\n' "$HELPER" "$SERVICE"
    # The copy keeps the download mark of an app the user has already approved, and
    # launchd could refuse to start it for that.
    echo "xattr -d com.apple.quarantine $SERVICE 2>/dev/null || true"
    printf 'install -o root -g wheel -m 644 %q %q\n' "$WORK/service.plist" "$PLIST"
    echo "launchctl enable system/$LABEL"
    # Right after a bootout launchd can need a moment.
    echo "for i in 1 2 3 4 5; do launchctl bootstrap system $PLIST && exit 0; sleep 1; done; exit 1"
  } >"$WORK/root.sh"
  info "macOS will ask for your administrator password, only this time."
  as_admin "$WORK/root.sh" "GameBridge wants to control the fan. You only need to allow it once." ||
    die "Cancelled or failed; macOS still controls the fan."
  ok "GameBridge can control the fan now, without asking again."
  ;;

remove)
  if [ ! -e "$SERVICE" ] && [ ! -e "$PLIST" ]; then ok "There is no fan permission to remove."; exit 0; fi
  WORK="$(mktemp -d "${TMPDIR:-/tmp}/gw.XXXXXX")"
  trap 'rm -rf "$WORK"' EXIT
  # On its way out the service gives the fan back; "release" covers one that had died.
  cat >"$WORK/root.sh" <<EOT
launchctl bootout system/$LABEL 2>/dev/null
for i in 1 2 3 4 5 6 7 8; do launchctl print system/$LABEL >/dev/null 2>&1 || break; sleep 1; done
[ -x "$SERVICE" ] && "$SERVICE" release
rm -f "$SERVICE" "$PLIST" "$SOCKET"
exit 0
EOT
  info "macOS will ask for your administrator password to remove the fan service."
  as_admin "$WORK/root.sh" "GameBridge wants to remove its permission to control the fan." || true
  [ ! -e "$SERVICE" ] || die "Cancelled or failed; the permission is still there."
  ok "Permission removed: macOS controls the fan."
  ;;

esac
