# Sourced by emulator-lib.sh; uses its scope, lease and ownership helpers.

# Read-only twin of the refusals in start_or_reuse_emulators, so local-build can refuse before its
# suites run instead of minutes later. Call it in a subshell: it fixes the calling shell's scope.
emulator_probe() {
  local canonical_repo config_identity holder pid offset
  canonical_repo=$(_emu_canonical_repo_path "$1") || return 1
  _emu_init_scope "$canonical_repo" || return 1
  require_live_lease || return 1
  config_identity=$(_emu_config_identity "$canonical_repo") || return 1
  _emu_check_stall_seconds || return 1
  holder=$(cat "$EMU_LOCK_DIR/holder" 2>/dev/null || true)
  # The start's test, read once: a one-shot probe sees when the log last changed, not whether its last line did.
  if [ -d "$EMU_LOCK_DIR" ] && { [ -z "$holder" ] || kill -0 "$holder" 2>/dev/null; } \
     && [ "$(_emu_lock_age)" -ge "$EMU_STALL_SECONDS" ] && [ "$(_emu_log_age)" -ge "$EMU_STALL_SECONDS" ]; then
    _emu_log "ERROR: emulator lock $EMU_LOCK_DIR has been held by $(_emu_lock_holder "$holder") for $(_emu_lock_age)s and the last line of $EMU_LOG_FILE has not changed for ${EMU_STALL_SECONDS}s, so the start it guards is stalled. Stop it with scripts/local-dev.sh --stop and retry."
    return 1
  fi
  pid=$(cat "$EMU_PID_FILE" 2>/dev/null || true)
  if [ -z "$pid" ] || ! kill -0 "$pid" 2>/dev/null; then
    clean_stale_emulator_ports
    return
  fi
  if ! _emu_state_matches_repo "$canonical_repo" "$config_identity"; then
    _emu_log "ERROR: the emulator suite PID $pid in $EMU_STATE_DIR is not owned by this worktree"
    return 1
  fi
  emulator_pid_is_owned "$pid" "$canonical_repo" || return 1
  offset=$(cat "$EMU_STATE_DIR/offset" 2>/dev/null || true)
  case "$offset" in ''|*[!0-9]*) offset="unknown" ;; esac
  if [ "$offset" != "$EMU_PORT_OFFSET" ]; then
    _emu_log "ERROR: the running emulator suite uses port offset $offset, but this run needs offset $EMU_PORT_OFFSET. Stop it with scripts/local-dev.sh --stop and retry."
    return 1
  fi
}
