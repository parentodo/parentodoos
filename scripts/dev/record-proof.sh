#!/bin/bash
# One recorder per simulator, bounded, with a manifest the orchestrator can read.
#
#   record-proof.sh start  --slot <name> --label <text> [--seconds <n>] [--udid <id>]
#   record-proof.sh stop   --slot <name>
#   record-proof.sh frames --slot <name> [--at 1,2,3]
#   record-proof.sh burst  --slot <name> [--count 20] [--interval 0.15]
#   record-proof.sh status
#   record-proof.sh reap
set -euo pipefail

source "$(cd "$(dirname "$0")" && pwd)/../build/lib/m4-simulator.sh"
ROOT="${PARENTODO_RECORD_ROOT:-/tmp/parentodo-record}"
mkdir -p "$ROOT"

log() { printf '[record] %s\n' "$*"; }
die() { printf '[record] ERROR: %s\n' "$*" >&2; exit 2; }

slug_dir() { printf '%s/%s' "$ROOT" "$1"; }
lock_path() { printf '%s/%s.lock' "$ROOT" "$1"; }

default_udid() {
  local booted
  booted=$(xcrun simctl list devices booted -j 2>/dev/null \
    | /usr/bin/python3 -c 'import json,sys
d=json.load(sys.stdin)["devices"]
for runtime in d.values():
    for device in runtime:
        print(device["udid"]); raise SystemExit' 2>/dev/null || true)
  [ -n "$booted" ] || die "no booted simulator; boot one or pass --udid"
  printf '%s' "$booted"
}

cmd_start() {
  local slot="" label="" seconds="0" udid=""
  while [ $# -gt 0 ]; do
    case "$1" in
      --slot) slot="$2"; shift 2 ;;
      --label) label="$2"; shift 2 ;;
      --seconds) seconds="$2"; shift 2 ;;
      --udid) udid="$2"; shift 2 ;;
      *) die "unknown option $1" ;;
    esac
  done
  [ -n "$slot" ] || die "start needs --slot"
  [ -n "$label" ] || die "start needs --label"
  # On the M4 only the iPhone Duo is recorded, named or not; elsewhere --udid, else the first booted simulator.
  udid="$(m4_simulator record-proof "$udid" "pass --udid {udid} (the iPhone Duo), or leave --udid out so the Duo is picked")" || exit 2
  udid="${udid:-$(default_udid)}"

  local lock dir pid
  lock=$(lock_path "$slot")
  if [ -f "$lock" ]; then
    pid=$(cat "$lock" 2>/dev/null || true)
    if [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null; then
      die "slot $slot is held by a live recorder (pid $pid, dir $(slug_dir "$slot"))"
    fi
    log "clearing stale lock for $slot (pid ${pid:-none} is gone)"
    rm -f "$lock"
  fi

  local udid_lock="$ROOT/$udid.lock"
  if [ -f "$udid_lock" ]; then
    pid=$(cat "$udid_lock" 2>/dev/null || true)
    if [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null; then
      die "simulator $udid already has a recorder (pid $pid); Resource busy means a live recorder, not stale state"
    fi
    rm -f "$udid_lock"
  fi

  dir=$(slug_dir "$slot")
  mkdir -p "$dir"
  local mov="$dir/recording.mov"
  rm -f "$mov"

  xcrun simctl terminate "$udid" com.2pac.parentodo.dev >/dev/null 2>&1 || true
  # The Duo exposes two screens (folded and unfolded), so recordVideo needs the primary one.
  xcrun simctl io "$udid" recordVideo --codec h264 --display=primary --force "$mov" > "$dir/recorder.log" 2>&1 &
  pid=$!
  printf '%s\n' "$pid" > "$lock"
  printf '%s\n' "$pid" > "$udid_lock"
  printf '%s\n' "$udid" > "$dir/udid"

  cat > "$dir/meta.json" <<EOF
{
  "slot": "$slot",
  "label": "$label",
  "udid": "$udid",
  "recorder_pid": $pid,
  "branch": "$(git -C "${PWD}" rev-parse --abbrev-ref HEAD 2>/dev/null || echo unknown)",
  "commit": "$(git -C "${PWD}" rev-parse HEAD 2>/dev/null || echo unknown)",
  "started_at": "$(date -u '+%Y-%m-%dT%H:%M:%SZ')",
  "bounded_seconds": $seconds
}
EOF

  if [ "$seconds" -gt 0 ]; then
    ( sleep "$seconds"; kill -INT "$pid" 2>/dev/null || true ) >/dev/null 2>&1 &
  fi
  log "recording $slot -> $mov (pid $pid, udid $udid)"
  printf '%s\n' "$dir"
}

cmd_stop() {
  local slot=""
  while [ $# -gt 0 ]; do
    case "$1" in
      --slot) slot="$2"; shift 2 ;;
      *) die "unknown option $1" ;;
    esac
  done
  [ -n "$slot" ] || die "stop needs --slot"

  local dir lock udid pid mov bytes
  dir=$(slug_dir "$slot")
  lock=$(lock_path "$slot")
  [ -d "$dir" ] || die "no recording directory for slot $slot"
  udid=$(cat "$dir/udid" 2>/dev/null || true)
  mov="$dir/recording.mov"
  pid=$(cat "$lock" 2>/dev/null || true)

  if [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null; then
    kill -INT "$pid" 2>/dev/null || true
    for _ in $(seq 1 150); do kill -0 "$pid" 2>/dev/null || break; sleep 1; done
    kill -9 "$pid" 2>/dev/null || true
  fi
  rm -f "$lock"
  [ -n "$udid" ] && rm -f "$ROOT/$udid.lock"

  sleep 1
  bytes=$(stat -f%z "$mov" 2>/dev/null || echo 0)
  local probe
  probe=$(/usr/bin/swift "$(dirname "$0")/record-proof-frame.swift" "$mov" probe 2>/dev/null || true)
  local duration
  duration=$(printf '%s' "$probe" | sed -n 's/.*duration=\([0-9.]*\).*/\1/p')
  if [ -z "$duration" ] || [ "${duration%%.*}" -lt 1 ]; then
    log "ERROR: $mov did not finalise (bytes=$bytes probe='${probe:-none}')"
    printf 'recording=%s bytes=%s status=bad probe=%s\n' "$mov" "$bytes" "${probe:-none}" > "$dir/manifest.txt"
    exit 3
  fi
  printf 'recording=%s\nbytes=%s\nstatus=ok\nprobe=%s\nsha256=%s\n' \
    "$mov" "$bytes" "$probe" "$(shasum -a 256 "$mov" | awk '{print $1}')" >> "$dir/manifest.txt"
  log "finalised $mov (bytes=$bytes $probe)"
}

cmd_frames() {
  local slot="" at="1,2,3"
  while [ $# -gt 0 ]; do
    case "$1" in
      --slot) slot="$2"; shift 2 ;;
      --at) at="$2"; shift 2 ;;
      *) die "unknown option $1" ;;
    esac
  done
  [ -n "$slot" ] || die "frames needs --slot"
  local dir mov
  dir=$(slug_dir "$slot")
  mov="$dir/recording.mov"
  [ -f "$mov" ] || die "no recording at $mov"
  mkdir -p "$dir/frames"
  local t
  for t in $(printf '%s' "$at" | tr ',' ' '); do
    /usr/bin/swift "$(dirname "$0")/record-proof-frame.swift" "$mov" "$t" "$dir/frames/f$t.png" \
      || die "frame extraction failed at ${t}s"
  done
  log "frames in $dir/frames"
}

cmd_burst() {
  local slot="" count=20 interval=0.15
  while [ $# -gt 0 ]; do
    case "$1" in
      --slot) slot="$2"; shift 2 ;;
      --count) count="$2"; shift 2 ;;
      --interval) interval="$2"; shift 2 ;;
      *) die "unknown option $1" ;;
    esac
  done
  [ -n "$slot" ] || die "burst needs --slot"
  local dir udid i
  dir=$(slug_dir "$slot")
  udid=$(cat "$dir/udid" 2>/dev/null || true)
  [ -n "$udid" ] || die "slot $slot has no udid recorded"
  mkdir -p "$dir/burst"
  for i in $(seq -w 1 "$count"); do
    xcrun simctl io "$udid" screenshot "$dir/burst/b$i.png" >/dev/null 2>&1 || true
    sleep "$interval"
  done
  log "burst in $dir/burst"
}

cmd_status() {
  local f slot pid
  for f in "$ROOT"/*.lock; do
    [ -e "$f" ] || continue
    slot=$(basename "$f" .lock)
    pid=$(cat "$f" 2>/dev/null || true)
    if [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null; then
      printf '%s: live pid %s\n' "$slot" "$pid"
    else
      printf '%s: stale pid %s\n' "$slot" "${pid:-none}"
    fi
  done
  [ -n "$(ls "$ROOT"/*.lock 2>/dev/null || true)" ] || log "no slots held"
}

cmd_reap() {
  local f slot pid
  for f in "$ROOT"/*.lock; do
    [ -e "$f" ] || continue
    slot=$(basename "$f" .lock)
    pid=$(cat "$f" 2>/dev/null || true)
    if [ -z "$pid" ] || ! kill -0 "$pid" 2>/dev/null; then
      log "reaping stale slot $slot (pid ${pid:-none})"
      printf 'abandoned_at=%s\n' "$(date -u '+%Y-%m-%dT%H:%M:%SZ')" >> "$(slug_dir "$slot")/manifest.txt"
      rm -f "$f"
    fi
  done
  pkill -f 'simctl io .* recordVideo' 2>/dev/null || true
  log "reap done"
}

COMMAND="${1:-}"
[ $# -gt 0 ] && shift
case "$COMMAND" in
  start) cmd_start "$@" ;;
  stop) cmd_stop "$@" ;;
  frames) cmd_frames "$@" ;;
  burst) cmd_burst "$@" ;;
  status) cmd_status ;;
  reap) cmd_reap ;;
  *) sed -n '2,10p' "$0"; exit 2 ;;
esac
