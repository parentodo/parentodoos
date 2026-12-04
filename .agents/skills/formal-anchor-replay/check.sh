#!/usr/bin/env bash
# Runs TLC on the AnchorReplay cfgs and records the result, distinct and generated states, depth and seconds.
#   .agents/skills/formal-anchor-replay/check.sh [out-dir] [cfg ...]
# Default cfgs: shift, recalc, shapes, liveness (the four decided cfgs, each must PASS) and codetoday (the
# code as it is, which must be VIOLATED: its result is XFAIL, and a clean pass fails this script so the cfg
# gets flipped to a must-pass when the last fix lands).
# ShiftCore.tla lives in ../formal-date-scheduler and is found through -DTLA-Library (ANCHOR_LIBRARY overrides,
# for mutations.sh's copies). TLC_WORKERS sets the worker count (default 4).
# Exit codes: 0 every cfg met its expectation, 1 one did not, 2 toolchain missing.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SPEC="${SCRIPT_DIR}/AnchorReplay.tla"
LIBRARY="${ANCHOR_LIBRARY:-$(cd "${SCRIPT_DIR}/../formal-date-scheduler" 2>/dev/null && pwd || true)}"
WORKERS="${TLC_WORKERS:-4}"
OUT_DIR="${1:-/tmp/formal-anchor-replay-out}"
shift || true
CFGS=("$@")
[[ ${#CFGS[@]} -gt 0 ]] || CFGS=(shift.cfg recalc.cfg shapes.cfg liveness.cfg codetoday.cfg)

# The pinned jar and the Java and jar lookup: scripts/verify/lib/tla-toolchain.sh (TLA_TOOLCHAIN when run from a copy,
# which mutations.sh exports).
TLA_TOOLCHAIN="${TLA_TOOLCHAIN:-${SCRIPT_DIR}/../../../scripts/verify/lib/tla-toolchain.sh}"
[[ -f "$TLA_TOOLCHAIN" ]] || { echo "ERROR: the TLA+ toolchain file is missing at $TLA_TOOLCHAIN (set TLA_TOOLCHAIN)" >&2; exit 2; }
# shellcheck source=../../../scripts/verify/lib/tla-toolchain.sh
source "$TLA_TOOLCHAIN"
find_jar
[[ -f "$TLA2TOOLS" ]] || { echo "ERROR: tla2tools.jar not found at $TLA2TOOLS" >&2; exit 2; }
[[ "$(jar_sha256)" == "$PINNED_JAR_SHA256" ]] || { echo "ERROR: $TLA2TOOLS is not the pinned tla2tools.jar (sha256 $(jar_sha256), expected $PINNED_JAR_SHA256)" >&2; exit 2; }
find_java
{ [[ -n "$JAVA" && -x "$JAVA" ]] && "$JAVA" -version >/dev/null 2>&1; } || { echo "ERROR: no working Java (set JAVA); tried ${JAVA:-java on PATH, ~/.local/bin/java and the Homebrew openjdk@17 path}" >&2; exit 2; }
[[ -n "$LIBRARY" && -f "${LIBRARY}/ShiftCore.tla" ]] || { echo "ERROR: ShiftCore.tla not found (set ANCHOR_LIBRARY)" >&2; exit 2; }

rm -rf "$OUT_DIR"
mkdir -p "$OUT_DIR"
SUMMARY="${OUT_DIR}/summary.md"
{
  echo "# AnchorReplay check"
  echo
  echo "- Checked at: $(git -C "$SCRIPT_DIR" rev-parse --short HEAD 2>/dev/null || echo unknown)"
  echo "- Java: $("$JAVA" -version 2>&1 | sed -n 1p); workers ${WORKERS}"
  echo
  echo "| cfg | result | violated | distinct | generated | depth | seconds |"
  echo "|-----|--------|----------|----------|-----------|-------|---------|"
} > "$SUMMARY"

# The name TLC reports as violated: "Invariant X is violated", "Action property X is violated",
# or "Temporal properties were violated" (liveness).
violated_name() {
  local log="$1"
  sed -n -e 's/^Error: Invariant \([A-Za-z0-9_]*\) is violated.*/\1/p' \
         -e 's/^Error: Action property \([A-Za-z0-9_]*\) is violated.*/\1/p' "$log" | sed -n 1p
  if grep -q '^Error: Temporal properties were violated' "$log"; then echo temporal; fi
}

failed=0
for cfg in "${CFGS[@]}"; do
  name="${cfg%.cfg}"
  dir="${OUT_DIR}/${name}"
  mkdir -p "${dir}/meta"
  echo "Running TLC ${cfg}..."
  start=$(date +%s)
  set +e
  "$JAVA" -XX:+UseParallelGC "-DTLA-Library=${LIBRARY}" -cp "$TLA2TOOLS" tlc2.TLC \
    -config "${SCRIPT_DIR}/${cfg}" -metadir "${dir}/meta" -workers "$WORKERS" "$SPEC" > "${dir}/tlc.log" 2>&1
  set -e
  secs=$(( $(date +%s) - start ))
  log="${dir}/tlc.log"
  distinct=$(sed -n 's/.*states generated, \([0-9]*\) distinct states found.*/\1/p' "$log" | tail -1)
  generated=$(sed -n 's/^\([0-9]*\) states generated,.*/\1/p' "$log" | tail -1)
  depth=$(sed -n 's/^The depth of the complete state graph search is \([0-9]*\)\./\1/p' "$log" | tail -1)
  violated="$(violated_name "$log" | sed -n 1p)"
  if grep -q "Model checking completed. No error has been found" "$log"; then
    outcome=pass
  elif [[ -n "$violated" ]]; then
    outcome=violated
  else
    outcome=error
  fi
  if [[ "$name" == codetoday ]]; then
    case "$outcome" in
      violated) result=XFAIL ;;
      pass) result=FAIL; echo "  codetoday.cfg passed: every fix has landed, so make it a must-pass cfg" >&2 ;;
      *) result=FAIL ;;
    esac
  else
    case "$outcome" in pass) result=PASS ;; *) result=FAIL ;; esac
  fi
  if [[ "$result" == FAIL ]]; then failed=1; fi
  echo "| ${cfg} | ${result} | ${violated:--} | ${distinct:-?} | ${generated:-?} | ${depth:-?} | ${secs} |" >> "$SUMMARY"
  echo "  ${result}: violated ${violated:--}, ${distinct:-?} distinct, ${generated:-?} generated, depth ${depth:-?}, ${secs} s (log ${log})"
  if [[ "$outcome" == error ]]; then
    error_lines="$(grep -E '^Error|^Warning|line [0-9]+' "$log" || true)"
    if [[ -n "$error_lines" ]]; then sed -n 1,20p <<<"$error_lines" >&2; else tail -20 "$log" >&2; fi
  fi
done

echo
cat "$SUMMARY"
exit "$failed"
