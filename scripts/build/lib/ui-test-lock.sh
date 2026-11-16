#!/bin/bash
# One UI execution mutex shared by every runner that launches ParentodoUITests.
# Lock: ${TMPDIR:-/tmp}/parentodo-ui-test-<udid>, owned by the calling shell's
# pid and start time. Any foreign record (live, stale, or incomplete) is
# refused. Nothing renames, removes, or recovers it automatically.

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

ui_test_lock_acquire() {
  local udid="${1:-}" label="${2:-UI run}" dir pid start owner owner_pid
  [ -n "$udid" ] || { echo "[ui-tests] $label: missing simulator UDID" >&2; return 2; }
  dir="$(ui_test_lock_dir "$udid")"
  pid="$$"
  start="$(ui_test_lock_start "$pid")"
  [ -n "$start" ] || { echo "[ui-tests] $label: cannot read the owner start time" >&2; return 2; }

  local cap others
  cap="$(ui_test_max_concurrent)" || return 2
  if mkdir "$dir" 2>/dev/null; then
    printf '%s\n' "$pid" > "$dir/pid"
    printf '%s\n' "$start" > "$dir/start"
    # Counted after taking our own lock, so two runs racing past the check cannot both proceed.
    others="$(ui_test_other_live_runs "$udid")"
    if [ "$others" -ge "$cap" ]; then
      rm -rf "$dir"
      echo "[ui-tests] $label: $others UI run(s) already active on other simulators; this machine allows at most $cap (ui-test-max-concurrent). Refusing." >&2
      return 2
    fi
    return 0
  fi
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
