#!/usr/bin/env bash
# Formal verification of RescheduleCoordinator notification rescheduling (RescheduleCoordinator.tla).
#
# Runs TLC on every cfg of a set in expected.txt and requires each verdict to match: "pass", or the invariant TLC
# must name. A cfg that expects an invariant pins a defect of today's code; it fails this check when it passes,
# names another invariant, or stops on an error or the timeout.
#   check.sh [--fast | --deep | --all] [--cfg NAME]... [OUT_DIR]   default --fast, OUT_DIR /tmp/formal-scheduler-out
#   check.sh --run CFG WORKERS LOG                                   one TLC run of this folder's spec (mutations.sh)
#   check.sh --toolchain                                             only find Java and the pinned jar
#   check.sh --manifest                                              only regenerate the cfgs and compare (gen-cfgs.js), no TLC
# Exit codes: 0 every verdict as expected.txt, 1 a verdict differs, 2 toolchain missing or not the pinned jar
# (report as blocked, do not claim verification).
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SPEC="${SCRIPT_DIR}/RescheduleCoordinator.tla"
EXPECTED="${SCRIPT_DIR}/expected.txt"
TLC_TIMEOUT="${FSCHED_TLC_TIMEOUT:-900}"
# The pinned jar and the Java and jar lookup: scripts/verify/lib/tla-toolchain.sh (TLA_TOOLCHAIN when run from a copy).
TLA_TOOLCHAIN="${TLA_TOOLCHAIN:-${SCRIPT_DIR}/../../../scripts/verify/lib/tla-toolchain.sh}"
[[ -f "$TLA_TOOLCHAIN" ]] || { echo "ERROR: the TLA+ toolchain file is missing at $TLA_TOOLCHAIN (set TLA_TOOLCHAIN)" >&2; exit 2; }
# shellcheck source=../../../scripts/verify/lib/tla-toolchain.sh
source "$TLA_TOOLCHAIN"

# Finds Java and the jar (scripts/verify/lib/tla-toolchain.sh) and runs only the pinned build.
find_toolchain() {
  find_jar
  if [[ ! -f "$TLA2TOOLS" ]]; then
    echo "ERROR: tla2tools.jar not found at $TLA2TOOLS" >&2
    exit 2
  fi
  local sha
  sha="$(jar_sha256)"
  if [[ "$sha" != "$PINNED_JAR_SHA256" ]]; then
    echo "ERROR: $TLA2TOOLS is not the pinned tla2tools.jar (sha256 $sha, expected $PINNED_JAR_SHA256)" >&2
    exit 2
  fi
  find_java
  if [[ -z "$JAVA" || ! -x "$JAVA" ]] || ! "$JAVA" -version >/dev/null 2>&1; then
    echo "ERROR: no working Java (set JAVA); tried ${JAVA:-java on PATH, ~/.local/bin/java and the Homebrew openjdk@17 path}" >&2
    exit 2
  fi
}

# run_tlc CFG WORKERS LOG [SPEC_DIR]: one TLC run with its own metadir, stopped after TLC_TIMEOUT seconds. SPEC_DIR
# (a folder holding a mutated RescheduleCoordinator.tla) replaces this folder's spec for the vacuity run.
run_tlc() {
  local cfg="$1" workers="$2" log="$3" spec="$SPEC" config="${SCRIPT_DIR}/$1" meta code
  if [[ -n "${4:-}" ]]; then
    # TLC reads a cfg next to the spec it checks, so the mutant folder gets a copy of this cfg.
    cp "${SCRIPT_DIR}/${cfg}" "$4/${cfg}"
    spec="$4/RescheduleCoordinator.tla"
    config="$4/${cfg}"
  fi
  meta="$(mktemp -d "${TMPDIR:-/tmp}/formal-scheduler-meta.XXXXXX")"
  # Its own java.io.tmpdir too: parallel TLC runs (mutations.sh) that share one can fail to parse the spec.
  mkdir -p "${meta}/tmp"
  set +e
  perl -e 'alarm shift; exec @ARGV' "$TLC_TIMEOUT" "$JAVA" -XX:+UseParallelGC "-Djava.io.tmpdir=${meta}/tmp" -cp "$TLA2TOOLS" tlc2.TLC \
    -config "$config" -metadir "$meta" -workers "$workers" -deadlock "$spec" > "$log" 2>&1
  code=$?
  set -e
  rm -rf "$meta"
  echo "tlc-exit=$code" >> "$log"
}

# check_manifest: every cfg must be what cfgs.txt generates, and cfgs.txt must agree with expected.txt, mutations.txt
# and the spec (gen-cfgs.js --check prints one MANIFEST line per problem). Returns 1 on any problem, 2 without Node.
check_manifest() {
  if ! command -v node >/dev/null 2>&1; then
    echo "ERROR: node not found; check.sh needs it to regenerate the cfgs (gen-cfgs.js)" >&2
    return 2
  fi
  local code=0
  node "${SCRIPT_DIR}/gen-cfgs.js" --check || code=$?
  check_cfg_output || code=1
  return "$code"
}

# check_cfg_output: a second line on the output (review r4): every cfg may hold only LF and printable bytes, no "<-",
# "(*" or "*)", and no TLC keyword outside INIT, NEXT, CONSTANTS, INVARIANTS, CHECK_DEADLOCK and CONSTRAINT
# (CodeTodayRace and CodeTodayDrop need CONSTRAINT OnlyReadyStarts; gen-cfgs.js checks its operand).
check_cfg_output() {
  local bad=0 cfg name hit
  local keywords='SPECIFICATION|CONSTANT|INVARIANT|PROPERTY|PROPERTIES|CONSTRAINTS|ACTION_CONSTRAINT|ACTION_CONSTRAINTS|SYMMETRY|VIEW|POSTCONDITION|ALIAS'
  for cfg in "${SCRIPT_DIR}"/*.cfg; do
    name="${cfg##*/}"
    if LC_ALL=C grep -n '[^[:print:]]' "$cfg" >/dev/null; then
      hit="$(LC_ALL=C grep -n '[^[:print:]]' "$cfg" | sed -n 1p | cut -d: -f1)"
      echo "CFG-OUTPUT: ${name} holds a control or non-ASCII byte at ${name}:${hit}. Fix: change cfgs.txt, never the cfg, and run gen-cfgs.js."
      bad=1
    fi
    hit="$(grep -nE '<-|\(\*|\*\)' "$cfg" | sed -n 1p | cut -d: -f1)"
    if [[ -n "$hit" ]]; then
      echo "CFG-OUTPUT: ${name} holds a substitution or a block comment at ${name}:${hit}. Fix: change cfgs.txt, never the cfg."
      bad=1
    fi
    if [[ "$name" != CodeTodayRace.cfg && "$name" != CodeTodayDrop.cfg ]] && grep -qE '(^|[^A-Za-z0-9_])CONSTRAINT([^A-Za-z0-9_]|$)' "$cfg"; then
      echo "CFG-OUTPUT: ${name} holds CONSTRAINT, which only CodeTodayRace and CodeTodayDrop may hold (gen-cfgs.js CONSTRAINTS). Fix: change gen-cfgs.js's schema in a reviewed commit, never the cfg."
      bad=1
    fi
    while IFS=: read -r hit kw; do
      [[ -n "$kw" ]] || continue
      echo "CFG-OUTPUT: ${name} holds ${kw}, a TLC keyword the cfgs may not use, at ${name}:${hit}. Fix: change cfgs.txt, never the cfg."
      bad=1
    done < <(grep -noE "(^|[^A-Za-z0-9_])(${keywords})([^A-Za-z0-9_]|$)" "$cfg" | sed -E 's/^([0-9]+):[^A-Z]*([A-Z_]+).*/\1:\2/')
  done
  return "$bad"
}

case "${1:-}" in
  --manifest)
    set +e; check_manifest; code=$?; set -e
    exit "$code"
    ;;
  --toolchain)
    find_toolchain
    echo "java: $JAVA"
    echo "jar:  $TLA2TOOLS (sha256 $PINNED_JAR_SHA256)"
    exit 0
    ;;
  --run)
    [[ $# -eq 4 ]] || { echo "usage: check.sh --run CFG WORKERS LOG" >&2; exit 2; }
    find_toolchain
    run_tlc "$2" "$3" "$4"
    exit 0
    ;;
esac

SET=fast
ONLY=" "
OUT_DIR=/tmp/formal-scheduler-out
while [[ $# -gt 0 ]]; do
  case "$1" in
    --fast) SET=fast ;;
    --deep) SET=deep ;;
    --all) SET=all ;;
    --cfg) [[ $# -ge 2 ]] || { echo "--cfg needs a name" >&2; exit 2; }; ONLY="${ONLY}$2 "; shift ;;
    -*) echo "unknown option $1" >&2; exit 2 ;;
    *) OUT_DIR="$1" ;;
  esac
  shift
done

set +e; check_manifest; code=$?; set -e
[[ $code -eq 0 ]] || exit "$code"
find_toolchain
rm -rf "$OUT_DIR"
mkdir -p "$OUT_DIR"
REPORT="${OUT_DIR}/report.md"
ROWS="${OUT_DIR}/rows.txt"
: > "$ROWS"

selected=0
bad=0
while read -r name expected workers set _; do
  [[ -z "${name:-}" || "$name" == \#* ]] && continue
  if [[ "$ONLY" != " " ]]; then
    [[ "$ONLY" == *" $name "* ]] || continue
  elif [[ "$SET" != all && "$set" != "$SET" ]]; then
    continue
  fi
  if [[ ! -f "${SCRIPT_DIR}/${name}.cfg" ]]; then
    echo "BAD | $name | expected=$expected | got=missing cfg" >> "$ROWS"
    bad=$((bad + 1)); selected=$((selected + 1)); continue
  fi
  selected=$((selected + 1))
  log="${OUT_DIR}/${name}.log"
  echo "TLC ${name} (${set}, expected ${expected}, -workers ${workers})..."
  start=$(date +%s)
  run_tlc "${name}.cfg" "$workers" "$log"
  secs=$(( $(date +%s) - start ))
  violated="$(sed -n 's/.*Invariant \([A-Za-z0-9_]*\) is violated.*/\1/p' "$log" | sed -n 1p)"
  # A pass needs TLC's own exit 0 too (review fsched-pins finding 6): the text alone could precede a crash.
  if grep -q "No error has been found" "$log" && grep -q '^tlc-exit=0$' "$log"; then got=pass
  elif [[ -n "$violated" ]]; then got="$violated"
  elif grep -q '^tlc-exit=142$' "$log"; then got="timeout after ${TLC_TIMEOUT} s"
  else got=error
  fi
  distinct="$(sed -n 's/.* \([0-9][0-9,]*\) distinct states found.*/\1/p' "$log" | tail -1)"
  depth="$(sed -n 's/^The depth of the complete state graph search is \([0-9]*\)\..*/\1/p' "$log" | tail -1)"
  trace="$(grep -c '^State [0-9][0-9]*:' "$log" || true)"
  if [[ "$got" == "$expected" ]]; then ok=OK; else ok=BAD; bad=$((bad + 1)); fi
  # Distinct-state floor (review r7): fewer than 90% of the recorded count, or none, means something cut what TLC
  # explores, however it was done. More is fine.
  recorded="$(node "${SCRIPT_DIR}/gen-cfgs.js" --distinct-of "$name" < /dev/null)"
  explored="${distinct//,/}"
  shrunk=""
  if [[ -z "$explored" || "$explored" == 0 ]]; then
    shrunk="explored no state"
  elif [[ ! "$recorded" =~ ^[1-9][0-9]{0,14}$ ]]; then
    # Fail closed (review r8): a recorded count that is not a plain integer below 10^15 disables nothing.
    shrunk="the recorded count '${recorded}' is not a plain integer (gen-cfgs.js DISTINCT)"
  elif (( explored * 10 < recorded * 9 )); then
    shrunk="explored $explored states, below 90% of the recorded $recorded (gen-cfgs.js DISTINCT)"
  fi
  if [[ -n "$shrunk" && "$ok" == OK ]]; then ok=BAD; bad=$((bad + 1)); fi
  line="$ok | $name | $set | expected=$expected | got=$got | distinct=${distinct:-?} | depth=${depth:-?}"
  [[ -n "$shrunk" ]] && line="$line | $shrunk"
  [[ "$trace" -gt 0 ]] && line="$line | trace=$trace"
  line="$line | ${secs} s"
  [[ "$ok" == OK && "$expected" != pass ]] && line="$line | expected failure seen: $expected"
  echo "$line" >> "$ROWS"
  echo "  $line"
  # Vacuity (review r5): a pass cfg must fail on its named mutant, or a weakening knob (an omit, a constraint, a
  # bound) could leave it green on a broken model.
  if [[ "$expected" == pass ]]; then
    pairs="$(node "${SCRIPT_DIR}/gen-cfgs.js" --mutant-of "$name")"
    if [[ -z "$pairs" ]]; then
      vline="BAD | $name | vacuity | gen-cfgs.js MUTANTS names no mutant"
      echo "$vline" >> "$ROWS"; echo "  $vline"; bad=$((bad + 1))
    fi
    while read -r mutant want; do
      [[ -n "$mutant" ]] || continue
      vlog="${OUT_DIR}/${name}.vacuity-${mutant}.log"
      vdir="${OUT_DIR}/vacuity-${name}-${mutant}"
      if ! node "${SCRIPT_DIR}/gen-cfgs.js" --apply-mutant "$mutant" "$vdir" > "$vlog" 2>&1; then
        vline="BAD | $name | vacuity | mutant $mutant does not apply (see $vlog)"
      else
        # One worker (review r8): with several, which invariant TLC names first is not fixed, so the exact-invariant
        # rule could flip on load. Mutant counterexamples are shallow, so this stays fast.
        run_tlc "${name}.cfg" 1 "$vlog" "$vdir" < /dev/null
        vkill="$(sed -n 's/.*Invariant \([A-Za-z0-9_]*\) is violated.*/\1/p' "$vlog" | sed -n 1p)"
        if grep -q "is violated by the initial state" "$vlog"; then
          vline="BAD | $name | vacuity | mutant $mutant breaks $vkill in the initial state, which proves nothing (see $vlog)"
        elif [[ "$vkill" == "$want" ]]; then
          vline="OK | $name | vacuity | mutant $mutant fails on $want"
        elif [[ -n "$vkill" ]]; then
          vline="BAD | $name | vacuity | mutant $mutant fails on $vkill, not on $want (see $vlog)"
        elif grep -q "No error has been found" "$vlog"; then
          vline="BAD | $name | vacuity | mutant $mutant passes: the cfg no longer fails on $want (see $vlog)"
        else
          vline="BAD | $name | vacuity | mutant $mutant: TLC stopped with an error, not a verdict (see $vlog)"
        fi
      fi
      [[ "$vline" == OK* ]] || bad=$((bad + 1))
      echo "$vline" >> "$ROWS"
      echo "  $vline"
    done <<< "$pairs"
  fi
done < "$EXPECTED"

if [[ $selected -eq 0 ]]; then
  echo "no cfg selected (set $SET, cfg$ONLY)" >&2
  exit 2
fi

# Behaviour, not text (review r8): every invariant must still kill its own mutant set. A narrowed invariant passes
# every cfg and every text check, but the mutants it should catch survive. mutations.sh runs every block on its kill
# cfg; a set run (not --cfg) fails when any block is not as required.
if [[ "$ONLY" == " " ]]; then
  echo "mutations.sh: every block on its kill cfg..."
  set +e
  bash "${SCRIPT_DIR}/mutations.sh" -j "${FSCHED_MUTATION_JOBS:-4}" --out "${OUT_DIR}/mutations" > "${OUT_DIR}/mutations.log" 2>&1
  mcode=$?
  set -e
  if [[ $mcode -eq 0 ]]; then
    mline="OK | mutations | every block killed by its invariant (or survived as a control) | ${OUT_DIR}/mutations/mutations.md"
  else
    mline="BAD | mutations | exit ${mcode}: $(grep -E '^MUTATIONS:' "${OUT_DIR}/mutations.log" | tail -1) | ${OUT_DIR}/mutations/mutations.md"
    bad=$((bad + 1))
  fi
  echo "$mline" >> "$ROWS"
  echo "  $mline"
fi
if [[ $bad -eq 0 ]]; then STATUS=PASS; EXIT=0; else STATUS=FAIL; EXIT=1; fi

{
  echo "# RescheduleCoordinator formal verification: ${STATUS}"
  echo
  echo "- Checked at: $(git -C "$SCRIPT_DIR" rev-parse --short HEAD 2>/dev/null || echo 'unknown')"
  if [[ "$ONLY" != " " ]]; then scope="cfg$ONLY"; else scope="set $SET"; fi
  echo "- Scope: ${scope% }; ${selected} cfg(s), ${bad} verdict(s) differ from expected.txt"
  echo "- Toolchain: $JAVA, $TLA2TOOLS (pinned sha256)"
  echo
  cat "$ROWS"
  if [[ $bad -gt 0 ]]; then
    echo
    echo "A BAD row: TLC's log is ${OUT_DIR}/<cfg>.log. An expected invariant that TLC no longer names means the"
    echo "model or the code changed; a fix that lands moves its row to pass in expected.txt in the same commit."
  fi
} > "$REPORT"

echo
echo "TLC finished: ${STATUS} (${selected} cfgs)"
echo "Report: ${REPORT}"
exit "$EXIT"
