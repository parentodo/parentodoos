#!/usr/bin/env bash
# Formal verification of the autopilot issue loop and the merge train
# (docs/plans/process/autopilot-merge-train-2026-12-03.md), in AutopilotTrain.tla.
#
# Two passes:
#   safety   - every reachable interleaving of claim, lane, review, train add, gate, review
#              and land, with the failure, lease and conflict paths
#   liveness - under weak fairness, every queued issue claims, every claimed issue resolves
#              to landed or blocked, and every blocked issue is escalated
# mutations.sh proves each safety invariant can fail.
#
# Self-contained: runs TLC directly from the pinned tla2tools.jar. TLC_WORKERS caps the
# workers (default auto), for a Mac other lanes share. Each pass gets its own java.io.tmpdir.
#   .agents/skills/formal-autopilot/check.sh [--cfg safety|liveness] [OUT_DIR]
# Exit codes:
#   0 every selected pass holds
#   1 a selected pass is not a clean pass: a violated invariant or property, or a TLC error
#     (report.md names the pass and carries the failure)
#   2 toolchain missing or not the pinned jar (report as blocked, do not claim verification)
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SPEC="${SCRIPT_DIR}/AutopilotTrain.tla"
OUT_DIR=/tmp/formal-autopilot-out
ONLY=

while [[ $# -gt 0 ]]; do
  case "$1" in
    --cfg)
      [[ $# -ge 2 ]] || { echo "--cfg needs a pass name (safety or liveness)" >&2; exit 2; }
      ONLY="$2"
      shift
      ;;
    -*) echo "unknown option $1" >&2; exit 2 ;;
    *) OUT_DIR="$1" ;;
  esac
  shift
done

# The pinned jar and the Java and jar lookup: scripts/verify/lib/tla-toolchain.sh.
TLA_TOOLCHAIN="${TLA_TOOLCHAIN:-${SCRIPT_DIR}/../../../scripts/verify/lib/tla-toolchain.sh}"
[[ -f "$TLA_TOOLCHAIN" ]] || { echo "ERROR: the TLA+ toolchain file is missing at $TLA_TOOLCHAIN (set TLA_TOOLCHAIN)" >&2; exit 2; }
# shellcheck source=../../../scripts/verify/lib/tla-toolchain.sh
source "$TLA_TOOLCHAIN"
find_jar
find_java

if [[ ! -f "$TLA2TOOLS" ]]; then
  echo "ERROR: tla2tools.jar not found at $TLA2TOOLS" >&2
  exit 2
fi
if ! sha="$(jar_sha256)"; then
  echo "ERROR: cannot hash $TLA2TOOLS (shasum is missing or failed); the pinned jar cannot be checked" >&2
  exit 2
fi
if [[ "$sha" != "$PINNED_JAR_SHA256" ]]; then
  echo "ERROR: $TLA2TOOLS is not the pinned tla2tools.jar (sha256 $sha, expected $PINNED_JAR_SHA256)" >&2
  exit 2
fi
if [[ -z "$JAVA" || ! -x "$JAVA" ]] || ! "$JAVA" -version >/dev/null 2>&1; then
  echo "ERROR: no working Java (set JAVA); tried ${JAVA:-java on PATH, ~/.local/bin/java and the Homebrew openjdk@17 path}" >&2
  exit 2
fi

cfg_for() {
  case "$1" in
    safety) echo "${SCRIPT_DIR}/AutopilotSafety.cfg" ;;
    liveness) echo "${SCRIPT_DIR}/AutopilotLiveness.cfg" ;;
    *) echo "" ;;
  esac
}

rm -rf "$OUT_DIR"
mkdir -p "$OUT_DIR"
COMBINED_LOG="${OUT_DIR}/tlc.log"
: > "$COMBINED_LOG"
REPORT="${OUT_DIR}/report.md"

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
  local code=$?
  set -e
  echo "tlc-exit=$code" >> "$log"
  {
    echo "===== ${name} pass: ${cfg} ====="
    grep -E '^(Progress|[0-9][0-9,]* states generated|The depth of|Model checking completed|Error:)' "$log" || true
    echo
  } >> "$COMBINED_LOG"
}

pass_status() {
  if grep -q "No error has been found" "$1" && grep -q '^tlc-exit=0$' "$1"; then echo PASS; else echo FAIL; fi
}
pass_count() {
  sed -n 's/.* \([0-9][0-9,]*\) distinct states found.*/\1/p' "$1" | tail -1
}
pass_generated() {
  sed -n 's/^\([0-9][0-9,]*\) states generated,.*/\1/p' "$1" | tail -1
}
pass_depth() {
  sed -n 's/^The depth of the complete state graph search is \([0-9]*\)\..*/\1/p' "$1" | tail -1
}

PASSES=()
if [[ -z "$ONLY" ]]; then
  PASSES=(safety liveness)
else
  cfg="$(cfg_for "$ONLY")"
  [[ -n "$cfg" ]] || { echo "unknown pass '$ONLY' (safety or liveness)" >&2; exit 2; }
  PASSES=("$ONLY")
fi

STATUS=PASS
EXIT=0
SUMMARY=()
for name in ${PASSES[@]+"${PASSES[@]}"}; do
  cfg="$(cfg_for "$name")"
  run_pass "$name" "$cfg"
  log="${OUT_DIR}/${name}/tlc.log"
  st="$(pass_status "$log")"
  SUMMARY+=("$name $st")
  if [[ "$st" != PASS ]]; then STATUS=FAIL; EXIT=1; fi
done

{
  echo "# AutopilotTrain formal verification: ${STATUS}"
  echo
  echo "- Checked at: $(git -C "$SCRIPT_DIR" rev-parse --short HEAD 2>/dev/null || echo 'unknown')"
  echo "- Passes: ${SUMMARY[*]}"
  echo
  for name in ${PASSES[@]+"${PASSES[@]}"}; do
    log="${OUT_DIR}/${name}/tlc.log"
    cfg="$(cfg_for "$name")"
    echo "## ${name} pass: $(pass_status "$log")"
    echo
    echo "- Distinct states found: $(pass_count "$log" || echo '?') (generated: $(pass_generated "$log" || echo '?'), depth: $(pass_depth "$log" || echo '?'))"
    echo "- Invariants/properties: $(awk '/^(INVARIANTS|PROPERTIES)$/ { inlist = 1; next } /^CHECK_/ { inlist = 0 } inlist && /^[ \t]+[A-Za-z]/ { gsub(/^[ \t]+/, ""); print }' "$cfg" | paste -sd',' - | sed 's/,/, /g')"
    echo
  done
  FAILING=""
  for name in ${PASSES[@]+"${PASSES[@]}"}; do
    [[ -z "$FAILING" ]] && [[ "$(pass_status "${OUT_DIR}/${name}/tlc.log")" == FAIL ]] && FAILING="${OUT_DIR}/${name}/tlc.log"
  done
  if [[ -n "$FAILING" ]]; then
    echo "## Violated"
    echo
    echo "Failing pass log: \`${FAILING}\`"
    echo
    echo "Counterexample (the last state before the violation is the root cause):"
    echo '```'
    if grep -qE 'Error: (Invariant .* is violated|Temporal properties were violated)' "$FAILING"; then
      awk '/Error: (Invariant .* is violated|Temporal properties were violated)/ { found = 1 } found' "$FAILING" | sed -n '1,100p'
    else
      tail -40 "$FAILING"
    fi
    echo '```'
    echo
  elif [[ -z "$ONLY" ]]; then
    echo "Every invariant holds in every explored interleaving. Every liveness property holds"
    echo "under weak fairness on every step, with strong fairness on lane start."
    echo
  else
    echo "The selected ${ONLY} pass holds."
    echo
  fi
  echo "Combined TLC pass summaries: \`${COMBINED_LOG}\` (per pass: \`${OUT_DIR}/<pass>/tlc.log\`)"
} > "$REPORT"

echo
echo "TLC finished: ${STATUS}"
echo "Report: ${REPORT}"
cat "$REPORT"
exit "$EXIT"
