#!/bin/bash
# usage: open-simulator-gui.sh [<udid>]
# With a UDID, Simulator.app also opens that exact device's window: activating the app alone shows
# whichever windows it last had, so a second booted device can stay windowless and fail the viewer check.
set -euo pipefail

udid="${1:-}"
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

device_name() {
  xcrun simctl list devices --json | node -e '
const devices = Object.values(JSON.parse(require("fs").readFileSync(0, "utf8")).devices).flat();
const device = devices.find((d) => d.udid === process.argv[1]);
if (!device) process.exit(1);
process.stdout.write(device.name);' "$1"
}

# File > Open Simulator > <device name> opens or raises that device's window whether or not the app
# was already running; `open --args -CurrentDeviceUDID` only takes effect at launch.
open_device_window() {
  local name attempt
  name="$(device_name "$1")" || { printf 'no simulator with UDID %s\n' "$1" >&2; return 1; }
  for attempt in $(seq 1 30); do
    if osascript - "$name" >/dev/null 2>&1 <<'APPLESCRIPT'
on run argv
  tell application "System Events" to tell process "Simulator"
    click menu item (item 1 of argv) of menu 1 of menu item "Open Simulator" of menu 1 of menu bar item "File" of menu bar 1
  end tell
end run
APPLESCRIPT
    then
      return 0
    fi
    sleep 1
  done
  printf 'could not open the Simulator window for %s (%s)\n' "$name" "$1" >&2
  return 1
}

if open -a Simulator ${udid:+--args -CurrentDeviceUDID "$udid"} >/dev/null 2>&1; then
  [ -z "$udid" ] || open_device_window "$udid" || exit 1
  printf 'Simulator\n'
  exit 0
fi

printf 'no simulator GUI found (DeviceHub in /Volumes/Build/Applications, Xcode Contents/Applications, or Simulator)\n' >&2
exit 1
