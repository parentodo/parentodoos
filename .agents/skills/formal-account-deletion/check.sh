#!/usr/bin/env bash
# Runs TLC on the AccountDeletion cfgs and records the result, distinct and generated states, depth and seconds.
#   .agents/skills/formal-account-deletion/check.sh [out-dir] [cfg ...]
# Two modules: chunk*.cfg check LifecycleChunk.tla, every other cfg checks AccountDeletion.tla (spec_of).
# Default cfgs: single, race, twodb, liveness, chunk, chunk-live, chunk-superseded (the seven decided cfgs, each
# must PASS), then reach-race, reach-resume, reach-stray (the replay seeds' states) and chunk-known-gap (a known gap
# in the code), which must be VIOLATED on the one invariant they list: their result is XFAIL, and a clean pass of
# one of them fails this script.
# TLC_WORKERS sets the worker count (default 4).
# Exit codes: 0 every cfg met its expectation, 1 one did not, 2 toolchain missing.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
spec_of() { case "$1" in chunk*) echo "${SCRIPT_DIR}/LifecycleChunk.tla" ;; *) echo "${SCRIPT_DIR}/AccountDeletion.tla" ;; esac; }
WORKERS="${TLC_WORKERS:-4}"
OUT_DIR="${1:-/tmp/formal-account-deletion-out}"
shift || true
CFGS=("$@")
[[ ${#CFGS[@]} -gt 0 ]] || CFGS=(single.cfg race.cfg twodb.cfg liveness.cfg chunk.cfg chunk-live.cfg chunk-superseded.cfg reach-race.cfg reach-resume.cfg reach-stray.cfg chunk-known-gap.cfg)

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

rm -rf "$OUT_DIR"
mkdir -p "$OUT_DIR"
SUMMARY="${OUT_DIR}/summary.md"
{
  echo "# AccountDeletion check"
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

# The one invariant a must-be-violated cfg lists.
expected_violation() { awk '/^INVARIANTS/{on=1; next} /^[^ \t]/{on=0} on && NF == 1 {print $1; exit}' "$1"; }

failed=0
for cfg in "${CFGS[@]}"; do
  name="${cfg%.cfg}"
  dir="${OUT_DIR}/${name}"
  mkdir -p "${dir}/meta"
  echo "Running TLC ${cfg}..."
  start=$(date +%s)
  set +e
  "$JAVA" -XX:+UseParallelGC -cp "$TLA2TOOLS" tlc2.TLC \
    -config "${SCRIPT_DIR}/${cfg}" -metadir "${dir}/meta" -workers "$WORKERS" "$(spec_of "$cfg")" > "${dir}/tlc.log" 2>&1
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
  case "$name" in
    reach-*|chunk-known-*)
      expected="$(expected_violation "${SCRIPT_DIR}/${cfg}")"
      if [[ "$outcome" == violated && "$violated" == "$expected" ]]; then
        result=XFAIL
      else
        result=FAIL
        if [[ "$outcome" == pass ]]; then
          echo "  ${cfg} passed, but ${expected} must be violated: its state is no longer a model behaviour" >&2
        fi
      fi ;;
    *)
      case "$outcome" in pass) result=PASS ;; *) result=FAIL ;; esac ;;
  esac
  if [[ "$result" == FAIL ]]; then failed=1; fi
  echo "| ${cfg} | ${result} | ${violated:--} | ${distinct:-?} | ${generated:-?} | ${depth:-?} | ${secs} |" >> "$SUMMARY"
  echo "  ${result}: violated ${violated:--}, ${distinct:-?} distinct, ${generated:-?} generated, depth ${depth:-?}, ${secs} s (log ${log})"
  if [[ "$outcome" == error ]]; then grep -E '^Error|^Warning|line [0-9]+' "$log" | sed -n 1,20p >&2 || tail -20 "$log" >&2; fi
done

echo
cat "$SUMMARY"
exit "$failed"
