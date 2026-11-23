#!/bin/bash
# Lease one of N parallel build slots so xcodebuild lanes never share a DerivedData
# path, emulator port set or simulator. `run -- <cmd>` leases and always releases.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_DIR="$(cd "$SCRIPT_DIR/../.." && pwd -P)"
source "$SCRIPT_DIR/build-paths.sh"
source "$SCRIPT_DIR/sim-pool.sh"
source "$SCRIPT_DIR/lib/m4-simulator.sh"
source "$SCRIPT_DIR/../dev/emulator-ports.sh"
STATE_DIR="${PARENTODO_BUILD_SLOT_STATE_DIR:-/tmp/parentodo-build-slots}"
LOCK_DIR="$STATE_DIR/lock"
LOCK_TIMEOUT_SECONDS=30
# run waits this long for a simulator another live lane leases (acquire and run --no-wait refuse at once).
WAIT_SECONDS="${BUILD_SLOT_WAIT_SECONDS:-3600}"
WAIT_POLL_SECONDS="${BUILD_SLOT_WAIT_POLL_SECONDS:-15}"
PORT_BASES=("${EMU_PORT_BASES[@]}")
OFFSET_MIN=$EMU_OFFSET_MIN
OFFSET_MAX=$EMU_OFFSET_MAX
OFFSET_STEP=$EMU_OFFSET_STEP

LOCK_HELD=false
RUN_SLOT=""
trap 'run_release; [ -z "${TMP_SLOT_DIR:-}" ] || rm -rf "$TMP_SLOT_DIR"; release_lock' EXIT
trap 'run_release; exit 130' INT
trap 'run_release; exit 143' TERM

usage() {
  cat <<'EOF'
usage: build-slot.sh <command> [options]  (--help)

  acquire [--simulator UDID] [--slots N] [--json]   lease the lowest free slot
      (--slots, else $PARENTODO_BUILD_SLOTS, else 2) and print the four variables.

  run [--keep-derived-data] [--ui] [--no-wait] -- <command> [args...]   lease, export
      the four variables, run the command, release; --keep-derived-data keeps DerivedData.
      A simulator another live lane leases is waited for ($BUILD_SLOT_WAIT_SECONDS,
      default 3600 s, polled every $BUILD_SLOT_WAIT_POLL_SECONDS, default 15 s), printing
      who holds it; --no-wait refuses at once (exit 2). A dead lane's lease is reclaimed.
      --ui first waits for a machine UI-run slot (ui-test-max-concurrent) holding
      nothing, then leases an iPhone 12 unless PARENTODO_SIMULATOR_ID names one.
      On the M4 every lease is the iPhone Duo; another simulator is refused (exit 2).

  release [--slot N] [--keep-derived-data]   free this shell's slot, keep its
      simulator booted, delete its DerivedData unless --keep-derived-data.

  status [--json]   show every slot as free or leased.

Exit codes: 2 no free slot/offset/simulator/lock; 3 low DerivedData disk
(default 12 GB); 4 usage; 5 release refused while a live xcodebuild uses DerivedData.
EOF
}

usage_error() {
  echo "build-slot: $1" >&2
  echo "build-slot: run '$0 --help' for usage" >&2
  exit 4
}

pid_alive() {
  case "${1:-}" in ''|*[!0-9]*) return 1 ;; esac
  kill -0 "$1" 2>/dev/null
}

slot_field() {
  local file="$STATE_DIR/slot-$1/$2"
  [ -f "$file" ] && cat "$file" 2>/dev/null || true
}

slot_is_live() {
  local n="$1" parent name
  [ -d "$STATE_DIR/slot-$n" ] || return 1
  if pid_alive "$(slot_field "$n" owner)"; then
    return 0
  fi
  parent="$(slot_field "$n" owner_parent)"
  [ -n "$parent" ] && pid_alive "$parent" || return 1
  name="$(ps -o command= -p "$parent" 2>/dev/null | awk '{ print $1 }' || true)"
  name="${name##*/}"
  name="${name#-}"
  case "$name" in bash|zsh|sh|dash|ksh|fish) return 0 ;; esac
  return 1
}

release_lock() {
  if [ "$LOCK_HELD" = true ]; then
    rm -rf "$LOCK_DIR"
    LOCK_HELD=false
  fi
}

acquire_lock() {
  local waited=0 holder
  mkdir -p "$STATE_DIR"
  while ! mkdir "$LOCK_DIR" 2>/dev/null; do
    holder="$(cat "$LOCK_DIR/holder" 2>/dev/null || true)"
    if [ -n "$holder" ] && ! pid_alive "$holder"; then
      rm -rf "$LOCK_DIR"
      continue
    fi
    if [ "$waited" -ge "$LOCK_TIMEOUT_SECONDS" ]; then
      echo "build-slot: lock is held by ${holder:-an unidentified pid} after ${LOCK_TIMEOUT_SECONDS}s" >&2
      return 1
    fi
    sleep 1
    waited=$((waited + 1))
  done
  printf '%s\n' "$$" > "$LOCK_DIR/holder"
  LOCK_HELD=true
}

resolve_max_slots() {
  local raw="${1:-${PARENTODO_BUILD_SLOTS:-2}}"
  case "$raw" in
    ''|*[!0-9]*) return 1 ;;
  esac
  raw=$((10#$raw))
  [ "$raw" -ge 1 ] || return 1
  printf '%s' "$raw"
}

check_disk() {
  local min_gb="${PARENTODO_BUILD_SLOT_MIN_FREE_GB:-12}" available_kb target
  case "$min_gb" in
    ''|*[!0-9]*) usage_error "PARENTODO_BUILD_SLOT_MIN_FREE_GB must be a whole number of GB" ;;
  esac
  target="$(derived_data_root)"
  mkdir -p "$target" 2>/dev/null || true
  available_kb="$(df -k "$target" | awk 'NR == 2 { print $4 }')"
  case "$available_kb" in
    ''|*[!0-9]*) echo "build-slot: cannot read free space on $target" >&2; return 1 ;;
  esac
  if [ "$available_kb" -lt "$((min_gb * 1024 * 1024))" ]; then
    echo "build-slot: only $((available_kb / 1024 / 1024)) GB free on $target, ${min_gb} GB required" >&2
    return 1
  fi
}

reclaim_dead_slots() {
  local max="$1" n
  for ((n = 1; n <= max; n++)); do
    [ ! -d "$STATE_DIR/slot-$n" ] || slot_is_live "$n" || rm -rf "$STATE_DIR/slot-$n"
  done
}

lowest_free_slot() {
  local max="$1" n
  for ((n = 1; n <= max; n++)); do
    if ! slot_is_live "$n"; then
      printf '%s' "$n"
      return 0
    fi
  done
  return 1
}

slot_field_list() {
  local max="$1" field="$2" n value out=""
  for ((n = 1; n <= max; n++)); do
    slot_is_live "$n" || continue
    value="$(slot_field "$n" "$field")"
    if [ -n "$value" ]; then
      out="${out}${out:+ }$value"
    fi
  done
  printf '%s' "$out"
}

# The slot number whose live lease holds simulator $2, or nothing.
simulator_holder() {
  local max="$1" n
  for ((n = 1; n <= max; n++)); do
    slot_is_live "$n" || continue
    [ "$(slot_field "$n" simulator)" != "$2" ] || { printf '%s' "$n"; return 0; }
  done
}

port_listening() {
  local pids
  pids="$(lsof -nP -tiTCP:"$1" -sTCP:LISTEN 2>/dev/null || true)"
  [ -n "$pids" ]
}

offset_ports_free() {
  local offset="$1" base
  for base in "${PORT_BASES[@]}"; do
    if port_listening "$((base + offset))"; then
      return 1
    fi
  done
  return 0
}

choose_offset() {
  local claimed="$1" offset
  for ((offset = OFFSET_MIN; offset <= OFFSET_MAX; offset += OFFSET_STEP)); do
    case " $claimed " in
      *" $offset "*) continue ;;
    esac
    emu_offset_usable "$offset" || continue
    offset_ports_free "$offset" || continue
    printf '%s' "$offset"
    return 0
  done
  return 1
}

worktree_name() {
  local toplevel
  toplevel="$(git -C "$REPO_DIR" rev-parse --show-toplevel 2>/dev/null || true)"
  if [ -z "$toplevel" ]; then
    toplevel="$REPO_DIR"
  fi
  basename "$toplevel"
}

write_slot() {
  local n="$1" offset="$2" simulator="$3" derived="$4" dir="$STATE_DIR/slot-$n"
  TMP_SLOT_DIR="$STATE_DIR/.slot-$n.$$"
  mkdir -p "$TMP_SLOT_DIR"
  printf '%s\n' "$PPID" > "$TMP_SLOT_DIR/owner"
  printf '%s\n' "$(ps -o ppid= -p "$PPID" 2>/dev/null | awk '{ print $1 }' || true)" > "$TMP_SLOT_DIR/owner_parent"
  printf '%s\n' "$REPO_DIR" > "$TMP_SLOT_DIR/repo"
  printf '%s\n' "$offset" > "$TMP_SLOT_DIR/offset"
  printf '%s\n' "$simulator" > "$TMP_SLOT_DIR/simulator"
  printf '%s\n' "$derived" > "$TMP_SLOT_DIR/derived_data"
  printf '%s\n' "$(date +%s)" > "$TMP_SLOT_DIR/acquired_at"
  rm -rf "$dir"
  mv "$TMP_SLOT_DIR" "$dir" || { rm -rf "$TMP_SLOT_DIR"; return 1; }
}

cmd_acquire() {
  local simulator="" slots_arg="" json=false wait=false max n offset sim derived claimed busy began holder who
  while [ $# -gt 0 ]; do
    case "$1" in
      --simulator)
        [ $# -ge 2 ] || usage_error "--simulator needs a UDID"
        simulator="$2"
        shift 2
        ;;
      --slots)
        [ $# -ge 2 ] || usage_error "--slots needs a count"
        slots_arg="$2"
        shift 2
        ;;
      --json)
        json=true
        shift
        ;;
      --wait)
        wait=true
        shift
        ;;
      *)
        usage_error "unknown acquire option: $1"
        ;;
    esac
  done
  [ -z "$simulator" ] || valid_udid "$simulator" ||
    usage_error "--simulator is not a simulator UDID: $simulator"
  max="$(resolve_max_slots "$slots_arg")" || usage_error "--slots must be a positive integer"
  if machine_is_m4; then
    BUILD_SLOT_DEVICE_TYPE=iPhone-Duo
    [ -z "$simulator" ] || simulator="$(m4_simulator build-slot "$simulator")" || exit 2
  fi
  # A live xcodebuild on the named simulator with no slot of its own is a lane that skipped build-slot.
  if [ -n "$simulator" ] && [ -z "$(simulator_holder "$max" "$simulator")" ]; then
    busy="$(simulator_xcodebuild_pid "$simulator")"
    if [ -n "$busy" ]; then
      echo "build-slot: simulator $simulator is in use by xcodebuild pid $busy, which holds no build slot. Fix: wait for that run to end, then run the same command again (every build and test goes through build-slot.sh run)" >&2
      exit 2
    fi
  fi
  check_disk || exit 3
  began=$SECONDS
  while :; do
    acquire_lock || exit 2
    reclaim_dead_slots "$max"
    holder=""
    [ -z "$simulator" ] || holder="$(simulator_holder "$max" "$simulator")"
    [ -n "$holder" ] || break
    who="slot $holder (pid $(slot_field "$holder" owner), repo $(slot_field "$holder" repo))"
    if [ "$wait" = false ]; then
      echo "build-slot: simulator $simulator is already leased by $who" >&2; exit 2
    fi
    if [ $((SECONDS - began)) -ge "$WAIT_SECONDS" ]; then
      echo "build-slot: gave up after $((SECONDS - began))s waiting for simulator $simulator, leased by $who. Fix: run the same command again when that lane ends, or raise BUILD_SLOT_WAIT_SECONDS" >&2
      exit 2
    fi
    echo "build-slot: simulator $simulator is leased by $who; waiting for simulator, $((SECONDS - began))s of ${WAIT_SECONDS}s" >&2
    release_lock
    sleep "$WAIT_POLL_SECONDS"
  done
  n="$(lowest_free_slot "$max")" || {
    echo "build-slot: no free build slot, all $max are leased" >&2
    exit 2
  }
  claimed="$(slot_field_list "$max" offset)"
  offset="$(choose_offset "$claimed")" || {
    echo "build-slot: no free emulator port offset in $OFFSET_MIN..$OFFSET_MAX" >&2
    exit 2
  }
  sim="${simulator:-$(choose_simulator "$(slot_field_list "$max" simulator)" || true)}"
  if [ -z "$sim" ]; then
    echo "build-slot: no free iPhone simulator available$(! machine_is_m4 || printf ' (this Mac is the M4: only the iPhone Duo is leased, and another lane or a live xcodebuild holds it)')" >&2
    exit 2
  fi

  derived="$(derived_data_root)/wt-$(worktree_name)-slot$n"
  write_slot "$n" "$offset" "$sim" "$derived"
  release_lock

  if [ "$json" = true ]; then
    printf '{"slot":%s,"port_offset":%s,"simulator_id":"%s","derived_data":"%s"}\n' \
      "$n" "$offset" "$sim" "$derived"
    return 0
  fi
  printf 'BUILD_SLOT=%s\n' "$n"
  printf 'PARENTODO_EMULATOR_PORT_OFFSET=%s\n' "$offset"
  printf 'PARENTODO_SIMULATOR_ID=%s\n' "$sim"
  printf 'XCODEBUILD_DERIVED_DATA_PATH=%s\n' "$derived"
}

slot_owned_by() {
  local pid="$1" dir n best="" best_at=0 at
  for dir in "$STATE_DIR"/slot-*; do
    [ -d "$dir" ] || continue
    n="${dir##*/slot-}"
    if [ "$pid" != "$(slot_field "$n" owner)" ] &&
      [ "$pid" != "$(slot_field "$n" owner_parent)" ]; then
      continue
    fi
    at="$(slot_field "$n" acquired_at)"
    case "$at" in
      ''|*[!0-9]*) at=0 ;;
    esac
    if [ -z "$best" ] || [ "$at" -ge "$best_at" ]; then
      best="$n"
      best_at="$at"
    fi
  done
  printf '%s' "$best"
}

live_xcodebuild_users() {
  local path="$1"
  ps -ww -axo pid=,command= 2>/dev/null | awk -v a="$path" -v b="${path%/}" '
    $0 ~ /(^|[[:space:]\/])xcodebuild([[:space:]]|$)/ {
      for (i = 1; i < NF; i++) {
        if ($i == "-derivedDataPath") {
          v = $(i + 1)
          gsub(/"/, "", v)
          if (v == a || v == b) {
            print
            next
          }
        }
      }
    }'
}

reclaim_derived_data() {
  local slot="$1" path="$2" name kb allowed
  name="$(slot_field "$slot" repo)"; name="$(basename "${name:-$REPO_DIR}")"
  for allowed in /tmp "$(derived_data_root)" "${PARENTODO_BUILD_VOLUME_ROOT:+${PARENTODO_BUILD_VOLUME_ROOT%/}/DerivedData}"; do
    if [ -n "$allowed" ] && [ "$path" = "$allowed/wt-$name-slot$slot" ]; then
      [ -e "$path" ] || return 0
      kb="$(du -sk "$path" | awk '{ print $1 }')"; case "$kb" in ''|*[!0-9]*) kb=0 ;; esac
      rm -rf "$path"
      printf '%s' "$((kb / 1024))"
      return 0
    fi
  done
  echo "build-slot: not deleting unverified derived data path: $path" >&2
  return 0
}

cmd_release() {
  local slot="" keep=false dir derived sim reclaimed=0
  while [ $# -gt 0 ]; do
    case "$1" in
      --slot)
        [ $# -ge 2 ] || usage_error "--slot needs a number"
        slot="$2"
        shift 2
        ;;
      --keep-derived-data)
        keep=true
        shift
        ;;
      *)
        usage_error "unknown release option: $1"
        ;;
    esac
  done
  if [ -n "$slot" ]; then
    case "$slot" in
      ''|*[!0-9]*) usage_error "--slot must be a positive integer" ;;
    esac
    slot=$((10#$slot))
    [ "$slot" -ge 1 ] || usage_error "--slot must be a positive integer"
  else
    slot="$(slot_owned_by "$PPID")"
    if [ -z "$slot" ]; then
      return 0
    fi
  fi

  dir="$STATE_DIR/slot-$slot"
  [ -d "$dir" ] || return 0
  derived="$(slot_field "$slot" derived_data)"
  if [ -n "$derived" ] && [ -n "$(live_xcodebuild_users "$derived")" ]; then
    echo "build-slot: refusing to release slot $slot, a live xcodebuild uses $derived" >&2
    exit 5
  fi

  sim="$(slot_field "$slot" simulator)"
  release_simulator "$sim" "$slot"

  if [ "$keep" = false ] && [ -n "$derived" ]; then
    reclaimed="$(reclaim_derived_data "$slot" "$derived")" || reclaimed=0
    case "$reclaimed" in
      ''|*[!0-9]*) reclaimed=0 ;;
    esac
  fi
  rm -rf "$dir"

  if [ "$keep" = true ]; then
    printf 'build-slot: released slot %s, 0 MB reclaimed, kept %s\n' "$slot" "$derived"
  else
    printf 'build-slot: released slot %s, %s MB reclaimed\n' "$slot" "$reclaimed"
  fi
}

json_number() { case "${1:-}" in ''|*[!0-9]*) printf 'null' ;; *) printf '%s' "$1" ;; esac; }

json_string() { printf '"%s"' "$(printf '%s' "$1" | sed 's/\\/\\\\/g; s/"/\\"/g')"; }

cmd_status() {
  local json=false max now n at age out="" sep="" owner parent
  while [ $# -gt 0 ]; do
    case "$1" in
      --json)
        json=true
        shift
        ;;
      *)
        usage_error "unknown status option: $1"
        ;;
    esac
  done
  max="$(resolve_max_slots)" || usage_error "PARENTODO_BUILD_SLOTS must be a positive integer"
  now="$(date +%s)"

  for ((n = 1; n <= max; n++)); do
    if slot_is_live "$n"; then
      owner="$(slot_field "$n" owner)"
      parent="$(slot_field "$n" owner_parent)"
      if [ "$parent" = "$owner" ]; then parent=""; fi
      at="$(slot_field "$n" acquired_at)"
      case "$at" in
        ''|*[!0-9]*) at=0 ;;
      esac
      age=$((now - at))
      if [ "$json" = true ]; then
        out="$out$sep{\"index\":$n,\"state\":\"leased\""
        out="$out,\"pid\":$(json_number "$owner")"
        if [ -n "$parent" ]; then out="$out,\"owner_parent\":$(json_number "$parent")"; fi
        out="$out,\"offset\":$(json_number "$(slot_field "$n" offset)")"
        out="$out,\"simulator\":$(json_string "$(slot_field "$n" simulator)")"
        out="$out,\"derived_data\":$(json_string "$(slot_field "$n" derived_data)")"
        out="$out,\"repo\":$(json_string "$(slot_field "$n" repo)")"
        out="$out,\"age_seconds\":$age}"
        sep=","
      else
        printf 'slot %s  leased  pid %s%s  offset %s  simulator %s  derived_data %s  age %ss\n' \
          "$n" "$owner" "${parent:+ (parent $parent)}" "$(slot_field "$n" offset)" \
          "$(slot_field "$n" simulator)" "$(slot_field "$n" derived_data)" "$age"
      fi
    elif [ "$json" = true ]; then
      out="$out$sep{\"index\":$n,\"state\":\"free\"}"
      sep=","
    else
      printf 'slot %s  free  pid -  offset -  simulator -  derived_data -  age -\n' "$n"
    fi
  done

  [ "$json" = false ] || printf '{"max":%s,"slots":[%s]}\n' "$max" "$out"
}

run_release() {
  [ "${UI_RUN:-false}" != true ] || ui_run_leave
  [ -n "$RUN_SLOT" ] || return 0
  local slot="$RUN_SLOT" keep=""
  RUN_SLOT=""
  [ "${KEEP_DERIVED_DATA:-false}" != true ] || keep="--keep-derived-data"
  ( cmd_release --slot "$slot" $keep >/dev/null ) || true
}

cmd_run() {
  local lease keep=false wait=--wait sim="${PARENTODO_SIMULATOR_ID:-}" derived="${XCODEBUILD_DERIVED_DATA_PATH:-}"
  while :; do
    case "${1:-}" in
      --keep-derived-data) keep=true; shift ;;
      --ui) UI_RUN=true; shift ;;
      --no-wait) wait=""; shift ;;
      *) break ;;
    esac
  done
  [ $# -ge 2 ] && [ "$1" = "--" ] || usage_error "run needs -- and a command"
  shift
  if [ "${UI_RUN:-false}" = true ]; then
    # The UI-run queue comes first: a run waiting here holds no slot, no simulator and no emulator suite.
    source "$SCRIPT_DIR/lib/ui-test-lock.sh"
    ui_run_enter "build-slot run --ui" || exit $?
    export BUILD_SLOT_DEVICE_TYPE="iPhone-12"
  fi
  lease="$(cmd_acquire $wait ${sim:+--simulator} ${sim:+"$sim"})" || exit $?
  eval "$lease"
  export BUILD_SLOT PARENTODO_EMULATOR_PORT_OFFSET
  export PARENTODO_SIMULATOR_ID="${sim:-$PARENTODO_SIMULATOR_ID}" XCODEBUILD_DERIVED_DATA_PATH="${derived:-$XCODEBUILD_DERIVED_DATA_PATH}"
  RUN_SLOT="$BUILD_SLOT" KEEP_DERIVED_DATA="$keep"
  "$@"
}

main() {
  [ $# -ge 1 ] || usage_error "missing command"
  local command="$1"
  shift
  case "$command" in
    acquire) cmd_acquire "$@" ;;
    run) cmd_run "$@" ;;
    release) cmd_release "$@" ;;
    status) cmd_status "$@" ;;
    --help|-h|help) usage ;;
    *) usage_error "unknown command: $command" ;;
  esac
}

main "$@"
