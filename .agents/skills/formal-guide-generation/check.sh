#!/usr/bin/env bash
# M-GUIDE pass L (GuideGeneration.tla): runs TLC on each cfg and records the result, the violated check, distinct
# and generated states, depth and seconds.
#   .agents/skills/formal-guide-generation/check.sh [--edges] [out-dir] [cfg ...]
# Default cfgs: create, resub, upgrade (the decided rules, each must PASS) and codetoday (the code as it is, which
# must be VIOLATED: its result is XFAIL, and a clean pass fails this script so the cfg gets flipped to a must-pass
# when the last fix lands). findings.sh shows each finding of codetoday.cfg as its own counterexample.
# --edges also counts edges: a second run per cfg with VIEW EdgeView and one worker (breadth first), so each edge is
# kept once; edges = distinct views minus initial states. Only for cfgs that pass.
# TLC_WORKERS sets the worker count (default 4, at most 8). CALENDAR_ORACLE, when set to the oracle directory,
# first runs gen-guide-table.py --check, so a stale GuideTable.tla or AnchorShared.tla fails the run.
# Exit codes: 0 every cfg met its expectation, 1 one did not, 2 toolchain missing or not the pinned jar.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SPEC="${SCRIPT_DIR}/GuideGeneration.tla"
PINNED_JAR_SHA256=936a262061c914694dfd669a543be24573c45d5aa0ff20a8b96b23d01e050e88
EDGES=false
if [[ "${1:-}" == --edges ]]; then EDGES=true; shift; fi
OUT_DIR="${1:-${TMPDIR:-/tmp}/formal-guide-generation-out}"
shift || true
CFGS=("$@")
[[ ${#CFGS[@]} -gt 0 ]] || CFGS=(create.cfg resub.cfg upgrade.cfg codetoday.cfg)
WORKERS="${TLC_WORKERS:-4}"
[[ "$WORKERS" =~ ^[0-9]+$ && "$WORKERS" -ge 1 && "$WORKERS" -le 8 ]] || { echo "ERROR: TLC_WORKERS must be 1..8" >&2; exit 2; }

TLA2TOOLS="${TLA2TOOLS:-${HOME}/.local/share/tla/tla2tools.jar}"
JAVA="${JAVA:-$(command -v java || true)}"
[[ -f "$TLA2TOOLS" ]] || { echo "ERROR: tla2tools.jar not found at $TLA2TOOLS (set TLA2TOOLS)" >&2; exit 2; }
{ [[ -n "$JAVA" && -x "$JAVA" ]] && "$JAVA" -version >/dev/null 2>&1; } || { echo "ERROR: no working java (set JAVA)" >&2; exit 2; }
jar_sha="$(shasum -a 256 "$TLA2TOOLS" | cut -d' ' -f1)"
[[ "$jar_sha" == "$PINNED_JAR_SHA256" ]] || { echo "ERROR: $TLA2TOOLS is not the pinned tla2tools.jar 2.19" >&2; exit 2; }

rm -rf "$OUT_DIR"
mkdir -p "$OUT_DIR"
SUMMARY="${OUT_DIR}/summary.md"
failed=0

if [[ -n "${CALENDAR_ORACLE:-}" ]]; then
  set +e
  python3 -I "${SCRIPT_DIR}/gen-guide-table.py" --oracle "$CALENDAR_ORACLE" --check > "${OUT_DIR}/gen-check.log" 2>&1
  gen=$?
  set -e
  cat "${OUT_DIR}/gen-check.log"
  [[ $gen -eq 2 ]] && { echo "ERROR: calendar oracle not found at $CALENDAR_ORACLE" >&2; exit 2; }
  [[ $gen -eq 0 ]] || failed=1
fi

{
  echo "# GuideGeneration check"
  echo
  echo "- Checked at: $(git -C "$SCRIPT_DIR" rev-parse --short HEAD 2>/dev/null || echo unknown)"
  echo "- Java: $("$JAVA" -version 2>&1 | head -1); workers ${WORKERS}"
  echo
  echo "| cfg | result | violated | distinct | generated | depth | seconds | edges | edge seconds |"
  echo "|-----|--------|----------|----------|-----------|-------|---------|-------|--------------|"
} > "$SUMMARY"

run_tlc() { # cfg workers log spec metadir; prints seconds
  local start
  start=$(date +%s)
  set +e
  "$JAVA" -XX:+UseParallelGC -cp "$TLA2TOOLS" tlc2.TLC -config "$1" -metadir "$5" -workers "$2" "$4" > "$3" 2>&1
  set -e
  echo $(( $(date +%s) - start ))
}
distinct() { sed -n 's/.*states generated, \([0-9]*\) distinct states found.*/\1/p' "$1" | tail -1; }
generated() { sed -n 's/^\([0-9]*\) states generated,.*/\1/p' "$1" | tail -1; }
initial() { sed -n 's/^Finished computing initial states: \([0-9]*\) distinct state.*/\1/p' "$1" | tail -1; }
depth() { sed -n 's/^The depth of the complete state graph search is \([0-9]*\)\./\1/p' "$1" | tail -1; }
violated_name() { sed -n -e 's/^Error: Invariant \([A-Za-z0-9_]*\) is violated.*/\1/p' "$1" | head -1; }

for cfg in "${CFGS[@]}"; do
  name="${cfg%.cfg}"
  dir="${OUT_DIR}/${name}"
  mkdir -p "$dir"
  log="${dir}/tlc.log"
  echo "Running TLC ${cfg}..."
  secs=$(run_tlc "${SCRIPT_DIR}/${cfg}" "$WORKERS" "$log" "$SPEC" "${dir}/meta")
  violated="$(violated_name "$log")"
  if grep -q "Model checking completed. No error has been found" "$log"; then outcome=pass
  elif [[ -n "$violated" ]]; then outcome=violated
  else outcome=error; fi
  if [[ "$name" == codetoday ]]; then
    case "$outcome" in
      violated) result=XFAIL ;;
      pass) result=FAIL; echo "  codetoday.cfg passed: every fix has landed, so make it a must-pass cfg" >&2 ;;
      *) result=FAIL ;;
    esac
  else
    case "$outcome" in pass) result=PASS ;; *) result=FAIL ;; esac
  fi
  edges=-; esecs=-
  if $EDGES && [[ "$outcome" == pass ]]; then
    # TLC reads a cfg only from the spec's folder, so the edge run gets a copy of the modules.
    edir="${dir}/edges"
    mkdir -p "$edir"
    cp "${SCRIPT_DIR}"/*.tla "$edir/"
    { cat "${SCRIPT_DIR}/${cfg}"; echo; echo "VIEW EdgeView"; } > "$edir/edges.cfg"
    esecs=$(run_tlc "$edir/edges.cfg" 1 "$edir/edges.log" "$edir/GuideGeneration.tla" "$edir/meta")
    if grep -q "No error has been found" "$edir/edges.log"; then edges=$(( $(distinct "$edir/edges.log") - $(initial "$edir/edges.log") ))
    else result=FAIL; echo "  edge run failed: $edir/edges.log" >&2; fi
  fi
  [[ "$result" == FAIL ]] && failed=1
  echo "| ${cfg} | ${result} | ${violated:--} | $(distinct "$log") | $(generated "$log") | $(depth "$log") | ${secs} | ${edges} | ${esecs} |" >> "$SUMMARY"
  echo "  ${result}: violated ${violated:--}, $(distinct "$log") distinct, $(generated "$log") generated, depth $(depth "$log"), ${secs} s (log ${log})"
  if [[ "$outcome" == error ]]; then grep -E '^Error|^Warning|line [0-9]+' "$log" | head -20 >&2 || tail -20 "$log" >&2; fi
  rm -rf "${dir}/meta" "${dir}/edges/meta"
done

echo
cat "$SUMMARY"
exit "$failed"
