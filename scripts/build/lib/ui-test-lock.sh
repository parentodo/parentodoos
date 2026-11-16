#!/bin/bash
# One UI execution mutex shared by every runner that launches ParentodoUITests.
# Lock: ${TMPDIR:-/tmp}/parentodo-ui-test-<udid>, owned by the calling shell's
# pid and start time. Any foreign record (live, stale, or incomplete) is
# refused. Nothing renames, removes, or recovers it automatically. The short admission mutex
# ${TMPDIR:-/tmp}/parentodo-ui-admit is the exception: a record whose holder pid is gone, or an
# empty one older than 10 s, is removed by the next run.

ui_test_lock_dir() {
  printf '%s/parentodo-ui-test-%s' "${TMPDIR:-/tmp}" "$1"
}

ui_test_lock_start() {
  ps -o lstart= -p "$1" 2>/dev/null | sed 's/^[[:space:]]*//;s/[[:space:]]*$//'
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
  [ -n "$value" ] || value="$(head -1 "$file" 2>/dev/null | tr -d '[:space:]' || true)"
  [ -n "$value" ] || value=1
  [[ "$value" =~ ^[1-9][0-9]*$ ]] || { echo "[ui-tests] ui-test-max-concurrent must be a positive integer, got '$value' ($file or PARENTODO_UI_TEST_MAX_CONCURRENT)" >&2; return 1; }
  printf '%s' "$value"
}

# Live UI runs on simulators other than $1. A record whose owner pid is gone or restarted does not count.
ui_test_other_live_runs() {
  local own count=0 dir owner pid start
  own="$(ui_test_lock_dir "$1")"
  for dir in "$(ui_test_lock_dir "")"*; do
    [ -d "$dir" ] && [ "$dir" != "$own" ] || continue
    owner="$(ui_test_lock_owner "$dir")" || continue
    pid="$(printf '%s\n' "$owner" | sed -n '1p')"
    start="$(printf '%s\n' "$owner" | sed -n '2p')"
    [ "$(ui_test_lock_start "$pid")" = "$start" ] && count=$((count + 1))
  done
  printf '%s' "$count"
}

# Machine-wide mutex held for the few milliseconds of count-then-take, so two runs at the cap never both pass.
# A holder that died is detected by its pid, or by an empty record older than 10 s.
ui_test_admit_dir() { printf '%s/parentodo-ui-admit' "${TMPDIR:-/tmp}"; }
# Gives up (status 1) once $1 seconds of the caller's wait, started at SECONDS=$2, have passed.
ui_test_admit_take() {
  local m holder
  m="$(ui_test_admit_dir)"
  until mkdir "$m" 2>/dev/null; do
    [ $((SECONDS - $2)) -lt "$1" ] || return 1
    holder="$(cat "$m/pid" 2>/dev/null || true)"
    if { [ -n "$holder" ] && ! kill -0 "$holder" 2>/dev/null; } \
      || { [ -z "$holder" ] && [ $(( $(date +%s) - $(stat -f %m "$m" 2>/dev/null || date +%s) )) -gt 10 ]; }; then
      rm -rf "$m"
    fi
    sleep 0.05
  done
  printf '%s\n' "$$" > "$m/pid"
}
ui_test_admit_give() { rm -rf "$(ui_test_admit_dir)"; }

ui_test_lock_acquire() {
  local udid="${1:-}" label="${2:-UI run}" dir pid start owner owner_pid cap others limit poll began=$SECONDS reported=-1
  [ -n "$udid" ] || { echo "[ui-tests] $label: missing simulator UDID" >&2; return 2; }
  dir="$(ui_test_lock_dir "$udid")"
  pid="$$"
  start="$(ui_test_lock_start "$pid")"
  [ -n "$start" ] || { echo "[ui-tests] $label: cannot read the owner start time" >&2; return 2; }
  cap="$(ui_test_max_concurrent)" || return 2
  limit="${PARENTODO_UI_TEST_WAIT_SECONDS:-3600}"
  poll="${PARENTODO_UI_TEST_WAIT_POLL_SECONDS:-15}"

  while :; do
    if ! ui_test_admit_take "$limit" "$began"; then
      echo "[ui-tests] $label: gave up after $((SECONDS - began))s waiting for the UI admission lock $(ui_test_admit_dir). If no UI run is starting, remove it manually." >&2
      return 2
    fi
    if ! mkdir "$dir" 2>/dev/null; then
      ui_test_admit_give
      break
    fi
    others="$(ui_test_other_live_runs "$udid")"
    if [ "$others" -lt "$cap" ]; then
      printf '%s\n' "$pid" > "$dir/pid"
      printf '%s\n' "$start" > "$dir/start"
      ui_test_admit_give
      return 0
    fi
    rm -rf "$dir"
    ui_test_admit_give
    if [ $((SECONDS - began)) -ge "$limit" ]; then
      echo "[ui-tests] $label: gave up after $((SECONDS - began))s waiting for a UI run slot: $others UI run(s) active on other simulators, this machine allows at most $cap (ui-test-max-concurrent). Retry later, or set PARENTODO_UI_TEST_WAIT_SECONDS." >&2
      return 2
    fi
    if [ $(((SECONDS - began) / 60)) -ne "$reported" ]; then
      reported=$(((SECONDS - began) / 60))
      echo "[ui-tests] $label: waiting for a UI run slot: $others UI run(s) active on other simulators, this machine allows at most $cap (ui-test-max-concurrent); waited $((SECONDS - began))s of ${limit}s" >&2
    fi
    sleep "$poll"
  done
  if owner="$(ui_test_lock_owner "$dir")"; then
    owner_pid="$(printf '%s\n' "$owner" | sed -n '1p')"
    echo "[ui-tests] $label: another UI run owns $udid (pid $owner_pid); refusing. If no UI run is active, remove $dir manually." >&2
    return 2
  fi
  echo "[ui-tests] $label: $dir has an incomplete owner record; ownership cannot be proven, refusing. Remove it only after confirming no UI run is active." >&2
  return 2
}

ui_test_lock_release() {
  local udid="${1:-}" dir owner owner_pid owner_start
  [ -n "$udid" ] || return 0
  dir="$(ui_test_lock_dir "$udid")"
  owner="$(ui_test_lock_owner "$dir")" || return 0
  owner_pid="$(printf '%s\n' "$owner" | sed -n '1p')"
  owner_start="$(printf '%s\n' "$owner" | sed -n '2p')"
  [ "$owner_pid" = "$$" ] || return 0
  [ "$owner_start" = "$(ui_test_lock_start "$$")" ] || return 0
  rm -rf "$dir"
}
