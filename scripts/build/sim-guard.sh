#!/bin/bash
# Simulator operating rules, enforced by refusing commands.
# Measured 2026-11-13: an idle booted simulator with no app costs 219% CPU
# (531% in the 90s icon-cache storm after boot); three lanes each booting one
# saturated the machine. Capture cost is small by comparison.
# Rules: docs/policies/operations/simulator-operating-rules.md
#
# Exit codes:
#   0 ok            2 usage              4 boot refused: MAX_BOOTED already booted
#   5 booted <90s   6 build running      7 device not booted
#   1 simctl failure
#
# Recording is not here: scripts/dev/record-proof.sh owns it, and only its
# manifest makes a clip evidence.
#
# Usage:
#   scripts/build/sim-guard.sh boot <name|udid>
#   scripts/build/sim-guard.sh prepare <udid>
#   scripts/build/sim-guard.sh capture <udid> <out.png>
#   scripts/build/sim-guard.sh shutdown <udid|--stale>
#   scripts/build/sim-guard.sh status

set -euo pipefail

SIMCTL_BIN="${SIMCTL_BIN:-xcrun simctl}"
source "$(cd "$(dirname "$0")" && pwd)/lib/m4-simulator.sh"
source "$(cd "$(dirname "$0")" && pwd)/lib/proc-start.sh"
STATE_DIR="${TMPDIR:-/tmp}/parentodo-sim-guard"
BOOT_DIR="$STATE_DIR/boots"
SLOT_STATE_DIR="${PARENTODO_BUILD_SLOT_STATE_DIR:-/tmp/parentodo-build-slots}"
# Owner order 2026-11-24: three simulators per Mac (the UDIDs in ~/.config/buildslot-sims). status prints the
# cap as max_booted= so preflight-doctor reads this one value.
MAX_BOOTED="${PARENTODO_MAX_BOOTED_SIMULATORS:-3}"
MIN_BOOT_AGE=90

log() { echo "[sim-guard] $*" >&2; }

usage() {
  sed -n '/^# Usage:/,/^$/p' "$0" | sed 's/^# \{0,1\}//' >&2
  exit 2
}

die() {
  local code="$1"
  shift
  log "$*"
  exit "$code"
}

simctl() { $SIMCTL_BIN "$@"; }

booted_count() {
  local listing
  listing="$(simctl list devices 2>/dev/null)" || return 1
  printf '%s\n' "$listing" | grep -c '(Booted)' || true
}

booted_udids() {
  simctl list devices 2>/dev/null \
    | sed -n 's/^.*(\([0-9A-F-]\{36\}\)) (Booted).*$/\1/p'
}

stamp_path() { printf '%s/%s.stamp\n' "$BOOT_DIR" "$1"; }

stamp_field() {
  local file="$1" key="$2"
  [ -f "$file" ] || return 0
  sed -n "s/^$key=//p" "$file" | head -1
}

# owner_start_utc is the owner's proc_start; owner_start, in this shell's own locale and zone, is kept for older copies.
write_stamp() {
  local pid="$PPID"
  mkdir -p "$BOOT_DIR"
  printf 'booted_at=%s\nowner_pid=%s\nowner_start=%s\nowner_start_utc=%s\n' "$(date +%s)" "$pid" "$(proc_start_local "$pid")" "$(proc_start "$pid")" > "$(stamp_path "$1")"
}

stamp_age() {
  local at
  at="$(stamp_field "$(stamp_path "$1")" booted_at)"
  case "$at" in '' | *[!0-9]*) return 0 ;; esac
  echo $(($(date +%s) - at))
}

stamp_owned() {
  local pid start start_utc
  pid="$(stamp_field "$(stamp_path "$1")" owner_pid)"
  case "$pid" in '' | *[!0-9]*) return 1 ;; esac
  start="$(stamp_field "$(stamp_path "$1")" owner_start)"
  start_utc="$(stamp_field "$(stamp_path "$1")" owner_start_utc)"
  # A recycled pid keeps the number but not the start time; no incarnation, no ownership.
  [ -n "$start$start_utc" ] || return 1
  kill -0 "$pid" 2>/dev/null || return 1
  # An unreadable start keeps the owner: the sweep then leaves a simulator booted rather than shut one a build uses.
  proc_same_start "$pid" "$start_utc" "$start"
}

resolve_udid() {
  local target="$1"
  case "$target" in
    [0-9A-Fa-f]*-[0-9A-Fa-f]*-*) printf '%s\n' "$target"; return 0 ;;
  esac
  simctl list devices 2>/dev/null | awk -v name="$target" '
    index($0, name " (") && /\(Booted\)/ {
      rest = substr($0, index($0, name " (") + length(name) + 2)
      sub(/\).*$/, "", rest)
      print rest
      exit
    }' || true
}

is_booted() {
  local udids
  udids="$(booted_udids)"
  [[ $'\n'"$udids"$'\n' == *$'\n'"$1"$'\n'* ]]
}

held_by() {
  local udid="$1" file
  for file in "$SLOT_STATE_DIR"/slot-*/simulator; do
    [ -f "$file" ] || continue
    if [ "$(cat "$file")" = "$udid" ]; then
      basename "$(dirname "$file")"
      return 0
    fi
  done
  return 1
}

build_running() {
  pgrep -f 'xcodebuild' >/dev/null 2>&1
}

guard_use() {
  local udid="$1" age
  is_booted "$udid" || die 7 "device $udid is not booted"
  age="$(stamp_age "$udid")"
  if [ -n "$age" ] && [ "$age" -lt "$MIN_BOOT_AGE" ]; then
    die 5 "device $udid booted ${age}s ago; wait $((MIN_BOOT_AGE - age))s for the icon-cache storm to end"
  fi
  if build_running; then
    die 6 "a build is running; capture after it finishes"
  fi
}

cmd_boot() {
  local target="${1:-}" count udid
  [ -n "$target" ] || usage
  m4_simulator sim-guard "$target" "name {udid} (the iPhone Duo) in place of $target" >/dev/null || exit 2
  udid="$(resolve_udid "$target")"
  # local-build boots on every run; re-booting a live device is a no-op. Never re-stamp over a live
  # owner, or a second boot would strip the protection that keeps the sweep off a running build.
  if [ -n "$udid" ] && is_booted "$udid"; then
    if ! stamp_owned "$udid"; then
      write_stamp "$udid"
    fi
    log "$target already booted ($udid)"
    return 0
  fi
  count="$(booted_count)" || die 1 "cannot list simulators"
  if [ "$count" -ge "$MAX_BOOTED" ]; then
    die 4 "refusing to boot $target: $count simulators already booted. Run: scripts/build/sim-guard.sh shutdown --stale"
  fi
  simctl boot "$target" || die 1 "simctl boot failed for $target"
  udid="$(resolve_udid "$target")"
  write_stamp "${udid:-$target}"
  log "booted $target (${udid:-unknown})"
}

cmd_prepare() {
  local udid="${1:-}" service
  [[ "$udid" =~ ^[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}$ ]] || usage
  # Reuse the device and its OS data; test runners reset only Auth/Firestore/Keychain.
  cmd_boot "$udid"
  simctl bootstatus "$udid" -b || die 1 "boot did not complete for $udid"
  for service in com.apple.PosterBoard com.apple.chronod; do
    simctl spawn "$udid" launchctl disable "system/$service" \
      || die 1 "cannot disable $service on $udid"
    # disable prevents the next launch; bootout also stops a currently loaded job.
    if simctl spawn "$udid" launchctl print "system/$service" >/dev/null 2>&1; then
      simctl spawn "$udid" launchctl bootout "system/$service" \
        || die 1 "cannot unload $service on $udid"
    fi
    log "disabled $service on $udid"
  done
}

cmd_capture() {
  local udid="${1:-}" out="${2:-}"
  [ -n "$udid" ] && [ -n "$out" ] || usage
  m4_simulator sim-guard "$udid" "name {udid} (the iPhone Duo) in place of $udid" >/dev/null || exit 2
  guard_use "$udid"
  simctl io "$udid" screenshot "$out"
}

cmd_record() {
  die 2 "recording is owned by scripts/dev/record-proof.sh; run: scripts/dev/record-proof.sh start --slot <name> --label <text> --udid <udid>"
}

cmd_shutdown() {
  local target="${1:-}" udid shut=0 held
  [ -n "$target" ] || usage
  if [ "$target" = "--stale" ]; then
    if build_running; then
      die 6 "refusing to sweep while a build is running; stop the build first"
    fi
    while IFS= read -r udid; do
      [ -n "$udid" ] || continue
      held="$(held_by "$udid")" || held=""
      if [ -n "$held" ]; then
        log "keep $udid: held by $held"
        continue
      fi
      if stamp_owned "$udid"; then
        log "keep $udid: stamp owner is alive"
        continue
      fi
      simctl shutdown "$udid" || continue
      rm -f "$(stamp_path "$udid")"
      log "shutdown stale $udid"
      shut=$((shut + 1))
    done <<EOF
$(booted_udids)
EOF
    log "shutdown $shut stale simulator(s)"
    return 0
  fi
  is_booted "$target" || die 7 "device $target is not booted"
  simctl shutdown "$target"
  rm -f "$(stamp_path "$target")"
  log "shutdown $target"
}

cmd_status() {
  local count line udid name age held stamp
  count="$(booted_count)" || die 1 "cannot list simulators"
  echo "booted=$count"
  echo "max_booted=$MAX_BOOTED"
  while IFS= read -r line; do
    [ -n "$line" ] || continue
    udid="$(printf '%s' "$line" | sed -n 's/^.*(\([0-9A-F-]\{36\}\)) (Booted).*$/\1/p')"
    name="$(printf '%s' "$line" | sed -n 's/^[[:space:]]*\(.*\) ([0-9A-F-]\{36\}) (Booted).*$/\1/p')"
    [ -n "$udid" ] || continue
    age="$(stamp_age "$udid")"
    stamp=no
    [ -f "$(stamp_path "$udid")" ] && stamp=yes
    if [ -z "$age" ]; then
      local pid
      pid="$(ps -eo pid=,command= 2>/dev/null | awk -v u="$udid" '/[l]aunchd_sim/ && index($0, u) { print $1; exit }' || true)"
      if [ -n "$pid" ]; then
        age="$(ps -o etime= -p "$pid" 2>/dev/null | tr -d ' ' | awk -F'[-:]' '
          NF == 4 { print $1 * 86400 + $2 * 3600 + $3 * 60 + $4; next }
          NF == 3 { print $1 * 3600 + $2 * 60 + $3; next }
          NF == 2 { print $1 * 60 + $2; next }
          NF == 1 { print $1 }')"
      fi
    fi
    held="-"
    held="$(held_by "$udid")" || held="-"
    echo "device=$udid name=${name:-unknown} age=${age:-unknown} stamp=$stamp held=$held"
  done <<EOF
$(simctl list devices 2>/dev/null | grep '(Booted)')
EOF
}

case "${1:-}" in
  boot) shift; cmd_boot "$@" ;;
  prepare) shift; cmd_prepare "$@" ;;
  capture) shift; cmd_capture "$@" ;;
  record) shift; cmd_record "$@" ;;
  shutdown) shift; cmd_shutdown "$@" ;;
  status) cmd_status ;;
  -h | --help) usage ;;
  *) usage ;;
esac
