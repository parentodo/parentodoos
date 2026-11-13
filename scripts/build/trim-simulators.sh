#!/bin/bash
# Erase simulators that no build is using so their device filesystem stops growing.
# Dry-run by default; --force erases. Booted devices and devices leased by a live
# build slot are never erased, and neither is a device whose data changed inside
# the idle window (default 6h).
#
# Usage:
#   ./scripts/build/trim-simulators.sh                  # dry run: what would be erased
#   ./scripts/build/trim-simulators.sh --force           # erase the selected devices
#   ./scripts/build/trim-simulators.sh --idle 2 --force  # tighten the idle window
#   ./scripts/build/trim-simulators.sh --delete-unavailable --force

set -euo pipefail

STATE_DIR="${PARENTODO_BUILD_SLOT_STATE_DIR:-/tmp/parentodo-build-slots}"
DEVICES_DIR="${PARENTODO_SIM_DEVICES_DIR:-$HOME/Library/Developer/CoreSimulator/Devices}"
LOG_PREFIX="[trim-sims]"

FORCE=false
DELETE_UNAVAILABLE=false
IDLE_HOURS=6

while [[ $# -gt 0 ]]; do
  case "$1" in
    --force) FORCE=true; shift ;;
    --delete-unavailable) DELETE_UNAVAILABLE=true; shift ;;
    --idle)
      [[ -n "${2:-}" && "$2" =~ ^[0-9]+$ ]] || { echo "$LOG_PREFIX ERROR: --idle needs whole hours" >&2; exit 1; }
      IDLE_HOURS="$2"; shift 2 ;;
    -h|--help)
      echo "Usage: $0 [--force] [--idle N] [--delete-unavailable]"
      echo "  --force                 Erase instead of listing"
      echo "  --idle N                Only devices idle for N hours or more (default: 6)"
      echo "  --delete-unavailable    Also delete devices whose runtime is gone"
      exit 0 ;;
    *) echo "$LOG_PREFIX ERROR: Unknown option '$1'" >&2; exit 1 ;;
  esac
done

log() { echo "$LOG_PREFIX $1"; }

df_free_kb() { df -k /System/Volumes/Data 2>/dev/null | awk 'NR == 2 { print $4 }'; }

leased_udids() {
  local file
  for file in "$STATE_DIR"/slot-*/simulator; do
    if [ -f "$file" ]; then cat "$file"; fi
  done
  return 0
}

device_rows() {
  xcrun simctl list devices --json | node -e '
const chunks = [];
process.stdin.on("data", (chunk) => chunks.push(chunk));
process.stdin.on("end", () => {
  const devices = Object.values(JSON.parse(Buffer.concat(chunks).toString("utf8")).devices || {}).flat();
  for (const device of devices) {
    if (!device || !device.udid) continue;
    process.stdout.write([device.udid, device.name, device.state, device.isAvailable === false ? "unavailable" : "available"].join("\t") + "\n");
  }
});'
}

data_mtime() {
  stat -f '%m' "$DEVICES_DIR/$1/data" 2>/dev/null || echo 0
}

before_kb="$(df_free_kb)"
leased="$(leased_udids)"
cutoff=$(($(date +%s) - IDLE_HOURS * 3600))
selected=()

while IFS=$'\t' read -r udid name state availability; do
  [ -n "$udid" ] || continue
  if [ "$availability" = "unavailable" ]; then
    if [ "$DELETE_UNAVAILABLE" = true ]; then
      selected+=("$udid|$name|runtime gone")
    fi
    continue
  fi
  if [ "$state" = "Booted" ]; then
    log "keep  $name ($udid): booted"
    continue
  fi
  if printf '%s\n' "$leased" | grep -qx "$udid"; then
    log "keep  $name ($udid): leased by a live build"
    continue
  fi
  mtime="$(data_mtime "$udid")"
  if [ "$mtime" -gt "$cutoff" ]; then
    log "keep  $name ($udid): used within ${IDLE_HOURS}h"
    continue
  fi
  selected+=("$udid|$name|idle ${IDLE_HOURS}h+")
done < <(device_rows)

if [ ${#selected[@]} -eq 0 ]; then
  log "nothing to trim"
  exit 0
fi

for entry in "${selected[@]}"; do
  IFS='|' read -r udid name reason <<< "$entry"
  if [ "$FORCE" != true ]; then
    log "would erase $name ($udid): $reason"
    continue
  fi
  if [ "$reason" = "runtime gone" ]; then
    xcrun simctl delete "$udid" && log "deleted $name ($udid)"
  else
    xcrun simctl erase "$udid" && log "erased $name ($udid)"
  fi
done

if [ "$FORCE" = true ]; then
  sleep 2
  after_kb="$(df_free_kb)"
  log "free space $(($before_kb / 1024 / 1024)) GB -> $(($after_kb / 1024 / 1024)) GB"
else
  log "dry run: nothing erased (pass --force)"
fi
