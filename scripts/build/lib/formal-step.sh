# Sourced by scripts/build/lib/test-passes.sh. The formal scheduler model check (formal-scheduler/check.sh, about
# 13 min with its mutation set) before the test passes, run only when it can judge something new (review r9 of
# fsched-pins, gate speed):
#   - the full merge gate's own step, node scripts/verify/check-formal-model.js --gate, ran check.sh on this tree
#     just before, and sets FORMAL_RECONCILER_GATE_RAN=1 on its local-build line (diff-risk.js GATES.full);
#   - otherwise check.sh runs when the model's inputs changed since the merge base with dev/build (the skill folder,
#     the files its coverage.txt lists, its fixtures, the TLA+ toolchain pin): check-formal-model.js
#     --reconciler-inputs-changed exits 0 (changed), 3 (unchanged) or anything else (no answer, so it runs).
# Needs REPO_DIR (the tree to check), SCRIPT_DIR (scripts/build) and log. Returns 1 when check.sh fails.
run_formal_scheduler_step() {
  local check="$REPO_DIR/.agents/skills/formal-scheduler/check.sh" why rc
  [ -x "$check" ] || return 0
  if [ "${FORMAL_RECONCILER_GATE_RAN:-}" = 1 ]; then
    log "Formal scheduler verification: skipped, the merge gate's check-formal-model.js --gate step ran check.sh on this tree"
    return 0
  fi
  why=$(node "$SCRIPT_DIR/../verify/check-formal-model.js" --reconciler-inputs-changed "$REPO_DIR" 2>&1) && rc=0 || rc=$?
  if [ "$rc" -eq 3 ]; then
    log "Formal scheduler verification: skipped: $why"
    return 0
  fi
  log "Running formal scheduler verification (TLA+ invariants; $why)..."
  if ! "$check" > /dev/null 2>&1; then
    log "ERROR: Formal verification gate failed! Check .agents/skills/formal-scheduler/ for details."
    return 1
  fi
  log "Formal verification passed."
}
