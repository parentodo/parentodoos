#!/usr/bin/env bash
# SyncScheduler (M-SYNC) model check on the split cfgs (SKILL.md, "Split cfgs").
#   .agents/skills/formal-sync-scheduler/check.sh [out-dir]
# 1. Each decided cfg (FIX = every switch) runs exhaustively and must find no error. Its probe run must then reach a
#    quiet state after the whole script with an op applied (ProbeQuietAfterAll violated); otherwise the quiescence
#    invariants could hold because no run gets there. Each cfg with a departure (DEPARTED) must also reach a quiet
#    state after a parent left and an op ended for it (ProbeQuietAfterDeparture violated).
# 2. Each liveness cfg (N1 QueueDrains under LiveSpec; Deactivate-live also N8 RetriesSettle) must find no error.
# 3. Each line of expected.txt runs one invariant alone on its codetoday cfg (the code's FIX) and must stop on it. The
#    other invariants and properties of each codetoday cfg then run together and must hold, so a codetoday cfg
#    fails exactly its listed set. TLC does not name the property of a temporal counterexample, so it counts as a stop
#    on the line's property only when the run checks that one property (lib.sh, sole_property); a line naming an
#    invariant never matches one. CreateDenied-strict.cfg is listed too: the decided protocol, N1 as written.
# 4. Each control cfg must find no error. The two Rejoin controls are Rejoin-codetoday.cfg with one constant changed
#    (no re-join; QA on), so its failure needs the re-join and ends with QA.
# TwoParents.cfg and TwoParents-decided.cfg are not run (SKILL.md, "What only the full TwoParents run adds").
# Exit codes: 0 every check passed, 1 a check failed, 2 toolchain missing.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib.sh
source "${SCRIPT_DIR}/lib.sh"

OUT_DIR="${1:-/tmp/formal-sync-scheduler-out}"

# Deactivate-decided lists every decided check but DeadEndIsQuiet, plus NoApplyAfterRejection (see the cfg).
DECIDED=(ShiftOnly ToggleOnly ToggleDeny ScopeChange MissedShift Reorder ScopeChangeFaults MissedShiftFaults CreateDenied Deactivate Rejoin)
LIVE=(ShiftOnly ToggleOnly CreateDenied Deactivate Deactivate-noLC5e Deactivate-noLC5s)
CONTROL=(Rejoin-codetoday-stay-out Rejoin-codetoday-qa)
DEPARTED=(Deactivate Rejoin)

find_toolchain
rm -rf "$OUT_DIR"
# TLC reads a cfg next to its spec, so the spec, the cfgs and every generated cfg sit in one work folder.
WORK="${OUT_DIR}/work"
mkdir -p "$WORK"
cp "${SCRIPT_DIR}"/*.tla "${SCRIPT_DIR}"/*.cfg "$WORK/"
SPEC="${WORK}/SyncScheduler.tla"
SUMMARY="${OUT_DIR}/summary.md"
{
  echo "| Run | Expect | Result | Distinct states | Seconds |"
  echo "|-----|--------|--------|-----------------|---------|"
} > "$SUMMARY"
failures=0
runs=0

# record <run> <expect> <ok 0|1> <result>
record() {
  runs=$((runs + 1))
  [[ "$3" -eq 1 ]] || failures=$((failures + 1))
  echo "| $1 | $2 | $4 | ${TLC_DISTINCT:-?} | ${TLC_SECS:-?} |" >> "$SUMMARY"
  echo "$1: $4 (${TLC_DISTINCT:-?} distinct, ${TLC_SECS:-?} s)"
}

for name in "${DECIDED[@]}"; do
  cfg="${WORK}/${name}-decided.cfg"
  run_tlc "$SPEC" "$cfg" "${OUT_DIR}/${name}-decided"
  ok=0; [[ $TLC_DONE -eq 1 ]] && ok=1
  record "${name}-decided" "no error" "$ok" "$([[ $ok -eq 1 ]] && echo "no error" || echo "FAIL ${TLC_VIOLATED:-error}")"

  probe_cfg="${WORK}/${name}-probe.cfg"
  keep_only "$cfg" "$probe_cfg" ProbeQuietAfterAll
  run_tlc "$SPEC" "$probe_cfg" "${OUT_DIR}/${name}-probe"
  ok=0; stopped_on ProbeQuietAfterAll && ok=1
  record "${name}-probe" "ProbeQuietAfterAll violated" "$ok" "$([[ $ok -eq 1 ]] && echo "reached" || echo "FAIL not reached")"

  [[ " ${DEPARTED[*]} " == *" ${name} "* ]] || continue
  departed_cfg="${WORK}/${name}-departed-probe.cfg"
  keep_only "$cfg" "$departed_cfg" ProbeQuietAfterDeparture
  run_tlc "$SPEC" "$departed_cfg" "${OUT_DIR}/${name}-departed-probe"
  ok=0; stopped_on ProbeQuietAfterDeparture && ok=1
  record "${name}-departed-probe" "ProbeQuietAfterDeparture violated" "$ok" "$([[ $ok -eq 1 ]] && echo "reached" || echo "FAIL not reached")"
done

for name in "${LIVE[@]}"; do
  run_tlc "$SPEC" "${WORK}/${name}-live.cfg" "${OUT_DIR}/${name}-live"
  ok=0; [[ $TLC_DONE -eq 1 ]] && ok=1
  record "${name}-live" "no error" "$ok" "$([[ $ok -eq 1 ]] && echo "no error" || echo "FAIL ${TLC_VIOLATED:-error}")"
done

declare -a today_cfgs=()
while IFS= read -r line || [[ -n "$line" ]]; do
  [[ -z "$line" || "$line" == \#* ]] && continue
  read -r cfg_file inv _ <<< "$line"
  [[ " ${today_cfgs[*]:-} " == *" $cfg_file "* ]] || today_cfgs+=("$cfg_file")
  one_cfg="${WORK}/${cfg_file%.cfg}-${inv}.cfg"
  keep_only "${WORK}/${cfg_file}" "$one_cfg" "$inv"
  run_tlc "$SPEC" "$one_cfg" "${OUT_DIR}/${cfg_file%.cfg}-${inv}"
  ok=0; stopped_on "$inv" && ok=1
  record "${cfg_file%.cfg} $inv" "violated" "$ok" "$([[ $ok -eq 1 ]] && echo "violated" || echo "FAIL ${TLC_VIOLATED:-not violated}")"
done < "${SCRIPT_DIR}/expected.txt"

for cfg_file in "${today_cfgs[@]}"; do
  rest=()
  while read -r _ name; do
    grep -q "^${cfg_file} ${name} " "${SCRIPT_DIR}/expected.txt" || rest+=("$name")
  done < <(cfg_names "${WORK}/${cfg_file}")
  [[ ${#rest[@]} -gt 0 ]] || continue
  rest_cfg="${WORK}/${cfg_file%.cfg}-rest.cfg"
  keep_only "${WORK}/${cfg_file}" "$rest_cfg" "${rest[@]}"
  run_tlc "$SPEC" "$rest_cfg" "${OUT_DIR}/${cfg_file%.cfg}-rest"
  ok=0; [[ $TLC_DONE -eq 1 ]] && ok=1
  record "${cfg_file%.cfg} others (${#rest[@]})" "no error" "$ok" "$([[ $ok -eq 1 ]] && echo "no error" || echo "FAIL ${TLC_VIOLATED:-error}")"
done

for name in "${CONTROL[@]}"; do
  run_tlc "$SPEC" "${WORK}/${name}.cfg" "${OUT_DIR}/${name}"
  ok=0; [[ $TLC_DONE -eq 1 ]] && ok=1
  record "${name}" "no error" "$ok" "$([[ $ok -eq 1 ]] && echo "no error" || echo "FAIL ${TLC_VIOLATED:-error}")"
done

echo
cat "$SUMMARY"
if [[ $failures -gt 0 ]]; then
  echo "CHECK: ${failures} of ${runs} runs failed; logs under ${OUT_DIR}" >&2
  exit 1
fi
echo "CHECK: all ${runs} runs passed"
exit 0
