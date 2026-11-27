#!/bin/bash
# One UI execution mutex shared by every runner that launches ParentodoUITests.
# Lock: ${TMPDIR:-/tmp}/parentodo-ui-test-<udid>, owned by the calling shell's
# pid and start time (start_utc, from proc_start; start, in the writer's own
# locale and zone, is kept for older copies of this file). Any foreign record (live, stale, or incomplete) is
# refused. Nothing renames, removes, or recovers it automatically. The short admission mutex
# is a kernel flock (see ui_test_admit_take), released by the kernel when its holder dies.

ui_test_lock_dir() {
  printf '%s/parentodo-ui-test-%s' "${TMPDIR:-/tmp}" "$1"
}

source "$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" && pwd)/proc-start.sh"

# Writes this shell's owner record into directory $1.
ui_test_write_owner() {
  printf '%s\n' "$$" > "$1/pid"
  local start
  start="$(proc_start_local "$$")"
  printf '%s\n' "${start:-$_ui_start}" > "$1/start"
  printf '%s\n' "$_ui_start" > "$1/start_utc"
}

ui_test_lock_owner() {
  local dir="$1" pid start
  pid="$(cat "$dir/pid" 2>/dev/null || true)"
  start="$(cat "$dir/start" 2>/dev/null || true)"
  [[ "$pid" =~ ^[0-9]+$ ]] || return 1
  [ -n "$start" ] || return 1
  printf '%s\n%s\n' "$pid" "$start"
}

# How many UI runs this machine holds at once: $PARENTODO_UI_TEST_MAX_CONCURRENT, else the first line of
# ${PARENTODO_CONFIG_DIR:-~/.config/parentodo}/ui-test-max-concurrent, else 1. Raise it only on a machine
# where two paired runs have passed (a 4-core Intel Mac could not hold two UI runs plus two emulator sets).
ui_test_max_concurrent() {
  local file="${PARENTODO_CONFIG_DIR:-$HOME/.config/parentodo}/ui-test-max-concurrent" value
  value="${PARENTODO_UI_TEST_MAX_CONCURRENT:-}"
  [ -n "$value" ] || value="$(sed -n 1p "$file" 2>/dev/null | tr -d '[:space:]' || true)"
  [ -n "$value" ] || value=1
  [[ "$value" =~ ^[1-9][0-9]*$ ]] || { echo "[ui-tests] ui-test-max-concurrent must be a positive integer, got '$value' ($file or PARENTODO_UI_TEST_MAX_CONCURRENT)" >&2; return 1; }
  printf '%s' "$value"
}

# True when the record in $1 names a live owner (same pid and start time).
ui_test_record_live() {
  local owner pid
  owner="$(ui_test_lock_owner "$1")" || return 1
  pid="$(printf '%s\n' "$owner" | sed -n '1p')"
  kill -0 "$pid" 2>/dev/null || return 1
  proc_same_start "$pid" "$(cat "$1/start_utc" 2>/dev/null || true)" "$(printf '%s\n' "$owner" | sed -n '2p')"
}

# A UI run is a live run ticket (taken by `build-slot.sh run --ui` before anything else), or a live device lock
# taken outside one. A device lock inside a live ticket is the same run and is not counted twice. $1 is skipped.
ui_run_ticket_dir() { printf '%s/parentodo-ui-run-%s' "${TMPDIR:-/tmp}" "$1"; }
ui_test_live_runs() {
  local skip="$1" count=0 dir ticket
  for dir in "$(ui_run_ticket_dir "")"*; do
    [ -d "$dir" ] && ui_test_record_live "$dir" && count=$((count + 1))
  done
  for dir in "$(ui_test_lock_dir "")"*; do
    [ -d "$dir" ] && [ "$dir" != "$skip" ] && ui_test_record_live "$dir" || continue
    ticket="$(cat "$dir/ticket" 2>/dev/null || true)"
    [ -n "$ticket" ] && ui_test_record_live "$ticket" && continue
    count=$((count + 1))
  done
  printf '%s' "$count"
}

# Machine-wide mutex held for the few milliseconds of count-then-take, so two runs at the cap never both pass.
# A kernel flock on fd 197 of the calling shell: only the holder releases it, and the kernel releases it when the
# holder dies, so there is no stale record to recover. perl takes the lock on the shell's open file description,
# which keeps it after perl exits.
ui_test_admit_file() { printf '%s/parentodo-ui-admit.lock' "${TMPDIR:-/tmp}"; }
# Gives up (status 1) once $1 seconds of the caller's wait, started at SECONDS=$2, have passed.
ui_test_admit_take() {
  local left=$(($1 - (SECONDS - $2)))
  [ "$left" -ge 0 ] || left=0
  exec 197>>"$(ui_test_admit_file)" || return 1
  perl -MFcntl=:flock -e 'open(my $f, ">&=", 197) or exit 2; my $end = time + $ARGV[0];
    until (flock($f, LOCK_EX | LOCK_NB)) { exit 1 if time >= $end; select(undef, undef, undef, 0.05) }' "$left" \
    || { exec 197>&-; return 1; }
}
ui_test_admit_give() { exec 197>&-; }

# Runs step $2 under the admission mutex until it admits (0) or fails (any status but 1). While the step reports
# the cap full (1, with the live count in UI_TEST_ACTIVE) it waits holding nothing: polls every
# PARENTODO_UI_TEST_WAIT_POLL_SECONDS (15) and gives up with status 2 after PARENTODO_UI_TEST_WAIT_SECONDS (18000).
ui_test_admit_loop() {
  local label="$1" step="$2" limit poll began=$SECONDS reported=-1 rc
  UI_TEST_CAP="$(ui_test_max_concurrent)" || return 2
  limit="${PARENTODO_UI_TEST_WAIT_SECONDS:-18000}"
  poll="${PARENTODO_UI_TEST_WAIT_POLL_SECONDS:-15}" # bound-ok: poll interval while the cap is full, limits no work
  while :; do
    if ! ui_test_admit_take "$limit" "$began"; then
      echo "[ui-tests] $label: gave up after $((SECONDS - began))s waiting for the UI admission lock $(ui_test_admit_file), which a live UI run is holding." >&2
      return 2
    fi
    rc=0; "$step" || rc=$?
    ui_test_admit_give
    [ "$rc" -eq 1 ] || return "$rc"
    if [ $((SECONDS - began)) -ge "$limit" ]; then
      echo "[ui-tests] $label: gave up after $((SECONDS - began))s waiting for a UI run slot: $UI_TEST_ACTIVE UI run(s) active, this machine allows at most $UI_TEST_CAP (ui-test-max-concurrent). Retry later, or set PARENTODO_UI_TEST_WAIT_SECONDS." >&2
      return 2
    fi
    if [ $(((SECONDS - began) / 60)) -ne "$reported" ]; then
      reported=$(((SECONDS - began) / 60))
      echo "[ui-tests] $label: waiting for a UI run slot: $UI_TEST_ACTIVE UI run(s) active, this machine allows at most $UI_TEST_CAP (ui-test-max-concurrent); waited $((SECONDS - began))s of ${limit}s" >&2
    fi
    sleep "$poll"
  done
}

_ui_run_take_ticket() {
  UI_TEST_ACTIVE="$(ui_test_live_runs "")"
  [ "$UI_TEST_ACTIVE" -lt "$UI_TEST_CAP" ] || return 1
  rm -rf "$_ui_ticket"
  mkdir "$_ui_ticket" || return 2
  ui_test_write_owner "$_ui_ticket"
}

# Queue for a machine UI-run slot, then hold it as this shell's ticket (exported as PARENTODO_UI_RUN_TICKET).
ui_run_enter() {
  local label="${1:-UI run}" _ui_ticket _ui_start
  _ui_ticket="$(ui_run_ticket_dir "$$")"
  _ui_start="$(proc_start "$$")"
  [ -n "$_ui_start" ] || { echo "[ui-tests] $label: cannot read the owner start time" >&2; return 2; }
  ui_test_admit_loop "$label" _ui_run_take_ticket || return $?
  export PARENTODO_UI_RUN_TICKET="$_ui_ticket"
}

ui_run_leave() {
  local ticket
  ticket="$(ui_run_ticket_dir "$$")"
  [ "$(cat "$ticket/pid" 2>/dev/null)" = "$$" ] && rm -rf "$ticket"
  return 0
}

_ui_test_take_device() {
  mkdir "$_ui_dir" 2>/dev/null || return 3
  if [ -z "$_ui_held" ]; then
    UI_TEST_ACTIVE="$(ui_test_live_runs "$_ui_dir")"
    if [ "$UI_TEST_ACTIVE" -ge "$UI_TEST_CAP" ]; then rm -rf "$_ui_dir"; return 1; fi
  fi
  ui_test_write_owner "$_ui_dir"
  [ -z "$_ui_held" ] || printf '%s\n' "$_ui_held" > "$_ui_dir/ticket"
}

ui_test_lock_acquire() {
  local udid="${1:-}" label="${2:-UI run}" _ui_dir _ui_start _ui_held="" owner owner_pid rc=0
  [ -n "$udid" ] || { echo "[ui-tests] $label: missing simulator UDID" >&2; return 2; }
  _ui_dir="$(ui_test_lock_dir "$udid")"
  _ui_start="$(proc_start "$$")"
  [ -n "$_ui_start" ] || { echo "[ui-tests] $label: cannot read the owner start time" >&2; return 2; }
  # Inside an admitted `run --ui` the cap was already applied; the device lock is the same run.
  if [ -n "${PARENTODO_UI_RUN_TICKET:-}" ] && ui_test_record_live "$PARENTODO_UI_RUN_TICKET"; then
    _ui_held="$PARENTODO_UI_RUN_TICKET"
  fi
  ui_test_admit_loop "$label" _ui_test_take_device || rc=$?
  [ "$rc" -eq 3 ] || return "$rc"
  if owner="$(ui_test_lock_owner "$_ui_dir")"; then
    owner_pid="$(printf '%s\n' "$owner" | sed -n '1p')"
    echo "[ui-tests] $label: another UI run owns $udid (pid $owner_pid); refusing. If no UI run is active, remove $_ui_dir manually." >&2
    return 2
  fi
  echo "[ui-tests] $label: $_ui_dir has an incomplete owner record; ownership cannot be proven, refusing. Remove it only after confirming no UI run is active." >&2
  return 2
}

ui_test_lock_release() {
  local udid="${1:-}" dir owner owner_pid
  [ -n "$udid" ] || return 0
  dir="$(ui_test_lock_dir "$udid")"
  owner="$(ui_test_lock_owner "$dir")" || return 0
  owner_pid="$(printf '%s\n' "$owner" | sed -n '1p')"
  [ "$owner_pid" = "$$" ] || return 0
  proc_same_start "$$" "$(cat "$dir/start_utc" 2>/dev/null || true)" "$(printf '%s\n' "$owner" | sed -n '2p')" || return 0
  rm -rf "$dir"
}
