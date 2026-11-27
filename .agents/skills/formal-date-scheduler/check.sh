#!/usr/bin/env bash
# Formal verification of the schedule shift rules and custom selection resolution.
#
# One TLA+ module, two passes:
#   core      - complete, revert, solo and chain shift with the no-past-window refusal
#   selection - custom selection resolution (lifecycle-selection.js)
# mutations.sh proves each invariant can fail; export-traces.sh writes the TLC traces the replay tests read.
#
# Self-contained: runs TLC directly from tla2tools.jar. TLC_WORKERS caps the TLC workers (default auto), for a Mac other
# lanes share. Each pass gets its own java.io.tmpdir, so a concurrent TLC run cannot delete the standard modules this
# one extracted (review formal-sg-r2, nit 1). Exit codes:
#   0 all invariants hold in both passes
#   1 an invariant is violated (report.md names the failing pass and trace)
#   2 toolchain missing (report as blocked, do not claim verification)
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SPEC="${SCRIPT_DIR}/FuzzyDateScheduler.tla"
CORE_CFG="${SCRIPT_DIR}/FuzzyDateScheduler.cfg"
SELECTION_CFG="${SCRIPT_DIR}/SelectionResolver.cfg"
OUT_DIR="${1:-/tmp/formal-date-scheduler-out}"
REPORT="${OUT_DIR}/report.md"
COMBINED_LOG="${OUT_DIR}/tlc.log"

# tla2tools.jar: $TLA2TOOLS, else ~/.local/share/tla/tla2tools.jar, else the TLA+ Toolbox copy.
if [[ -z "${TLA2TOOLS:-}" ]]; then
  for candidate in "${HOME}/.local/share/tla/tla2tools.jar" "/Applications/TLA+ Toolbox.app/Contents/Eclipse/tla2tools.jar"; do
    if [[ -f "$candidate" ]]; then TLA2TOOLS="$candidate"; break; fi
  done
  TLA2TOOLS="${TLA2TOOLS:-${HOME}/.local/share/tla/tla2tools.jar}"
fi
# Java: $JAVA, else java on PATH, else the Homebrew openjdk@17 path this script used first. A candidate counts only
# when "java -version" runs: macOS ships a /usr/bin/java stub that exits non-zero when no JDK is installed.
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
  echo "ERROR: no working Java (set JAVA); tried ${JAVA:-java on PATH and the Homebrew openjdk@17 path}" >&2
  exit 2
fi

rm -rf "$OUT_DIR"
mkdir -p "$OUT_DIR"
: > "$COMBINED_LOG"

run_pass() {
  local name="$1" cfg="$2"
  local dir="${OUT_DIR}/${name}"
  local log="${dir}/tlc.log"
  mkdir -p "${dir}/meta" "${dir}/tmp"
  echo "Running TLC ${name} pass..."
  echo "  spec:   $SPEC"
  echo "  config: $cfg"
  set +e
  "$JAVA" -XX:+UseParallelGC -Djava.io.tmpdir="${dir}/tmp" -cp "$TLA2TOOLS" tlc2.TLC \
    -config "$cfg" \
    -metadir "${dir}/meta" \
    -workers "${TLC_WORKERS:-auto}" \
    "$SPEC" > "$log" 2>&1
  set -e
  {
    echo "===== ${name} pass: ${cfg} ====="
    grep -E '^(Progress|[0-9]+ states generated|The depth of|Model checking completed|Error: Invariant)' "$log" || true
    echo
  } >> "$COMBINED_LOG"
}

pass_status() {
  if grep -q "No error has been found" "$1"; then echo PASS; else echo FAIL; fi
}
pass_count() {
  sed -n 's/.*states generated, \([0-9]*\) distinct states found.*/\1/p' "$1" | tail -1
}
pass_generated() {
  sed -n 's/^\([0-9]*\) states generated,.*/\1/p' "$1" | tail -1
}
pass_depth() {
  sed -n 's/^The depth of the complete state graph search is \([0-9]*\)\./\1/p' "$1" | tail -1
}
pass_invariants() {
  sed -n '/^INVARIANTS/,/^CHECK_/p' "$1" \
    | grep -E '^[[:space:]]+[A-Za-z][A-Za-z0-9_]*$' \
    | sed 's/^[[:space:]]*//' | paste -sd',' - | sed 's/,/, /g'
}

run_pass core "$CORE_CFG"
run_pass selection "$SELECTION_CFG"

CORE_LOG="${OUT_DIR}/core/tlc.log"
SELECTION_LOG="${OUT_DIR}/selection/tlc.log"
CORE_STATUS=$(pass_status "$CORE_LOG")
SELECTION_STATUS=$(pass_status "$SELECTION_LOG")

if [[ "$CORE_STATUS" == PASS && "$SELECTION_STATUS" == PASS ]]; then
  STATUS="PASS"
  EXIT=0
else
  STATUS="FAIL"
  EXIT=1
fi

{
  echo "# FuzzyDateScheduler formal verification: ${STATUS}"
  echo
  echo "- Checked at: $(git -C "$SCRIPT_DIR" rev-parse --short HEAD 2>/dev/null || echo 'unknown')"
  echo "- Passes: core ${CORE_STATUS}, selection ${SELECTION_STATUS}"
  echo
  echo "## Core pass: ${CORE_STATUS}"
  echo
  echo "- Distinct states found: $(pass_count "$CORE_LOG" || echo '?') (generated: $(pass_generated "$CORE_LOG" || echo '?'), depth: $(pass_depth "$CORE_LOG" || echo '?'))"
  echo "- Invariants: $(pass_invariants "$CORE_CFG" || echo '?')"
  echo
  echo "## Selection pass: ${SELECTION_STATUS}"
  echo
  echo "- Distinct states found: $(pass_count "$SELECTION_LOG" || echo '?') (generated: $(pass_generated "$SELECTION_LOG" || echo '?'), depth: $(pass_depth "$SELECTION_LOG" || echo '?'))"
  echo "- Invariants: $(pass_invariants "$SELECTION_CFG" || echo '?')"
  echo
  FAILING_LOG=""
  if [[ "$CORE_STATUS" == FAIL ]]; then FAILING_LOG="$CORE_LOG"; fi
  if [[ "$CORE_STATUS" != FAIL && "$SELECTION_STATUS" == FAIL ]]; then FAILING_LOG="$SELECTION_LOG"; fi
  if [[ -n "$FAILING_LOG" ]]; then
    echo "## Invariant violated"
    echo
    echo "Failing pass log: \`${FAILING_LOG}\`"
    echo
    echo "Shortest counterexample trace (the last state before the violation is the root cause):"
    echo '```'
    if grep -q 'Error: Invariant .* is violated' "$FAILING_LOG"; then
      sed -n '/Error: Invariant .* is violated/,$p' "$FAILING_LOG" | sed -n '1,80p'
    else
      tail -40 "$FAILING_LOG"
    fi
    echo '```'
    echo
  elif [[ "$STATUS" == PASS ]]; then
    echo "All invariants hold across every explored interleaving of complete, revert,"
    echo "solo shift and chain shift (refusals included), and every selection input."
    echo
  fi
  echo "Combined TLC pass summaries: \`${COMBINED_LOG}\` (per pass: \`${CORE_LOG}\`, \`${SELECTION_LOG}\`)"
} > "$REPORT"

echo
echo "TLC finished: ${STATUS}"
echo "Report: ${REPORT}"
cat "$REPORT"
exit "$EXIT"
