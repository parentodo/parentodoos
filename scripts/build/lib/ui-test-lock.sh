#!/bin/bash
# One UI execution mutex shared by every runner that launches ParentodoUITests.
# Lock: ${TMPDIR:-/tmp}/parentodo-ui-test-<udid>, owned by the calling shell's
# pid and start time. A record missing either field is refused, never treated
# as dead; only a complete record whose owner is provably gone is reclaimed.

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

ui_test_lock_try_reclaim() {
  local dir="$1" expected_pid="$2" expected_start="$3" tombstone="$1.reclaim.$$"
  local owner owner_pid owner_start
  [ -d "$dir" ] || return 3
  mv "$dir" "$tombstone" 2>/dev/null || return 3
  if owner="$(ui_test_lock_owner "$tombstone")"; then
    owner_pid="$(printf '%s\n' "$owner" | sed -n '1p')"
    owner_start="$(printf '%s\n' "$owner" | sed -n '2p')"
    if [ "$owner_pid" = "$expected_pid" ] && [ "$owner_start" = "$expected_start" ]; then
      rm -rf "$tombstone"
      return 0
    fi
    if mv "$tombstone" "$dir" 2>/dev/null; then
      echo "[ui-tests] lock ownership changed while reclaiming $dir; refusing" >&2
      return 2
    fi
    rm -rf "$tombstone"
    echo "[ui-tests] lock ownership changed and could not be restored at $dir; refusing" >&2
    return 2
  fi
  if ! mv "$tombstone" "$dir" 2>/dev/null; then
    rm -rf "$tombstone"
  fi
  echo "[ui-tests] lock record at $dir is incomplete; refusing to treat it as dead" >&2
  return 2
}

ui_test_lock_acquire() {
  local udid="${1:-}" label="${2:-UI run}" dir pid start owner owner_pid owner_start attempt
  [ -n "$udid" ] || { echo "[ui-tests] $label: missing simulator UDID" >&2; return 2; }
  dir="$(ui_test_lock_dir "$udid")"
  pid="$$"
  start="$(ui_test_lock_start "$pid")"
  [ -n "$start" ] || { echo "[ui-tests] $label: cannot read the owner start time" >&2; return 2; }

  for attempt in 1 2 3 4 5; do
    if mkdir "$dir" 2>/dev/null; then
      printf '%s\n' "$pid" > "$dir/pid"
      printf '%s\n' "$start" > "$dir/start"
      return 0
    fi
    if owner="$(ui_test_lock_owner "$dir")"; then
      owner_pid="$(printf '%s\n' "$owner" | sed -n '1p')"
      owner_start="$(printf '%s\n' "$owner" | sed -n '2p')"
      if [ "$owner_pid" = "$pid" ] && [ "$owner_start" = "$start" ]; then
        return 0
      fi
      if [ "$owner_start" = "$(ui_test_lock_start "$owner_pid")" ]; then
        echo "[ui-tests] $label: another UI run owns $udid (pid $owner_pid)" >&2
        return 2
      fi
      ui_test_lock_try_reclaim "$dir" "$owner_pid" "$owner_start"
      case $? in
        0 | 3) continue ;;
        *) return 2 ;;
      esac
    else
      echo "[ui-tests] $label: $dir has an incomplete owner record; refusing to treat it as dead" >&2
      return 2
    fi
  done
  echo "[ui-tests] $label: could not acquire $udid" >&2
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
