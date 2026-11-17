# Sourced by local-build.sh while it parses arguments. --phase picks which steps run; with no
# --phase every step runs, and --skip-tests keeps only app (build, install, launch, audit).

source "$SCRIPT_DIR/lib/ui-test-lock.sh"

ALL_PHASES=(rules functions unit integration ui app)
PHASES=" ${ALL_PHASES[*]} "

select_phases() {
  local list="$1" skip_tests="$2" valid="${ALL_PHASES[*]}" name names
  if [ -n "$list" ] && [ "$skip_tests" = true ]; then
    echo "$LOG_PREFIX ERROR: --skip-tests and --phase conflict; use --phase app" >&2
    return 1
  fi
  [ "$skip_tests" = true ] && list=app
  [ -n "$list" ] || return 0
  PHASES=" "
  IFS=, read -ra names <<< "$list"
  for name in "${names[@]}"; do
    if [ -z "$name" ] || [[ " $valid " != *" $name "* ]]; then
      echo "$LOG_PREFIX ERROR: unknown phase '$name'; valid phases: ${valid// /,}" >&2
      return 1
    fi
    PHASES+="$name "
  done
}

phase_selected() {
  case "$PHASES" in *" $1 "*) return 0 ;; esac
  return 1
}

phases_need_emulators() { phase_selected unit || phase_selected integration || phase_selected ui; }
# run-release-verification.rb takes coverage-summary.json as proof of a whole local build.
phases_all_selected() {
  local name
  for name in "${ALL_PHASES[@]}"; do phase_selected "$name" || return 1; done
}
phases_need_simulator() { phases_need_emulators || { phase_selected app && [ "$DEVICE" = false ]; }; }

# Before preflight and every suite, so a missing precondition refuses before, not after,
# the earlier suites (a hidden Duo window was refused twice after about 10.7 minutes each).
# The window can still close after this probe, so the UI pass keeps its own check.
fail_early_probes() {
  local started=$SECONDS
  if phases_need_emulators && ! (emulator_probe "$REPO_DIR"); then
    log "ERROR: refused before any suite ran ($((SECONDS - started))s): the emulator start would fail for the reason above." >&2
    exit 2
  fi
  if phase_selected ui && ! probe_ui_viewer; then
    log "ERROR: refused before any suite ran ($((SECONDS - started))s): no visible viewer for $SIMULATOR_ID after one prepare. Show its window in Simulator or DeviceHub (unhide, unminimize) and retry." >&2
    exit 2
  fi
  log "Fail-early probes passed ($((SECONDS - started))s)"
}

# Reads the window once. Only when it is missing does it run the UI pass's own prepare, under the
# UI lock, so it refuses nothing that the UI pass would have repaired. If another UI run holds the
# device, the repair is left to the UI pass, which waits for that run.
probe_ui_viewer() {
  local status=0
  node "$SCRIPT_DIR/ui-test-simulator.js" viewer "$SIMULATOR_ID" >/dev/null && return 0
  log "No visible viewer for $SIMULATOR_ID; running the UI pass's prepare once"
  if ! PARENTODO_UI_TEST_WAIT_SECONDS="${PARENTODO_FAIL_EARLY_UI_WAIT_SECONDS:-30}" \
      ui_test_lock_acquire "$SIMULATOR_ID" "local-build fail-early probe"; then
    log "WARN: another UI run holds $SIMULATOR_ID; the UI pass checks the viewer again when its turn comes"
    return 0
  fi
  node "$SCRIPT_DIR/ui-test-simulator.js" prepare "$SIMULATOR_ID" >/dev/null || status=$?
  ui_test_lock_release "$SIMULATOR_ID"
  return "$status"
}
