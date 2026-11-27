# Sourced by local-build.sh. The suites in build/replay-suites.txt leave the unit pass. Each row is a run of its own:
# its own test-without-building call, result bundle, log and executed-test check. A run whose inputs match a recorded
# pass is not run (lib/replay-cache.sh). The others are spread over the run's own simulator, where they follow the unit
# and integration passes, and every other simulator build-slot.sh grants without waiting and sim-guard.sh can prepare,
# where they run beside those passes. Each lease lasts for the life of the run, and of the lane that drives the simulator
# when a SIGKILL ends the run first (build-slot.sh hold).
# Candidates: PARENTODO_REPLAY_SIMULATOR_IDS (space-separated UDIDs; set and empty means none), else the machine pool
# in ~/.config/buildslot-sims, the file ~/.local/bin/buildslot leases from.

source "$SCRIPT_DIR/lib/replay-table.sh"
source "$SCRIPT_DIR/lib/replay-cache.sh"

REPLAY_SIMULATORS=()
REPLAY_SLOTS=()
REPLAY_PENDING_SLOT=""
REPLAY_LANES=()
REPLAY_LANE_LABELS=()
REPLAY_BUNDLES=()
REPLAY_RUN_NAMES=()
REPLAY_SKIP_FLAGS=()
# The unit and integration passes that the run's own simulator does first: 1 to 3 min and 1.5 min on the M4.
REPLAY_OWN_HEAD_SECONDS="${PARENTODO_REPLAY_OWN_HEAD_SECONDS:-300}"

replay_xcresult() { printf '%s/Parentodo-replay-%s.xcresult\n' "$TEST_OUTPUT_DIR" "${REPLAY_RUN_NAMES[$1]}"; }

replay_candidates() {
  local pool="${PARENTODO_REPLAY_SIMULATOR_IDS:-}"
  if [ -z "${PARENTODO_REPLAY_SIMULATOR_IDS+set}" ] && [ -f "$HOME/.config/buildslot-sims" ]; then
    pool="$(sed 's/#.*//' "$HOME/.config/buildslot-sims")"
  fi
  printf '%s\n' $pool | grep -Ex '[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}' \
    | grep -vix -e "$SIMULATOR_ID" || true
}

replay_release_slot() {
  "$SCRIPT_DIR/build-slot.sh" release --slot "$1" --keep-derived-data >/dev/null 2>&1 || true
}

# replay_lease_simulators <count>: fills REPLAY_SIMULATORS and REPLAY_SLOTS with up to <count> more simulators. Runs in
# the build's own shell: a lease belongs to the shell that acquires it. acquire without --wait refuses at once a
# simulator another lane leases, uses or is queued for. With the cache on, a simulator of another runtime or device
# type is not used: a pass on it would be recorded under this simulator's key.
replay_lease_simulators() {
  local wanted="$1" candidate lease slot found=0
  for candidate in $(replay_candidates); do
    found=$((found + 1))
    [ "${#REPLAY_SIMULATORS[@]}" -lt "$wanted" ] || break
    lease="$("$SCRIPT_DIR/build-slot.sh" acquire --simulator "$candidate" 2>/dev/null)" || continue
    slot="$(printf '%s\n' "$lease" | sed -n 's/^BUILD_SLOT=//p')"
    [ -n "$slot" ] || continue
    REPLAY_PENDING_SLOT="$slot"
    if ! bash "$SCRIPT_DIR/sim-guard.sh" prepare "$candidate"; then
      log "Simulator $candidate could not be prepared (sim-guard refused it); releasing slot $slot"
    elif [ -n "$REPLAY_TOOLCHAIN" ] && [ "$(replay_toolchain "$candidate" || true)" != "$REPLAY_TOOLCHAIN" ]; then
      log "Simulator $candidate does not have the runtime and device type of $SIMULATOR_ID; releasing slot $slot"
    else
      REPLAY_SIMULATORS+=("$candidate")
      REPLAY_SLOTS+=("$slot")
      REPLAY_PENDING_SLOT=""
      log "Replay pass leased simulator $candidate (build slot $slot); its suites run beside the unit pass"
      continue
    fi
    replay_release_slot "$slot"
    REPLAY_PENDING_SLOT=""
  done
  [ "$found" -lt "$wanted" ] || found="$wanted"
  if [ "${#REPLAY_SIMULATORS[@]}" -eq 0 ]; then
    log "Replay pass fallback: no second simulator is free, so it runs after the unit pass on $SIMULATOR_ID"
  elif [ "${#REPLAY_SIMULATORS[@]}" -lt "$found" ]; then
    log "Replay pass fallback: ${#REPLAY_SIMULATORS[@]} of $found more simulators are free; the suites share them and $SIMULATOR_ID"
  fi
}

# Every exit path calls this (the EXIT trap too, after bg_stop_all has ended the runs); a second call does nothing.
replay_release_simulators() {
  local i
  [ -z "$REPLAY_PENDING_SLOT" ] || replay_release_slot "$REPLAY_PENDING_SLOT"
  REPLAY_PENDING_SLOT=""
  for i in ${REPLAY_SLOTS[@]+"${!REPLAY_SLOTS[@]}"}; do
    [ -z "${REPLAY_SLOTS[$i]}" ] || replay_release_slot "${REPLAY_SLOTS[$i]}"
    REPLAY_SLOTS[i]=""
  done
}

# Sets REPLAY_LANES: per simulator (0 is the run's own, then REPLAY_SIMULATORS in order) the indexes of its runs.
# Longest run first, each onto the simulator with the least work so far; the run's own simulator starts with the unit
# and integration passes it does first.
replay_assign() {
  local loads=() count=$((${#REPLAY_SIMULATORS[@]} + 1)) s best seconds i
  REPLAY_LANES=()
  for ((s = 0; s < count; s++)); do
    loads[s]=0
    REPLAY_LANES[s]=""
  done
  [ "${PARENTODO_REPLAY_ONLY:-0}" = 1 ] || loads[0]="$REPLAY_OWN_HEAD_SECONDS"
  while read -r seconds i; do
    best=0
    for ((s = 1; s < count; s++)); do
      [ "${loads[$s]}" -ge "${loads[$best]}" ] || best="$s"
    done
    loads[best]=$((${loads[$best]} + seconds))
    REPLAY_LANES[best]="${REPLAY_LANES[$best]} $i"
  done < <(
    for i in "${!REPLAY_RUN_NAMES[@]}"; do
      [ -n "${REPLAY_RUN_HITS[$i]}" ] || echo "$(replay_estimate "$i") $i"
    done | sort -k1,1nr -k2,2n
  )
}

# replay_run_one <run index> <simulator>: the row's env reaches this run's xcodebuild alone. xcodebuild hands the test
# process only variables named TEST_RUNNER_<NAME>, as <NAME>. An env value "@digest" becomes the run's input digest
# (the tree's HEAD tree hash when the run has no digest), so a tree with other inputs gets another value: the seed that
# rotates the shards of a sample tier.
replay_run_one() {
  local i="$1" simulator="$2" xcresult started envs="${REPLAY_RUN_ENVS[$1]}" seed
  xcresult="$(replay_xcresult "$i")"
  started=$(date +%s)
  if [[ "$envs" == *@digest* ]]; then
    seed="${REPLAY_RUN_DIGESTS[$i]:-}"
    [ -n "$seed" ] || seed="$(git -C "$REPO_DIR" rev-parse -q --verify 'HEAD^{tree}' 2>/dev/null || echo unseeded)"
    envs="${envs//@digest/$seed}"
    log "replay-${REPLAY_RUN_NAMES[$i]} seed ${seed:0:12} (its input digest; the shards it samples follow from it)"
  fi
  (
    [ -z "$envs" ] || export $envs
    REPLAY_PASS_TIMEOUT="${REPLAY_RUN_LIMITS[$i]}"
    run_test_pass "replay-${REPLAY_RUN_NAMES[$i]}" "$simulator" "$xcresult" YES \
      "-only-testing:ParentodoTests/${REPLAY_RUN_SUITES[$i]}" "-parallel-testing-enabled" "NO"
  ) || return 1
  replay_cache_record "$i" "$xcresult" "$(($(date +%s) - started))"
}

# replay_run_lane <simulator> <run index>...: one simulator's runs, one after another; the first failure ends it.
replay_run_lane() {
  local simulator="$1" i
  shift
  for i in "$@"; do
    replay_run_one "$i" "$simulator" || return 1
  done
}

replay_lane_names() {
  local i names=""
  for i in "$@"; do names="$names ${REPLAY_RUN_NAMES[$i]}"; done
  printf '%s\n' "${names# }"
}

# Before the build: reads the table and takes each run's key, so the key describes the files the build compiles.
replay_plan() {
  replay_load_runs "${PARENTODO_REPLAY_TIER:-gate}"
  [ "${#REPLAY_RUN_NAMES[@]}" -eq 0 ] || replay_cache_prepare
}

# Before the unit pass: leases simulators for the runs that must run and starts the runs of the leased ones in the
# background.
replay_start() {
  local i s wanted=0 simulator
  for i in ${REPLAY_RUN_NAMES[@]+"${!REPLAY_RUN_NAMES[@]}"}; do
    [ -n "${REPLAY_RUN_HITS[$i]}" ] || wanted=$((wanted + 1))
  done
  [ "${#REPLAY_RUN_NAMES[@]}" -gt 0 ] || return 0
  if [ "$wanted" -eq 0 ]; then
    log "Replay pass: every replay suite has a recorded pass for these inputs; none runs"
    return 0
  fi
  replay_lease_simulators "$wanted"
  replay_assign
  [ -z "${REPLAY_LANES[0]}" ] ||
    log "Replay layout: $SIMULATOR_ID runs $(replay_lane_names ${REPLAY_LANES[0]}) after its other passes"
  for s in ${REPLAY_SIMULATORS[@]+"${!REPLAY_SIMULATORS[@]}"}; do
    simulator="${REPLAY_SIMULATORS[$s]}"
    if [ -z "${REPLAY_LANES[$((s + 1))]}" ]; then
      replay_release_slot "${REPLAY_SLOTS[$s]}"
      REPLAY_SLOTS[s]=""
      continue
    fi
    log "Replay layout: $simulator runs $(replay_lane_names ${REPLAY_LANES[$((s + 1))]}) now"
    REPLAY_LANE_LABELS+=("replay pass on $simulator")
    bg_start "replay pass on $simulator" "$(pass_log "replay-lane-$((s + 1))")" replay_run_lane "$simulator" ${REPLAY_LANES[$((s + 1))]}
    # In the background, a child of this shell (the lease's owner), so the unit pass starts at once: a foreground call
    # here moved its start into the moment a group INT reaches the build, and the build then hung on the half-started
    # pass (2 of 8 double-run copies). build-slot.sh prints why when it records nothing.
    "$SCRIPT_DIR/build-slot.sh" hold --slot "${REPLAY_SLOTS[$s]}" --pid "${BG_PIDS[$((${#BG_PIDS[@]} - 1))]}" >/dev/null &
  done
}

# After the integration pass: runs the own simulator's runs, waits for the others, releases the leases and sets
# REPLAY_BUNDLES for the coverage gate: the result bundle of each run that ran, the copied coverage report of each hit.
replay_finish() {
  local i label ran=0
  [ "${#REPLAY_RUN_NAMES[@]}" -gt 0 ] || return 0
  if [ -n "${REPLAY_LANES[0]:-}" ]; then
    run_pid_dir
    replay_run_lane "$SIMULATOR_ID" ${REPLAY_LANES[0]} || exit 1
  fi
  for label in ${REPLAY_LANE_LABELS[@]+"${REPLAY_LANE_LABELS[@]}"}; do bg_wait "$label"; done
  replay_release_simulators
  REPLAY_BUNDLES=()
  for i in "${!REPLAY_RUN_NAMES[@]}"; do
    if [ -n "${REPLAY_RUN_HITS[$i]}" ]; then
      REPLAY_BUNDLES+=("${REPLAY_RUN_HITS[$i]}")
    else
      REPLAY_BUNDLES+=("$(replay_xcresult "$i")")
      ran=$((ran + 1))
    fi
  done
  log "Replay runs passed: $ran run, $((${#REPLAY_RUN_NAMES[@]} - ran)) not run (recorded pass)"
}
