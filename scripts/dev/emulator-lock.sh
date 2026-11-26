# Sourced by emulator-lib.sh: the emulator lock and the stall check that ends every wait on a start.
# A wait has no wall-clock bound (owner order 2026-11-26). It fails only when the suite's log shows no progress for
# EMU_STALL_SECONDS (emulator-lib.sh). Progress is a new last line: an emulator that repeats one line is stalled too.

# Refuses an EMU_STALL_SECONDS that is not a whole number above 0. [ -ge ] errors on "10m", so no wait could end, and
# bash reads "010" as octal.
_emu_check_stall_seconds() {
  case "$EMU_STALL_SECONDS" in
    ''|*[!0-9]*|0*)
      _emu_log "ERROR: PARENTODO_EMULATOR_STALL_SECONDS='$EMU_STALL_SECONDS' is not a whole number of seconds above 0, so no emulator wait could end. Fix: unset it (default 600) or set it to digits such as 600."
      return 1 ;;
  esac
}

# The last non-empty line of the suite's log, for the stall check and for the error that ends a start.
_emu_last_log_line() {
  local line
  line=$(grep -v '^[[:space:]]*$' "$EMU_LOG_FILE" 2>/dev/null | tail -1 || true)
  printf '%s' "${line:-<the log is empty>}"
}

# The progress of one wait: _emu_progress_reset starts it, and _emu_stalled is true once the log's last line has not
# changed for EMU_STALL_SECONDS. A repeated line is not progress: an emulator that printed the same line every second
# was waited for forever when any write counted (review of a9876e79).
_EMU_SEEN_LINE=""
_EMU_SEEN_AT=0
_emu_progress_reset() {
  _EMU_SEEN_LINE=$(_emu_last_log_line)
  _EMU_SEEN_AT=$(date +%s)
}
_emu_stalled() {
  local line now
  line=$(_emu_last_log_line)
  now=$(date +%s)
  if [ "$line" != "$_EMU_SEEN_LINE" ]; then
    _EMU_SEEN_LINE=$line
    _EMU_SEEN_AT=$now
  fi
  [ $((now - _EMU_SEEN_AT)) -ge "$EMU_STALL_SECONDS" ]
}

# Seconds since the lock dir was made, or since the log last changed (a missing file counts as very old).
_emu_lock_age() { echo $(( $(date +%s) - $(stat -f %m "$EMU_LOCK_DIR" 2>/dev/null || date +%s) )); }
_emu_log_age() { echo $(( $(date +%s) - $(stat -f %m "$EMU_LOG_FILE" 2>/dev/null || echo 0) )); }

# Names the holder for a lock error. A lock dir with no holder is left by a start that was KILLed between its mkdir
# and its holder write, or whose write failed.
_emu_lock_holder() {
  if [ -n "$1" ]; then printf 'live PID %s' "$1"; else printf 'no recorded holder'; fi
}

acquire_emulator_lock() {
  local holder
  _emu_check_stall_seconds || return 1
  _emu_progress_reset
  while :; do
    if mkdir "$EMU_LOCK_DIR" 2>/dev/null; then
      echo "$$" > "$EMU_LOCK_DIR/holder"
      return 0
    fi
    holder=$(cat "$EMU_LOCK_DIR/holder" 2>/dev/null || true)
    if [ -n "$holder" ] && ! kill -0 "$holder" 2>/dev/null; then
      _emu_log "Breaking stale emulator lock (holder PID $holder is dead)"
      rm -rf "$EMU_LOCK_DIR"
      continue
    fi
    # A live holder, or none recorded, is waited for while the start it guards shows progress.
    if _emu_stalled && [ "$(_emu_lock_age)" -ge "$EMU_STALL_SECONDS" ]; then
      _emu_log "ERROR: emulator lock $EMU_LOCK_DIR has been held by $(_emu_lock_holder "$holder") for $(_emu_lock_age)s and the last line of $EMU_LOG_FILE has not changed for ${EMU_STALL_SECONDS}s, so the start it guards is stalled. Stop it with scripts/local-dev.sh --stop and retry."
      return 1
    fi
    sleep 1
  done
}

release_emulator_lock() {
  rm -rf "$EMU_LOCK_DIR"
}
