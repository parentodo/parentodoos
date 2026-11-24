# Sourced by test-passes.sh. The suites in build/replay-suites.txt leave the unit pass and run in their own pass. That
# pass runs on a second simulator, leased here without waiting for the life of the run, when build-slot.sh grants one
# and sim-guard.sh can prepare it; otherwise it runs after the unit pass on the run's own simulator.
# Candidates: PARENTODO_REPLAY_SIMULATOR_IDS (space-separated UDIDs; set and empty means none), else the machine pool
# in ~/.config/buildslot-sims, the file ~/.local/bin/buildslot leases from.

REPLAY_SUITES_FILE="$SCRIPT_DIR/replay-suites.txt"
REPLAY_SIMULATOR=""
REPLAY_SLOT=""

# Sets REPLAY_SKIP_FLAGS (unit pass) and REPLAY_ONLY_FLAGS (replay pass) from the table.
replay_load_suites() {
  local suite
  REPLAY_SKIP_FLAGS=()
  REPLAY_ONLY_FLAGS=()
  if [ ! -f "$REPLAY_SUITES_FILE" ]; then
    log "ERROR: missing $REPLAY_SUITES_FILE; it lists the suites the replay pass runs" >&2
    exit 1
  fi
  while IFS= read -r suite; do
    REPLAY_SKIP_FLAGS+=("-skip-testing:ParentodoTests/$suite")
    REPLAY_ONLY_FLAGS+=("-only-testing:ParentodoTests/$suite")
  done < <(sed -e 's/#.*//' -e 's/[[:space:]]//g' "$REPLAY_SUITES_FILE" | grep -v '^$' || true)
}

replay_candidates() {
  local pool="${PARENTODO_REPLAY_SIMULATOR_IDS:-}"
  if [ -z "${PARENTODO_REPLAY_SIMULATOR_IDS+set}" ] && [ -f "$HOME/.config/buildslot-sims" ]; then
    pool="$(sed 's/#.*//' "$HOME/.config/buildslot-sims")"
  fi
  printf '%s\n' $pool | grep -Ex '[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}' \
    | grep -vix "$SIMULATOR_ID" || true
}

# Sets REPLAY_SIMULATOR and REPLAY_SLOT, or leaves both empty for the fallback. acquire without --wait refuses at once
# a simulator another lane leases, uses or is queued for. The lease belongs to this shell, so it ends with the run.
replay_lease_simulator() {
  local candidate lease slot
  for candidate in $(replay_candidates); do
    lease="$("$SCRIPT_DIR/build-slot.sh" acquire --simulator "$candidate" 2>/dev/null)" || continue
    slot="$(printf '%s\n' "$lease" | sed -n 's/^BUILD_SLOT=//p')"
    [ -n "$slot" ] || continue
    REPLAY_SLOT="$slot"
    if bash "$SCRIPT_DIR/sim-guard.sh" prepare "$candidate"; then
      REPLAY_SIMULATOR="$candidate"
      log "Replay pass runs on a second simulator, $candidate (build slot $slot), beside the unit pass"
      return 0
    fi
    log "Second simulator $candidate could not be prepared (sim-guard refused it); releasing slot $slot"
    replay_release_simulator
  done
  log "Replay pass fallback: no second simulator is free, so it runs after the unit pass on $SIMULATOR_ID"
}

# Every exit path calls this (the EXIT trap too); a second call does nothing.
replay_release_simulator() {
  [ -n "$REPLAY_SLOT" ] || return 0
  "$SCRIPT_DIR/build-slot.sh" release --slot "$REPLAY_SLOT" --keep-derived-data >/dev/null 2>&1 || true
  REPLAY_SLOT=""
}
