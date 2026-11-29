#!/bin/bash
# usage: open-simulator-gui.sh [<udid>]
# With a UDID, Simulator.app also opens that exact device's window: activating the app alone shows
# whichever windows it last had, so a second booted device can stay windowless and fail the viewer check.
set -euo pipefail

udid="${1:-}"
# Opening Simulator with a UDID boots that device, so on the M4 a UDID must be the iPhone Duo (lib/m4-simulator.sh).
source "$(cd "$(dirname "$0")" && pwd)/lib/m4-simulator.sh"
[ -z "$udid" ] || udid="$(m4_simulator open-simulator-gui "$udid" "pass {udid} (the iPhone Duo) as the UDID")" || exit 2
BUILD_GUI="/Volumes/Build/Applications/DeviceHub.app"
XCODE_GUI="$(xcode-select -p 2>/dev/null || true)/../Applications/DeviceHub.app"

for candidate in "${PARENTODO_SIMULATOR_GUI:-}" "$BUILD_GUI" "$XCODE_GUI"; do
  [ -n "$candidate" ] || continue
  [ -d "$candidate" ] || continue
  if open "$candidate" >/dev/null 2>&1; then
    printf '%s\n' "$candidate"
    exit 0
  fi
done

# Prints "<device name><TAB><runtime>", the runtime as Simulator titles it ("iOS 26.5").
device_entry() {
  xcrun simctl list devices --json | node -e '
const runtimes = JSON.parse(require("fs").readFileSync(0, "utf8")).devices;
for (const [runtime, devices] of Object.entries(runtimes)) {
  const device = devices.find((d) => d.udid === process.argv[1]);
  const match = runtime.match(/SimRuntime\.([A-Za-z]+)-([\d-]+)$/);
  if (!device || !match) continue;
  process.stdout.write(`${device.name}\t${match[1]} ${match[2].replace(/-/g, ".")}`);
  process.exit(0);
}
process.exit(1);' "$1"
}

# `simulator_menu list` prints the titles in File > Open Simulator; `simulator_menu click <title>...` clicks
# that path in it. Each call is cut off after MENU_CALL_SECONDS so a stuck System Events cannot hang the caller.
# A loaded machine can start osascript late, so the default is wide; a stuck call costs at most this much.
MENU_CALL_SECONDS="${PARENTODO_SIMULATOR_MENU_CALL_SECONDS:-300}"
# Digits with at least one that is not 0: "00" is alarm 0 too.
if [[ ! "$MENU_CALL_SECONDS" =~ ^[0-9]*[1-9][0-9]*$ ]]; then
  printf 'PARENTODO_SIMULATOR_MENU_CALL_SECONDS=%s is not a whole number of seconds above 0, and 0 would turn the System Events guard off. Fix: unset it (default 300) or set a number such as 300.\n' "$MENU_CALL_SECONDS" >&2
  exit 1
fi
simulator_menu() {
  perl -e 'alarm shift; exec @ARGV' "$MENU_CALL_SECONDS" osascript - "$@" 2>/dev/null <<'APPLESCRIPT'
on run argv
  tell application "System Events" to tell process "Simulator"
    set m to menu 1 of menu item "Open Simulator" of menu 1 of menu bar item "File" of menu bar 1
    if item 1 of argv is "list" then
      set AppleScript's text item delimiters to linefeed
      return (name of menu items of m) as text
    end if
    repeat with i from 2 to (count of argv) - 1
      set m to menu 1 of menu item (item i of argv) of m
    end repeat
    click menu item (item -1 of argv) of m
  end tell
end run
APPLESCRIPT
}

# File > Open Simulator > <device name> opens or raises that device's window whether or not the app
# was already running; `open --args -CurrentDeviceUDID` only takes effect at launch. With devices in more
# than one runtime the menu nests them under a submenu per runtime, so the device is under its runtime there.
# With the defaults, the 600s window plus one last list and click (2 x 300s MENU_CALL_SECONDS) stays inside the
# 1500s that ui-test-simulator.js prepare gives this script; larger values can break that bound.
open_device_window() {
  local entry name runtime titles deadline
  entry="$(device_entry "$1")" || { printf 'no simulator with UDID %s\n' "$1" >&2; return 1; }
  name="${entry%%$'\t'*}"
  runtime="${entry#*$'\t'}"
  deadline=$((SECONDS + ${PARENTODO_SIMULATOR_WINDOW_SECONDS:-600}))
  while :; do
    titles="$(simulator_menu list || true)"
    if grep -qxF -- "$name" <<<"$titles"; then
      simulator_menu click "$name" >/dev/null && return 0
    elif grep -qxF -- "$runtime" <<<"$titles"; then
      simulator_menu click "$runtime" "$name" >/dev/null && return 0
    fi
    [ "$SECONDS" -lt "$deadline" ] || break
    sleep 1
  done
  printf 'could not open the Simulator window for %s (%s) [%s]; File > Open Simulator offered: %s\n' \
    "$name" "$runtime" "$1" "$(paste -sd ',' - <<<"${titles:-nothing}" | sed 's/,/, /g')" >&2
  return 1
}

if open -a Simulator ${udid:+--args -CurrentDeviceUDID "$udid"} >/dev/null 2>&1; then
  [ -z "$udid" ] || open_device_window "$udid" || exit 1
  printf 'Simulator\n'
  exit 0
fi

printf 'no simulator GUI found (DeviceHub in /Volumes/Build/Applications, Xcode Contents/Applications, or Simulator)\n' >&2
exit 1
