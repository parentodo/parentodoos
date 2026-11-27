#!/usr/bin/env bash
# Formal verification of RescheduleCoordinator notification lifecycle invariants.
#
# Self-contained: runs TLC directly from tla2tools.jar. No external pstack/statechart
# dependency (the previous wrapper script referenced a path outside this repo that
# no longer exists, which made this check fail-open into "blocked").
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SPEC="${SCRIPT_DIR}/RescheduleCoordinator.tla"
CFG="${SCRIPT_DIR}/RescheduleCoordinator.cfg"
OUT_DIR="${1:-/tmp/formal-scheduler-out}"
LOG="${OUT_DIR}/tlc.log"
REPORT="${OUT_DIR}/report.md"

TLA2TOOLS="${TLA2TOOLS:-/Applications/TLA+ Toolbox.app/Contents/Eclipse/tla2tools.jar}"
JAVA="${JAVA:-/opt/homebrew/Cellar/openjdk@17/17.0.17/libexec/openjdk.jdk/Contents/Home/bin/java}"

if [[ ! -f "$TLA2TOOLS" ]]; then
  echo "ERROR: tla2tools.jar not found at $TLA2TOOLS" >&2
  exit 2
fi
if [[ ! -x "$JAVA" ]]; then
  echo "ERROR: Java not found at $JAVA" >&2
  exit 2
fi

rm -rf "$OUT_DIR"
mkdir -p "$OUT_DIR/meta"

echo "Running TLA+ Model Checker on RescheduleCoordinator..."
echo "  spec:   $SPEC"
echo "  config: $CFG"

set +e
"$JAVA" -XX:+UseParallelGC -cp "$TLA2TOOLS" tlc2.TLC \
  -config "$CFG" \
  -metadir "$OUT_DIR/meta" \
  -workers auto \
  "$SPEC" 2>&1 | tee "$LOG"
set -e

STATES=$(sed -n 's/.*states generated, \([0-9]*\) distinct states found.*/\1/p' "$LOG" | tail -1)
GENERATED=$(sed -n 's/^\([0-9]*\) states generated,.*/\1/p' "$LOG" | tail -1)
DEPTH=$(sed -n 's/^The depth of the complete state graph search is \([0-9]*\)\./\1/p' "$LOG" | tail -1)
INVARIANTS=$(sed -n '/^INVARIANTS/,/^[A-Z_]*$\|^CHECK_/p' "$CFG" \
  | grep -E '^[[:space:]]+[A-Za-z][A-Za-z0-9_]*$' \
  | sed 's/^[[:space:]]*//' | paste -sd',' - | sed 's/,/, /g')

if grep -q "No error has been found" "$LOG"; then
  STATUS="PASS"
  EXIT=0
else
  STATUS="FAIL"
  EXIT=1
fi

{
  echo "# RescheduleCoordinator formal verification: ${STATUS}"
  echo
  echo "- Checked at: $(git -C "$SCRIPT_DIR" rev-parse --short HEAD 2>/dev/null || echo 'unknown')"
  echo "- Distinct states found: ${STATES:-?} (generated: ${GENERATED:-?}, depth: ${DEPTH:-?})"
  echo "- Invariants: ${INVARIANTS:-?}"
  echo
  if [[ "$STATUS" == "PASS" ]]; then
    echo "All invariants hold across every explored interleaving, including partially"
    echo "applied (session-generation aborted) reconciles."
  else
    echo "## Invariant violated"
    echo
    echo "Shortest counterexample trace (the last state before the violation is the root cause):"
    echo '```'
    sed -n '/Error: Invariant .* is violated/,$p' "$LOG" | sed -n '1,80p'
    echo '```'
  fi
  echo
  echo "Full TLC output: \`${LOG}\`"
} > "$REPORT"

echo
echo "TLC finished: ${STATUS}"
echo "Report: ${REPORT}"
cat "$REPORT"
exit "$EXIT"
