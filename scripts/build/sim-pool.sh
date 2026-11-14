#!/bin/bash
# Simulator pool helpers for build-slot.sh. Sourced by it; not run directly.

valid_udid() {
  [[ "$1" =~ ^[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}$ ]]
}

choose_simulator() {
  local claimed="${1:-}" listing
  listing="$(xcrun simctl list devices available --json 2>/dev/null || true)"
  if [ -z "$listing" ]; then
    return 1
  fi
  printf '%s' "$listing" | BUILD_SLOT_CLAIMED_SIMS="$claimed" node -e '
const chunks = [];
process.stdin.on("data", (chunk) => chunks.push(chunk));
process.stdin.on("end", () => {
  const claimed = new Set((process.env.BUILD_SLOT_CLAIMED_SIMS || "").split(/\s+/).filter(Boolean));
  const devices = Object.values(JSON.parse(Buffer.concat(chunks).toString("utf8")).devices || {}).flat();
  const pick = devices.find((device) => device
    && device.udid
    && device.state !== "Booted"
    && (String(device.deviceTypeIdentifier || "").includes("iPhone")
      || String(device.name || "").startsWith("iPhone"))
    && !claimed.has(device.udid));
  if (pick) process.stdout.write(pick.udid);
});
'
}

simulator_xcodebuild_pid() {
  ps -ww -axo pid=,command= 2>/dev/null | awk -v u="$1" '
    $0 ~ /(^|[[:space:]\/])xcodebuild([[:space:]]|$)/ && index($0, u) { print $1; exit }'
}

release_simulator() {
  local udid="$1" slot="$2" pid="" other owner rc out
  [ -n "$udid" ] || return 0
  pid="$(simulator_xcodebuild_pid "$udid" || true)"
  if [ -z "$pid" ]; then
    for other in "$STATE_DIR"/slot-*/simulator; do
      [ -f "$other" ] || continue
      owner="$(basename "$(dirname "$other")")"; owner="${owner#slot-}"
      [ "$owner" = "$slot" ] && continue
      [ "$(cat "$other")" = "$udid" ] || continue
      slot_is_live "$owner" || continue
      pid="$(slot_field "$owner" owner)"
      break
    done
  fi
  if [ -n "$pid" ]; then
    echo "build-slot: kept $udid booted: in use by $pid" >&2
    return 0
  fi
  rc=0
  out="$(bash "$SCRIPT_DIR/sim-guard.sh" shutdown "$udid" 2>&1)" || rc=$?
  case "$rc" in
    0) echo "build-slot: shutdown $udid" >&2 ;;
    7) ;;
    *) echo "build-slot: failed to shut down $udid (sim-guard exit $rc): $out" >&2 ;;
  esac
  return 0
}
