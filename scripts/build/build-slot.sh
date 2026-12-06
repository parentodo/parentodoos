#!/bin/bash
# Lease one of N parallel build slots so xcodebuild lanes never share a DerivedData
# path, emulator port set or simulator. `run -- <cmd>` leases and always releases.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_DIR="$(cd "$SCRIPT_DIR/../.." && pwd -P)"
source "$SCRIPT_DIR/build-paths.sh"
source "$SCRIPT_DIR/sim-pool.sh"
source "$SCRIPT_DIR/lib/m4-simulator.sh"
source "$SCRIPT_DIR/lib/proc-start.sh"
source "$SCRIPT_DIR/lib/xcode-project.sh"
source "$SCRIPT_DIR/../dev/emulator-ports.sh"
STATE_DIR="${PARENTODO_BUILD_SLOT_STATE_DIR:-/tmp/parentodo-build-slots}"
LOCK_DIR="$STATE_DIR/lock"
QUEUE_DIR="$STATE_DIR/queue"
# Holding the lock takes well under a second, but on a Mac under load (load average 150+) a holder can be descheduled for
# many seconds; the imac gate once timed out at 30 s. A live holder that keeps it past this limit is reported by pid.
LOCK_TIMEOUT_SECONDS="${BUILD_SLOT_LOCK_TIMEOUT_SECONDS:-600}"
# run waits this long for a simulator another live lane leases (acquire and run --no-wait refuse at once).
WAIT_SECONDS="${BUILD_SLOT_WAIT_SECONDS:-18000}"
WAIT_POLL_SECONDS="${BUILD_SLOT_WAIT_POLL_SECONDS:-15}" # bound-ok: poll interval between lease checks, limits no work
PORT_BASES=("${EMU_PORT_BASES[@]}")
OFFSET_MIN=$EMU_OFFSET_MIN
OFFSET_MAX=$EMU_OFFSET_MAX
OFFSET_STEP=$EMU_OFFSET_STEP

LOCK_HELD=false
RUN_SLOT=""
completed=false; trap 'exit_status=$?; run_release; acquire_cleanup; [ "$exit_status" -ne 0 ] || [ "$completed" = true ] || exit_status=1; exit "$exit_status"' EXIT  # #139: bash 3.2 enters this trap with $? = 0 after a set -u death, so only a run that set completed=true ends 0
trap 'run_release; exit 130' INT
trap 'run_release; exit 143' TERM

usage() {
  cat <<'EOF'
usage: build-slot.sh <command> [options]  (--help)

  acquire [--simulator UDID] [--slots N] [--json]   lease a slot while fewer than N live
      leases exist on this machine, whatever their slot numbers, and print the four
      variables. N is --slots, else $PARENTODO_BUILD_SLOTS capped at 2, else 2: only
      the flag allows more than 2 concurrent builds.

  run [--keep-derived-data] [--ui] [--no-wait] [--slots N] -- <command> [args...]   lease,
      export the four variables, run the command, release; --keep-derived-data keeps
      DerivedData. A simulator another live lane leases, or a full slot count, is waited
      for ($BUILD_SLOT_WAIT_SECONDS, default 18000 s, polled every
      $BUILD_SLOT_WAIT_POLL_SECONDS, default 15 s), printing who holds it; --no-wait
      refuses at once (exit 2), and so does --ui for a full slot count. Waiters take a simulator
      in arrival order. A run's lease lives while its build-slot process or its command lives;
      a dead one is reclaimed.
      --ui first waits for a machine UI-run slot (ui-test-max-concurrent) holding
      nothing, then leases an iPhone 12 unless PARENTODO_SIMULATOR_ID names one.
      On the M4 every lease is the iPhone Duo; another simulator is refused (exit 2).

  hold --slot N --pid P   the lease of slot N, which this shell holds, also lives while
      process P lives, as a run's lease lives while its command does; exit 5 when the
      slot is not this shell's or P is not alive.

  release [--slot N] [--keep-derived-data]   free this shell's slot, keep its
      simulator booted, delete its DerivedData unless --keep-derived-data. A slot
      this shell did not acquire is left leased (exit 5).

  status [--json]   show every slot as free or leased, and every lease above the count.

Exit codes: 2 no free slot/offset/simulator/lock; 3 low DerivedData disk
(default 12 GB), or a merge gate holds this Mac (GATE-HOLD, lib/gate-hold-check.sh); 4 usage; 5 release refused (a live xcodebuild uses DerivedData, or
the slot is not this shell's).
EOF
}

usage_error() {
  echo "build-slot: $1" >&2
  echo "build-slot: run '$0 --help' for usage" >&2
  exit 4
}

# pid_alive <pid> [start]: the process lives and, when a start time was recorded (proc_start), is the same incarnation (a
# recycled pid has another start time). Leases, the lock and queue tickets all go through it.
pid_alive() {
  case "${1:-}" in ''|*[!0-9]*) return 1 ;; esac
  kill -0 "$1" 2>/dev/null || return 1
  proc_same_start "$1" "${2:-}"
}

slot_field() {
  local file="$STATE_DIR/slot-$1/$2"
  [ -f "$file" ] && cat "$file" 2>/dev/null || true
}

slot_is_live() {
  local n="$1" parent name
  [ -d "$STATE_DIR/slot-$n" ] || return 1
  if pid_alive "$(slot_field "$n" owner)" "$(slot_field "$n" owner_start)"; then
    return 0
  fi
  # A run's command outlives a build-slot killed alone (SIGKILL skips every trap) and still drives the simulator.
  if pid_alive "$(slot_field "$n" command)" "$(slot_field "$n" command_start)"; then
    return 0
  fi
  parent="$(slot_field "$n" owner_parent)"
  [ -n "$parent" ] && pid_alive "$parent" "$(slot_field "$n" owner_parent_start)" || return 1
  name="$(ps -o command= -p "$parent" 2>/dev/null | awk '{ print $1 }' || true)"
  # ps read nothing for a parent kill -0 found alive: unknown, so the lease stays (see proc_same_start).
  [ -n "$name" ] || return 0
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

lock_age() {
  local at
  at="$(stat -f %m "$LOCK_DIR" 2>/dev/null || stat -c %Y "$LOCK_DIR" 2>/dev/null || true)"
  case "$at" in ''|*[!0-9]*) printf 0 ;; *) printf '%s' "$(($(date +%s) - at))" ;; esac
}

# Removes the lock of dead holder $1 ("" for a lock whose holder never wrote its pid). The reaping marker lets one waiter
# reap one lock; the holder is read again under it, so a lock another waiter has just retaken is never removed.
reap_lock() {
  if ! mkdir "$LOCK_DIR/reaping" 2>/dev/null; then
    # A reaper that died under its marker leaves it behind; the holder it was reaping is dead too.
    [ "$(lock_age)" -ge 10 ] && [ -d "$LOCK_DIR/reaping" ] && rm -rf "$LOCK_DIR"
    return 1
  fi
  if [ "$(head -1 "$LOCK_DIR/holder" 2>/dev/null || true)" = "$1" ]; then
    rm -rf "$LOCK_DIR"
    return 0
  fi
  rmdir "$LOCK_DIR/reaping" 2>/dev/null || true
  return 1
}

# The lock records its holder as "holder" (the pid alone, the format every build-slot.sh reads) and "holder_start".
acquire_lock() {
  local began=$SECONDS holder start mine
  # Read before mkdir, so nothing forks between taking the lock and naming its holder.
  mine="$(proc_start "$$")"
  mkdir -p "$STATE_DIR"
  while ! mkdir "$LOCK_DIR" 2>/dev/null; do
    holder="$(cat "$LOCK_DIR/holder" 2>/dev/null || true)"
    start="$(cat "$LOCK_DIR/holder_start" 2>/dev/null || true)"
    if [ -n "$holder" ] && ! pid_alive "$holder" "$start"; then
      reap_lock "$holder" && continue
    elif [ -z "$holder" ] && [ -d "$LOCK_DIR" ] && [ "$(lock_age)" -ge 10 ]; then
      # The holder writes its pid a moment after mkdir; ten seconds without one means it died in between.
      reap_lock "" && continue
    fi
    if [ $((SECONDS - began)) -ge "$LOCK_TIMEOUT_SECONDS" ]; then
      echo "build-slot: lock $LOCK_DIR is held by ${holder:-an unidentified pid}${holder:+ ($(ps -o args= -p "$holder" 2>/dev/null | cut -c1-120 || true))} after ${LOCK_TIMEOUT_SECONDS}s; a healthy holder keeps it for under a second. Fix: report this line to the owner, or raise BUILD_SLOT_LOCK_TIMEOUT_SECONDS on a Mac under heavy load" >&2
      return 1
    fi
    sleep 1
  done
  printf '%s\n' "$$" > "$LOCK_DIR/holder"
  printf '%s\n' "$mine" > "$LOCK_DIR/holder_start"
  LOCK_HELD=true
}

# Waiters for one simulator take it in arrival order: each holds a ticket "<seq>.<pid>" (simulator, pid, start time)
# in QUEUE_DIR, numbered under the lock, and only the oldest live ticket for a simulator may lease it.
queue_join() {
  local seq
  ls "$QUEUE_DIR"/*."$$" >/dev/null 2>&1 && return 0
  seq="$(cat "$STATE_DIR/queue-seq" 2>/dev/null || true)"
  case "$seq" in ''|*[!0-9]*) seq=0 ;; esac
  seq=$((10#$seq + 1))
  printf '%s\n' "$seq" > "$STATE_DIR/queue-seq"
  mkdir -p "$QUEUE_DIR"
  printf '%s\n%s\n%s\n' "$1" "$$" "$(proc_start "$$")" > "$QUEUE_DIR/$(printf '%010d' "$seq").$$"
}

queue_leave() { rm -f "$QUEUE_DIR"/*."$$" 2>/dev/null || true; }

# The pid of the oldest live waiter for simulator $1 queued before this run (before any ticket when it holds none).
queue_ahead() {
  local file sim pid start
  for file in "$QUEUE_DIR"/*; do
    [ -f "$file" ] || continue
    [ "${file##*.}" != "$$" ] || return 0
    { read -r sim && read -r pid && read -r start; } 2>/dev/null < "$file" || { rm -f "$file"; continue; }
    if ! pid_alive "$pid" "$start"; then
      rm -f "$file"
      continue
    fi
    [ "$sim" != "$1" ] || { printf '%s' "$pid"; return 0; }
  done
}

# Undoes what an acquire in progress holds: its lock, its queue ticket and a half-written slot. A run calls cmd_acquire
# in a command substitution, and a subshell does not run the script's EXIT trap, so that subshell sets this as its own.
acquire_cleanup() {
  queue_leave
  [ -z "${TMP_SLOT_DIR:-}" ] || rm -rf "$TMP_SLOT_DIR"
  release_lock
}

# The M4 reached load average 86 under five concurrent xcodebuild runs (2026-11-27), and the installed ~/.local/bin/buildslot
# sets PARENTODO_BUILD_SLOTS to its simulator count (scripts/build/buildslot.sh, its source, no longer does). So an
# environment value is capped at 2; only an explicit --slots exceeds it.
resolve_max_slots() {
  local raw="${1:-${PARENTODO_BUILD_SLOTS:-2}}"
  case "$raw" in
    ''|*[!0-9]*) return 1 ;;
  esac
  raw=$((10#$raw))
  [ "$raw" -ge 1 ] || return 1
  if [ -z "${1:-}" ] && [ "$raw" -gt 2 ]; then
    echo "build-slot: PARENTODO_BUILD_SLOTS=$raw is capped at 2 concurrent build slots on this machine; pass --slots $raw to allow more" >&2
    raw=2
  fi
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

# Every slot number with a lease dir on disk. Callers disagree on the slot count (an explicit --slots, local-build.sh run
# directly), so every scan of existing leases reads these, whatever the caller's count.
leased_slots() {
  local dir n
  for dir in "$STATE_DIR"/slot-*; do
    n="${dir##*/slot-}"
    case "$n" in ''|*[!0-9]*) continue ;; esac
    [ ! -d "$dir" ] || printf '%s\n' "$n"
  done
}

reclaim_dead_slots() {
  local n
  for n in $(leased_slots); do
    slot_is_live "$n" || rm -rf "$STATE_DIR/slot-$n"
  done
}

# The lowest slot number no lease holds, when fewer than $1 leases are live machine-wide. Called under the lock after
# reclaim_dead_slots, so every lease dir left is live.
lowest_free_slot() {
  local max="$1" held n count=0
  held="$(leased_slots)"
  for n in $held; do count=$((count + 1)); done
  [ "$count" -lt "$max" ] || return 1
  for ((n = 1; ; n++)); do
    case $'\n'"$held"$'\n' in *$'\n'"$n"$'\n'*) continue ;; esac
    printf '%s' "$n"
    return 0
  done
}

# The live leases, as "slot N (pid P, repo R, held for As)", for a run that finds every slot taken.
slot_holders() {
  local n out=""
  for n in $(leased_slots); do
    out="${out}${out:+, }slot $n (pid $(slot_field "$n" owner), repo $(slot_field "$n" repo), held for $(slot_age "$n")s)"
  done
  printf '%s' "$out"
}

slot_field_list() {
  local field="$1" n value out=""
  for n in $(leased_slots); do
    slot_is_live "$n" || continue
    value="$(slot_field "$n" "$field")"
    if [ -n "$value" ]; then
      out="${out}${out:+ }$value"
    fi
  done
  printf '%s' "$out"
}

slot_age() {
  local at
  at="$(slot_field "$1" acquired_at)"
  case "$at" in ''|*[!0-9]*) printf '?' ;; *) printf '%s' "$(($(date +%s) - at))" ;; esac
}

# The slot number whose live lease holds simulator $1, or nothing.
simulator_holder() {
  local n
  for n in $(leased_slots); do
    slot_is_live "$n" || continue
    [ "$(slot_field "$n" simulator)" != "$1" ] || { printf '%s' "$n"; return 0; }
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

# The DerivedData path for a new lease: wt-<worktree>-slot<i> for the lowest i whose path no live lease records, preferring
# one already on disk. The suffix no longer follows the slot number, so a lane that gets slot 2 after building in slot 1
# keeps its warm DerivedData, and two live leases still never hold one path. Called under the lock.
choose_derived_data() {
  local base n held="" i first=""
  base="$(derived_data_root)/wt-$(worktree_name)-slot"
  for n in $(leased_slots); do
    slot_is_live "$n" || continue
    held="$held$(slot_field "$n" derived_data)"$'\n'
  done
  for ((i = 1; i <= 64; i++)); do
    case $'\n'"$held" in *$'\n'"$base$i"$'\n'*) continue ;; esac
    [ -n "$first" ] || first="$base$i"
    [ ! -d "$base$i" ] || { printf '%s' "$base$i"; return 0; }
  done
  [ -n "$first" ] || return 1
  printf '%s' "$first"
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
  local owner parent=""
  TMP_SLOT_DIR="$STATE_DIR/.slot-$n.$$"
  mkdir -p "$TMP_SLOT_DIR"
  # A run's lease lives while this build-slot process (which runs the command and then releases) or its command lives. A bare
  # acquire exits at once, so its lease belongs to the calling shell (or, from a command substitution, that shell's parent).
  if [ "${LEASE_BY_RUN:-false}" = true ]; then
    owner=$$
  else
    owner=$PPID
    parent="$(ps -o ppid= -p "$PPID" 2>/dev/null | awk '{ print $1 }' || true)"
  fi
  printf '%s\n' "$owner" > "$TMP_SLOT_DIR/owner"
  printf '%s\n' "$(proc_start "$owner")" > "$TMP_SLOT_DIR/owner_start"
  printf '%s\n' "$parent" > "$TMP_SLOT_DIR/owner_parent"
  printf '%s\n' "$([ -z "$parent" ] || proc_start "$parent")" > "$TMP_SLOT_DIR/owner_parent_start"
  printf '%s\n' "$REPO_DIR" > "$TMP_SLOT_DIR/repo"
  printf '%s\n' "$offset" > "$TMP_SLOT_DIR/offset"
  printf '%s\n' "$simulator" > "$TMP_SLOT_DIR/simulator"
  printf '%s\n' "$derived" > "$TMP_SLOT_DIR/derived_data"
  printf '%s\n' "$(date +%s)" > "$TMP_SLOT_DIR/acquired_at"
  rm -rf "$dir"
  mv "$TMP_SLOT_DIR" "$dir" || { rm -rf "$TMP_SLOT_DIR"; return 1; }
  TMP_SLOT_DIR=""
}

cmd_acquire() {
  local simulator="" slots_arg="" json=false wait=false slot_wait=true fix max n offset sim derived claimed busy began holder who ahead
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
      --no-slot-wait)
        slot_wait=false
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
  # The M4 leases only the iPhone Duo, named or not, so a run there waits for the Duo below like any named simulator.
  if machine_is_m4; then
    simulator="$(m4_simulator build-slot "$simulator")" || exit 2
  fi
  check_disk || exit 3
  began=$SECONDS
  while :; do
    # A unit run under ~/.local/bin/buildslot holds no lease; its live xcodebuild still owns the device. The process scan
    # runs before the lock, so the lock is held only for the lease files.
    busy=""
    [ -z "$simulator" ] || busy="$(simulator_xcodebuild_pid "$simulator")"
    if ! acquire_lock; then
      # A waiting run counts a slow lock as one more reason to wait; it gives up only at its own deadline.
      [ "$wait" = true ] && [ $((SECONDS - began)) -lt "$WAIT_SECONDS" ] || exit 2
      continue
    fi
    reclaim_dead_slots
    who=""
    if [ -n "$simulator" ]; then
      holder="$(simulator_holder "$simulator")"
      if [ -n "$holder" ]; then
        who="leased by slot $holder (pid $(slot_field "$holder" owner), repo $(slot_field "$holder" repo)$(cmd="$(slot_field "$holder" command)"; [ -z "$cmd" ] || printf ', command pid %s' "$cmd"), held for $(slot_age "$holder")s)"
      elif [ -n "$busy" ]; then
        who="in use by xcodebuild pid $busy, which holds no build slot"
      else
        ahead="$(queue_ahead "$simulator")"
        [ -z "$ahead" ] || who="promised to pid $ahead, which has waited for it longer"
      fi
    fi
    if [ -n "$who" ]; then
      if [ "$wait" = false ]; then
        echo "build-slot: simulator $simulator is already $who. Fix: run the same command again when it ends (build-slot.sh run without --no-wait waits for it)" >&2; exit 2
      fi
      queue_join "$simulator"
      if [ $((SECONDS - began)) -ge "$WAIT_SECONDS" ]; then
        echo "build-slot: gave up after $((SECONDS - began))s waiting for simulator $simulator, $who. Fix: run the same command again when that run ends; if it has held the simulator for longer than a full build takes, report that pid to the owner; or raise BUILD_SLOT_WAIT_SECONDS" >&2
        exit 2
      fi
      echo "build-slot: simulator $simulator is $who; waiting for simulator, $((SECONDS - began))s of ${WAIT_SECONDS}s" >&2
    else
      n="$(lowest_free_slot "$max")" && break
      who="$(slot_holders)"
      if [ "$wait" = false ] || [ "$slot_wait" = false ]; then
        fix="build-slot.sh run without --no-wait waits for one"
        [ "$slot_wait" = true ] || fix="run --ui never waits for one, since it would hold the UI-run ticket a slot holder's own UI step needs"
        echo "build-slot: no free build slot, all $max are leased ($who). Fix: run the same command again when one ends ($fix)" >&2; exit 2
      fi
      if [ $((SECONDS - began)) -ge "$WAIT_SECONDS" ]; then
        echo "build-slot: gave up after $((SECONDS - began))s waiting for a build slot, all $max are leased ($who). Fix: run the same command again when one of them ends; if one has held its slot for longer than a full build takes, report that pid to the owner; or raise BUILD_SLOT_WAIT_SECONDS" >&2
        exit 2
      fi
      echo "build-slot: all $max build slots are leased ($who); waiting for a build slot, $((SECONDS - began))s of ${WAIT_SECONDS}s" >&2
    fi
    release_lock
    sleep "$WAIT_POLL_SECONDS"
  done
  queue_leave
  claimed="$(slot_field_list offset)"
  offset="$(choose_offset "$claimed")" || {
    echo "build-slot: no free emulator port offset in $OFFSET_MIN..$OFFSET_MAX" >&2
    exit 2
  }
  sim="${simulator:-$(choose_simulator "$(slot_field_list simulator)" || true)}"
  if [ -z "$sim" ]; then
    echo "build-slot: no free iPhone simulator available" >&2
    exit 2
  fi

  derived="$(choose_derived_data)" || {
    echo "build-slot: every DerivedData path of this worktree is leased" >&2
    exit 2
  }
  # A run calls this in a command substitution, where set -e is off: without the exit, a failed write ran the command unleased.
  write_slot "$n" "$offset" "$sim" "$derived" || {
    echo "build-slot: could not write the lease for slot $n in $STATE_DIR" >&2
    exit 2
  }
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

# Slot $1's lease is this release's to free: a run frees the lease it holds (owner $$, from run_release), and a shell frees
# what it acquired (owner or owner_parent is the caller). A slot another run has taken since is not.
slot_is_ours() {
  local me=$PPID
  [ "${LEASE_BY_RUN:-false}" != true ] || me=$$
  { [ "$(slot_field "$1" owner)" = "$me" ] && proc_same_start "$me" "$(slot_field "$1" owner_start)"; } ||
    { [ "$(slot_field "$1" owner_parent)" = "$me" ] && proc_same_start "$me" "$(slot_field "$1" owner_parent_start)"; }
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
  xcodebuild_processes | a="$path" b="${path%/}" awk 'BEGIN { a = ENVIRON["a"]; b = ENVIRON["b"] }
    {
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
    # Any wt-<worktree>-slot<i>: the lease recorded it, and choose_derived_data gives a path to one live lease only.
    if [ -n "$allowed" ] && [[ "$path" =~ ^"$allowed/wt-$name-slot"[0-9]+$ ]]; then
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
  if ! slot_is_ours "$slot"; then
    echo "build-slot: left slot $slot leased: it belongs to pid $(slot_field "$slot" owner) (repo $(slot_field "$slot" repo)), not to this $([ "${LEASE_BY_RUN:-false}" = true ] && echo run || echo shell); its holder frees it, or the next acquire reclaims it once that holder and its command have exited" >&2
    exit 5
  fi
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

  for n in $({ seq 1 "$max"; leased_slots; } | sort -nu); do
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
    elif [ "$n" -gt "$max" ]; then
      continue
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

# On the M4 a -destination in the command must name the Duo too, or the command builds on another device than the one
# leased. Only a direct argument is read: a destination inside a bash -c string is the command's own business.
run_check_destinations() {
  local prev="" arg
  machine_is_m4 || return 0
  for arg in "$@"; do
    if [ "$prev" = -destination ]; then
      m4_destination "build-slot run" "$arg" "pass -destination 'platform=iOS Simulator,id={udid}' (the iPhone Duo) to the command" || exit 2
    fi
    prev="$arg"
  done
}

# local-build leases a replay simulator with a bare acquire, then starts the replay lane that drives it in a background
# subshell. A SIGKILL of the build's shell skips every trap and leaves the lane running, so the lane is recorded as the
# lease's command and slot_is_live keeps the lease until it ends too.
cmd_hold() {
  local slot="" pid=""
  while [ $# -gt 0 ]; do
    case "$1" in
      --slot) [ $# -ge 2 ] || usage_error "--slot needs a number"; slot="$2"; shift 2 ;;
      --pid) [ $# -ge 2 ] || usage_error "--pid needs a process id"; pid="$2"; shift 2 ;;
      *) usage_error "unknown hold option: $1" ;;
    esac
  done
  case "$slot" in ''|*[!0-9]*) usage_error "hold needs --slot <number>" ;; esac
  case "$pid" in ''|*[!0-9]*) usage_error "hold needs --pid <process id>" ;; esac
  slot=$((10#$slot))
  if [ ! -d "$STATE_DIR/slot-$slot" ] || ! slot_is_ours "$slot"; then
    echo "build-slot: slot $slot is not leased to this shell; nothing recorded" >&2
    exit 5
  fi
  if ! pid_alive "$pid"; then
    echo "build-slot: pid $pid is not alive; nothing recorded for slot $slot" >&2
    exit 5
  fi
  printf '%s\n' "$(proc_start "$pid")" > "$STATE_DIR/slot-$slot/command_start"
  printf '%s\n' "$pid" > "$STATE_DIR/slot-$slot/command"
}

cmd_run() {
  local lease keep=false wait=--wait slot_wait="" slots="" sim="${PARENTODO_SIMULATOR_ID:-}" derived="${XCODEBUILD_DERIVED_DATA_PATH:-}"
  while :; do
    case "${1:-}" in
      --keep-derived-data) keep=true; shift ;;
      --ui) UI_RUN=true; shift ;;
      --no-wait) wait=""; shift ;;
      --slots) [ $# -ge 2 ] || usage_error "--slots needs a count"; slots="$2"; shift 2 ;;
      *) break ;;
    esac
  done
  [ $# -ge 2 ] && [ "$1" = "--" ] || usage_error "run needs -- and a command"
  shift
  run_check_destinations "$@"
  xcode_project_ready "build-slot run" "$@" || exit 2
  if [ "${UI_RUN:-false}" = true ]; then
    # The UI-run queue comes first: a run waiting here holds no slot, no simulator and no emulator suite.
    source "$SCRIPT_DIR/lib/ui-test-lock.sh"
    ui_run_enter "build-slot run --ui" || exit $?
    export BUILD_SLOT_DEVICE_TYPE="iPhone-12"
    slot_wait=--no-slot-wait
  fi
  LEASE_BY_RUN=true
  lease="$(trap acquire_cleanup EXIT; cmd_acquire $wait $slot_wait ${slots:+--slots} ${slots:+"$slots"} ${sim:+--simulator} ${sim:+"$sim"})" || exit $?
  eval "$lease"
  export BUILD_SLOT PARENTODO_EMULATOR_PORT_OFFSET
  export PARENTODO_SIMULATOR_ID="${sim:-$PARENTODO_SIMULATOR_ID}" XCODEBUILD_DERIVED_DATA_PATH="${derived:-$XCODEBUILD_DERIVED_DATA_PATH}"
  RUN_SLOT="$BUILD_SLOT" KEEP_DERIVED_DATA="$keep"
  # The lease names the command too: the child records its own pid and start, then execs the command in that pid. It stays
  # a foreground child, so it keeps stdin, SIGINT and the exit status as before.
  bash -c 'source "$1" && printf "%s\n" "$(proc_start $$)" > "$2/command_start" && printf "%s\n" $$ > "$2/command" || {
      echo "build-slot: could not record the command in the lease $2" >&2; exit 2; }
    shift 2; exec "$@"' build-slot-command "$SCRIPT_DIR/lib/proc-start.sh" "$STATE_DIR/slot-$BUILD_SLOT" "$@"
}
main() {
  [ $# -ge 1 ] || usage_error "missing command"
  local command="$1"
  shift
  [[ ! "$command" =~ ^(acquire|run)$ ]] || [ ! -f "$SCRIPT_DIR/lib"/gate-hold-check.sh ] || bash "$SCRIPT_DIR/lib"/gate-hold-check.sh || exit $?
  case "$command" in
    acquire) cmd_acquire "$@" ;;
    run) cmd_run "$@" ;;
    hold) cmd_hold "$@" ;;
    release) cmd_release "$@" ;;
    status) cmd_status "$@" ;;
    --help|-h|help) usage ;;
    *) usage_error "unknown command: $command" ;;
  esac
}

main "$@"
completed=true
