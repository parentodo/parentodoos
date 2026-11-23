#!/usr/bin/env bash
# Runs TLC on the AnchorReplay cfgs and records distinct states, generated states, depth and seconds per cfg.
#   .agents/skills/formal-anchor-replay/check.sh [out-dir] [cfg ...]     (default: all five cfgs)
# ShiftCore.tla lives in ../formal-date-scheduler and is found through -DTLA-Library.
# Skeleton (design-manchor-v2 build plan step 5): no cfg has an invariant yet, so exit 0 means only that every
# cfg finished its state space without an evaluation error.
# Exit codes: 0 every cfg completed, 1 a cfg failed (error, or no "Model checking completed"), 2 toolchain missing.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SPEC="${SCRIPT_DIR}/AnchorReplay.tla"
LIBRARY="$(cd "${SCRIPT_DIR}/../formal-date-scheduler" && pwd)"
OUT_DIR="${1:-/tmp/formal-anchor-replay-out}"
shift || true
CFGS=("$@")
[[ ${#CFGS[@]} -gt 0 ]] || CFGS=(shift.cfg recalc.cfg shapes.cfg codetoday.cfg liveness.cfg)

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
[[ -f "$TLA2TOOLS" ]] || { echo "ERROR: tla2tools.jar not found at $TLA2TOOLS" >&2; exit 2; }
{ [[ -n "$JAVA" && -x "$JAVA" ]] && "$JAVA" -version >/dev/null 2>&1; } || { echo "ERROR: no working Java (set JAVA)" >&2; exit 2; }
[[ -f "${LIBRARY}/ShiftCore.tla" ]] || { echo "ERROR: ShiftCore.tla not found in ${LIBRARY}" >&2; exit 2; }

rm -rf "$OUT_DIR"
mkdir -p "$OUT_DIR"
SUMMARY="${OUT_DIR}/summary.md"
{
  echo "# AnchorReplay skeleton state counts"
  echo
  echo "- Checked at: $(git -C "$SCRIPT_DIR" rev-parse --short HEAD 2>/dev/null || echo unknown)"
  echo "- Java: $("$JAVA" -version 2>&1 | head -1); workers auto"
  echo
  echo "| cfg | result | distinct | generated | depth | seconds |"
  echo "|-----|--------|----------|-----------|-------|---------|"
} > "$SUMMARY"

failed=0
for cfg in "${CFGS[@]}"; do
  name="${cfg%.cfg}"
  dir="${OUT_DIR}/${name}"
  mkdir -p "${dir}/meta"
  echo "Running TLC ${cfg}..."
  start=$(date +%s)
  set +e
  "$JAVA" -XX:+UseParallelGC "-DTLA-Library=${LIBRARY}" -cp "$TLA2TOOLS" tlc2.TLC \
    -config "${SCRIPT_DIR}/${cfg}" -metadir "${dir}/meta" -workers auto "$SPEC" > "${dir}/tlc.log" 2>&1
  set -e
  secs=$(( $(date +%s) - start ))
  log="${dir}/tlc.log"
  distinct=$(sed -n 's/.*states generated, \([0-9]*\) distinct states found, 0 states left on queue.*/\1/p' "$log" | tail -1)
  generated=$(sed -n 's/^\([0-9]*\) states generated,.*/\1/p' "$log" | tail -1)
  depth=$(sed -n 's/^The depth of the complete state graph search is \([0-9]*\)\./\1/p' "$log" | tail -1)
  if grep -q "Model checking completed. No error has been found" "$log" && [[ -n "$distinct" ]]; then
    result=PASS
  else
    result=FAIL
    failed=1
  fi
  echo "| ${cfg} | ${result} | ${distinct:-?} | ${generated:-?} | ${depth:-?} | ${secs} |" >> "$SUMMARY"
  echo "  ${result}: ${distinct:-?} distinct, ${generated:-?} generated, depth ${depth:-?}, ${secs} s (log ${log})"
  if [[ "$result" == FAIL ]]; then grep -E '^Error|^Warning|line [0-9]+' "$log" | head -20 >&2 || tail -20 "$log" >&2; fi
done

echo
cat "$SUMMARY"
exit "$failed"
