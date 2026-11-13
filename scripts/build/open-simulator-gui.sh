#!/bin/bash
set -euo pipefail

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

if open -a Simulator >/dev/null 2>&1; then
  printf 'Simulator\n'
  exit 0
fi

printf 'no simulator GUI found (DeviceHub in /Volumes/Build/Applications, Xcode Contents/Applications, or Simulator)\n' >&2
exit 1
