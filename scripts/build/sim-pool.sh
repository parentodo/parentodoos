#!/bin/bash
# Simulator pool helpers for build-slot.sh. Sourced by it; not run directly.

valid_udid() {
  [[ "$1" =~ ^[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}$ ]]
}

choose_simulator() {
  local claimed="${1:-}" listing busy
  # A kept-booted device may be in use by a unit run that holds no slot; its live xcodebuild claims it too.
  busy="$(xcodebuild_processes | grep -Eo 'id=[0-9A-Fa-f-]{36}' | cut -c4- | tr '\n' ' ' || true)"
  listing="$(xcrun simctl list devices available --json 2>/dev/null || true)"
  if [ -z "$listing" ]; then
    return 1
  fi
  printf '%s' "$listing" | BUILD_SLOT_CLAIMED_SIMS="$claimed $busy" BUILD_SLOT_DEVICE_TYPE="${BUILD_SLOT_DEVICE_TYPE:-}" node -e '
const chunks = [];
process.stdin.on("data", (chunk) => chunks.push(chunk));
process.stdin.on("end", () => {
  const claimed = new Set((process.env.BUILD_SLOT_CLAIMED_SIMS || "").split(/\s+/).filter(Boolean));
  const devices = Object.values(JSON.parse(Buffer.concat(chunks).toString("utf8")).devices || {}).flat();
  devices.sort((a, b) => (b.state === "Booted") - (a.state === "Booted"));
  const pick = devices.find((device) => device
    && device.udid
    && (String(device.deviceTypeIdentifier || "").includes("iPhone")
      || String(device.name || "").startsWith("iPhone"))
    && (!process.env.BUILD_SLOT_DEVICE_TYPE
      || String(device.deviceTypeIdentifier || "").endsWith(`.${process.env.BUILD_SLOT_DEVICE_TYPE}`))
    && !claimed.has(device.udid));
  if (pick) process.stdout.write(pick.udid);
});
'
}

# "pid args" of every live process whose executable is xcodebuild, except this shell's own ancestors. A command line
# that merely mentions xcodebuild (the shell that runs "build-slot.sh run -- xcodebuild ... id=<U>", or build-slot
# itself) is not an xcodebuild, so a run never waits for itself.
xcodebuild_processes() {
  self="${BASHPID:-$$}" awk 'BEGIN { self = ENVIRON["self"] }
    NR == FNR {
      parent[$1] = $2
      comm = $0; sub(/^[[:space:]]*[0-9]+[[:space:]]+[0-9]+[[:space:]]+/, "", comm); sub(/.*\//, "", comm)
      if (comm == "xcodebuild") xcb[$1] = 1
      next
    }
    !ancestors_done { for (p = self; p != "" && p > 1 && !(p in seen); p = parent[p]) seen[p] = 1; ancestors_done = 1 }
    ($1 in xcb) && !($1 in seen) { print }' \
    <(ps -ww -axo pid=,ppid=,comm= 2>/dev/null || true) <(ps -ww -axo pid=,args= 2>/dev/null || true)
}

simulator_xcodebuild_pid() {
  xcodebuild_processes | u="$1" awk 'BEGIN { u = ENVIRON["u"] } index($0, u) && !found { print $1; found = 1 }'
}

# Releasing a slot never shuts its simulator down: the user keeps simulators booted, because a reboot per run costs
# a ~90 s boot and icon-cache storm on the Intel build Macs. sim-guard.sh MAX_BOOTED still bounds how many boot.
release_simulator() {
  [ -n "$1" ] || return 0
  echo "build-slot: kept $1 booted" >&2
}
