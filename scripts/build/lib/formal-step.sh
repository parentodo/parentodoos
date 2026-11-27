# Sourced by scripts/build/lib/test-passes.sh. The formal scheduler model check (formal-scheduler/check.sh, about
# 13 min with its mutation set) before the test passes, run only when it can judge something new (review r9 of
# fsched-pins, gate speed):
#   - "run_formal_scheduler_step gate": the full merge gate's own step, check-formal-model.js --gate, ran check.sh on
#     this tree just before. Only local-build's --formal-checked-by-gate flag, on the full gate's line in diff-risk.js
#     GATES.full, passes it; nothing in the environment can (review r9b F1);
#   - otherwise check.sh runs when the model's inputs changed since the merge base with dev/build (the skill folder,
#     the files its coverage.txt lists, its fixtures, the TLA+ toolchain pin): check-formal-model.js
#     --reconciler-inputs-changed exits 0 (changed), 3 (unchanged) or anything else (no answer, so it runs). Its
#     FORMAL_POLICY_BASE override is cleared here, so a base exported in the shell cannot move the comparison.
# Needs REPO_DIR (the tree to check), SCRIPT_DIR (scripts/build) and log. Returns 1 when check.sh fails.
run_formal_scheduler_step() {
  local check="$REPO_DIR/.agents/skills/formal-scheduler/check.sh" why rc
  [ -d "$REPO_DIR/.agents/skills/formal-scheduler" ] || return 0
  [ -f "$check" ] || { log "ERROR: $check is missing, so the formal model was not checked. Fix: git checkout dev/build -- .agents/skills/formal-scheduler"; return 1; }
  if [ "${1:-}" = gate ]; then
    log "Formal scheduler verification: skipped, the merge gate's check-formal-model.js --gate step ran check.sh on this tree"
    return 0
  fi
  why=$(env -u FORMAL_POLICY_BASE node "$SCRIPT_DIR/../verify/check-formal-model.js" --reconciler-inputs-changed "$REPO_DIR" 2>&1) && rc=0 || rc=$?
  if [ "$rc" -eq 3 ]; then
    log "Formal scheduler verification: skipped: $why"
    return 0
  fi
  log "Running formal scheduler verification (TLA+ invariants; $why)..."
  if ! bash "$check" > /dev/null 2>&1; then
    log "ERROR: Formal verification gate failed! Check .agents/skills/formal-scheduler/ for details."
    return 1
  fi
  log "Formal verification passed."
}
