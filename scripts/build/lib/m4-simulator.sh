# Sourced by every shell script that picks, boots or targets a simulator (bash or zsh). The rule and its Fix lines live in
# lib/m4-simulator.js; this file holds the M4's name and the shell entry points. The M4 is named by its LocalHostName
# (hc machine jasons-macbook-air; imac is Jasons-MacBook-Pro and opti Jasons-Mac-Pro, both unrestricted). Tests stub scutil.
M4_LOCAL_HOSTNAME=Jasons-MacBook-Air
M4_SIMULATOR_JS="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" && pwd)/m4-simulator.js"

machine_is_m4() { [ "$(scutil --get LocalHostName 2>/dev/null || true)" = "$M4_LOCAL_HOSTNAME" ]; }

# m4_simulator <label> [udid] [how]: print the simulator UDID to use. Off the M4 it prints the UDID as given (maybe empty).
# On the M4 an empty UDID becomes the one available iPhone Duo, and any other device is refused with exit 2 and a Fix line.
# how is the Fix's instruction in the caller's terms, {udid} standing for the Duo (default: set PARENTODO_SIMULATOR_ID).
m4_simulator() {
  if ! machine_is_m4; then
    printf '%s\n' "${2:-}"
    return 0
  fi
  node "$M4_SIMULATOR_JS" simulator "$1" "${2:-}" "${3:-}"
}

# m4_destination <label> <xcodebuild destination> [how]: on the M4, refuse (exit 2) a destination that is not generic and
# does not name the iPhone Duo by id. Off the M4 it does nothing.
m4_destination() {
  machine_is_m4 || return 0
  node "$M4_SIMULATOR_JS" destination "$1" "$2" "${3:-}" >/dev/null
}
