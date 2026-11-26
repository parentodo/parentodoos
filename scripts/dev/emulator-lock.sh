# Sourced by emulator-lib.sh: the emulator lock and the stall check that bounds every wait on a start.
# A wait never has a wall-clock bound (owner order 2026-11-26): it fails only when the suite's log has not changed
# for EMU_STALL_SECONDS (emulator-lib.sh), so a slow start under load is waited for.

# The last non-empty line of the suite's log, for the error that ends a start.
_emu_last_log_line() {
  local line
  line=$(grep -v '^[[:space:]]*$' "$EMU_LOG_FILE" 2>/dev/null | tail -1 || true)
  printf '%s' "${line:-<the log is empty>}"
}

# True when the suite's log has not changed for EMU_STALL_SECONDS and <since> (epoch seconds) is at least that
# long ago. A missing log counts as unchanged since <since>.
_emu_stalled_since() {
  local now log_mtime
  now=$(date +%s)
  log_mtime=$(stat -f %m "$EMU_LOG_FILE" 2>/dev/null || echo 0)
  [ $((now - $1)) -ge "$EMU_STALL_SECONDS" ] && [ $((now - log_mtime)) -ge "$EMU_STALL_SECONDS" ]
}

# A live holder is waited for while it makes progress: it took the lock less than EMU_STALL_SECONDS ago, or the
# suite it starts still writes its log. emulator_probe refuses on the same test.
_emu_lock_stalled() {
  _emu_stalled_since "$(stat -f %m "$EMU_LOCK_DIR" 2>/dev/null || date +%s)"
}

acquire_emulator_lock() {
  local holder age
  while :; do
    if mkdir "$EMU_LOCK_DIR" 2>/dev/null; then
      echo "$$" > "$EMU_LOCK_DIR/holder"
      return 0
    fi
    # Check if holder PID is dead — break stale lock and retry
    holder=""
    if [ -f "$EMU_LOCK_DIR/holder" ]; then
      holder=$(cat "$EMU_LOCK_DIR/holder" 2>/dev/null || true)
    fi
    if [ -n "$holder" ] && ! kill -0 "$holder" 2>/dev/null; then
      _emu_log "Breaking stale emulator lock (holder PID $holder is dead)"
      rm -rf "$EMU_LOCK_DIR"
      continue
    fi
    if [ -n "$holder" ] && _emu_lock_stalled; then
      age=$(( $(date +%s) - $(stat -f %m "$EMU_LOCK_DIR" 2>/dev/null || date +%s) ))
      _emu_log "ERROR: emulator lock $EMU_LOCK_DIR has been held by live PID $holder for ${age}s and $EMU_LOG_FILE has not changed for ${EMU_STALL_SECONDS}s, so the start it guards is stalled. Stop it with scripts/local-dev.sh --stop and retry."
      return 1
    fi
    sleep 1
  done
}

release_emulator_lock() {
  rm -rf "$EMU_LOCK_DIR"
}
