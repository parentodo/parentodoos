#!/usr/bin/env bash
# SyncScheduler (M-SYNC) plan step 1: the measured gate on TwoParents with the code today (FIX = {}).
#   .agents/skills/formal-sync-scheduler/check.sh [out-dir]
# The codetoday model must stop on one of the invariants today's code is known to break in this scenario
# (I1 ApplyAtMostOnce, N3 ReportedOutcomeMatchesServer, I12 RefusalReportedByCause, I15 RevertTakesMissedShift).
# A run that ends with no violation fails: the model could then not see the defects.
# Exit codes: 0 gate met, 1 gate not met (no violation, another invariant, or an error), 2 toolchain missing.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SPEC="${SCRIPT_DIR}/SyncScheduler.tla"
CFG="${SCRIPT_DIR}/TwoParents.cfg"
OUT_DIR="${1:-/tmp/formal-sync-scheduler-out}"
LOG="${OUT_DIR}/tlc.log"
EXPECTED="ApplyAtMostOnce ReportedOutcomeMatchesServer RefusalReportedByCause RevertTakesMissedShift"

if [[ -z "${TLA2TOOLS:-}" ]]; then
  for candidate in "${HOME}/.local/share/tla/tla2tools.jar" "/Applications/TLA+ Toolbox.app/Contents/Eclipse/tla2tools.jar"; do
    if [[ -f "$candidate" ]]; then TLA2TOOLS="$candidate"; break; fi
  done
  TLA2TOOLS="${TLA2TOOLS:-${HOME}/.local/share/tla/tla2tools.jar}"
fi
if [[ -z "${JAVA:-}" ]]; then
  for candidate in "$(command -v java || true)" /opt/homebrew/Cellar/openjdk@17/17.0.17/libexec/openjdk.jdk/Contents/Home/bin/java; do
    if [[ -n "$candidate" && -x "$candidate" ]] && "$candidate" -version >/dev/null 2>&1; then JAVA="$candidate"; break; fi
  done
fi
JAVA="${JAVA:-}"
if [[ ! -f "$TLA2TOOLS" ]]; then
  echo "ERROR: tla2tools.jar not found at $TLA2TOOLS" >&2
  exit 2
fi
if [[ -z "$JAVA" || ! -x "$JAVA" ]] || ! "$JAVA" -version >/dev/null 2>&1; then
  echo "ERROR: no working Java (set JAVA)" >&2
  exit 2
fi

rm -rf "$OUT_DIR"
mkdir -p "${OUT_DIR}/meta"
start=$(date +%s)
set +e
"$JAVA" -Xmx${TLC_XMX:-6g} -XX:+UseParallelGC -cp "$TLA2TOOLS" tlc2.TLC \
  -config "$CFG" -metadir "${OUT_DIR}/meta" -workers "${TLC_WORKERS:-4}" "$SPEC" > "$LOG" 2>&1
set -e
secs=$(( $(date +%s) - start ))

violated=$(sed -n 's/^Error: Invariant \([A-Za-z0-9_]*\) is violated\./\1/p' "$LOG" | head -1)
distinct=$(sed -n 's/.*states generated, \([0-9]*\) distinct states found.*/\1/p' "$LOG" | tail -1)
depth=$(grep -c '^State [0-9]*:' "$LOG" || true)
echo "SyncScheduler TwoParents codetoday: ${secs} s, ${distinct:-?} distinct states, trace depth ${depth}, violated: ${violated:-none}"
echo "Log: $LOG"
if [[ -n "$violated" ]] && [[ " $EXPECTED " == *" $violated "* ]]; then
  echo "GATE: met (stops on $violated, a defect of today's code)"
  exit 0
fi
echo "GATE: not met (expected one of: $EXPECTED)" >&2
sed -n '/^Error:/,$p' "$LOG" | head -40 >&2
exit 1
