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
