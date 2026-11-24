#!/usr/bin/env bash
# Plan step 12: shows that codetoday.cfg (every fix flag FALSE, the code as it is) fails with each named finding.
# TLC stops at its first violation, so each finding runs on its own: a copy of codetoday.cfg narrowed to the
# finding's scenario family, with the finding's invariant only (F3 .. F17 in GuideGeneration.tla:
# one invariant restricted to the step that shows the finding). Each must be violated by name, and the trace must
# end in one of the finding's steps. The same invariant must hold on the decided cfg of that family, except for an
# open finding (no decided rule yet), which the decided cfg must show too.
#   .agents/skills/formal-guide-generation/findings.sh [out-dir]
# Prints one line per finding with the action path of its counterexample; the traces stay in out-dir.
# Exit codes: 0 every finding appeared in codetoday and met its decided expectation, 1 otherwise, 2 toolchain missing.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
OUT_DIR="${1:-${TMPDIR:-/tmp}/formal-guide-generation-findings}"
rm -rf "$OUT_DIR"
mkdir -p "$OUT_DIR"
SUMMARY="${OUT_DIR}/findings.md"

# finding | family cfg (decided) | the steps its trace may end in | flags set in the codetoday copy | decided
# expectation. "hold": the decided cfg must pass (the fix is decided and modelled). "open": no rule is decided yet, so
# the decided cfg must show the finding too; when the owner decides, the fix goes into the model and this flips.
# F16 sets UpgradeSkipsEnded = TRUE in the codetoday copy: with it off, the code adds an ended item on any call (F9),
# so only with the call fixed does the trace show the resume's own day (staged on time, ended before the resume).
FINDINGS=(
  "F3|resub|Drain||hold"
  "F4|upgrade|UpgradeRacing||hold"
  "F4b|upgrade|UpgradeResume||hold"
  "F5|create|Drain||hold"
  "F9|upgrade|UpgradeCall UpgradeRacing UpgradeResume||hold"
  "F10|upgrade|UpgradeCall UpgradeInterrupted||hold"
  "F15|create|CreateTrigger||hold"
  "F16|upgrade|UpgradeResume|UpgradeSkipsEnded=TRUE|hold"
  "F17|upgrade|Drain||open"
)

copy="${OUT_DIR}/model"
mkdir -p "$copy"
cp "${SCRIPT_DIR}"/*.tla "${SCRIPT_DIR}"/*.cfg "${SCRIPT_DIR}/check.sh" "$copy/"

scenarios_of() { awk '/Scenarios = \{/{on=1} on{print} on && /\}/{exit}' "${SCRIPT_DIR}/$1.cfg"; }
only_check() { # cfg-file invariant
  INVNAME="$2" perl -0pi -e 's/^INVARIANTS\n(?:[ \t]+\S+\n)+/INVARIANTS\n    $ENV{INVNAME}\n/m' "$1"
}

{
  echo "# codetoday findings"
  echo
  echo "| Finding | Family | codetoday | Last step | Counterexample path | Decided cfg |"
  echo "|---------|--------|-----------|-----------|---------------------|-------------|"
} > "$SUMMARY"

failures=0
for row in "${FINDINGS[@]}"; do
  IFS='|' read -r fid family ends overrides expect <<< "$row"
  bad="${copy}/${fid}-codetoday.cfg"
  good="${copy}/${fid}-decided.cfg"
  # codetoday narrowed to the family: its flags and bounds, the family's Scenarios block, this invariant only.
  SCEN="$(scenarios_of "$family")" perl -0pe 's/^    Scenarios = \{.*?\}\n/$ENV{SCEN}\n/ms' "${SCRIPT_DIR}/codetoday.cfg" > "$bad"
  cp "${SCRIPT_DIR}/${family}.cfg" "$good"
  only_check "$bad" "$fid"
  only_check "$good" "$fid"
  for kv in ${overrides//,/ }; do
    KEY="${kv%%=*}" VAL="${kv#*=}" perl -pi -e 's/^(    $ENV{KEY} = ).*/$1$ENV{VAL}/' "$bad"
    grep -q "^    ${kv%%=*} = ${kv#*=}$" "$bad" || { echo "findings.sh: override ${kv} did not apply" >&2; exit 1; }
  done
  set +e
  bash "${copy}/check.sh" "${OUT_DIR}/${fid}-codetoday" "$(basename "$bad")" > "${OUT_DIR}/${fid}-codetoday.stdout" 2>&1
  code_bad=$?
  bash "${copy}/check.sh" "${OUT_DIR}/${fid}-decided" "$(basename "$good")" > "${OUT_DIR}/${fid}-decided.stdout" 2>&1
  code_good=$?
  set -e
  [[ $code_bad -eq 2 || $code_good -eq 2 ]] && { echo "toolchain missing (check.sh exit 2)" >&2; exit 2; }
  log="${OUT_DIR}/${fid}-codetoday/${fid}-codetoday/tlc.log"
  named=no
  grep -q "^Error: Invariant ${fid} is violated" "$log" 2>/dev/null && named=yes
  path="$(sed -n 's/^State [0-9]*: <\([A-Za-z]*\).*/\1/p' "$log" | paste -sd'>' - | sed 's/>/ > /g')"
  laststep="${path##* > }"
  shape=no
  for e in $ends; do [[ "$laststep" == "$e" ]] && shape=yes; done
  decided=FAIL
  grep -q "No error has been found" "${OUT_DIR}/${fid}-decided/${fid}-decided/tlc.log" 2>/dev/null && decided=PASS
  if [[ $expect == open ]]; then
    # No decided rule: the decided cfg must show the same finding by name (OPEN), not pass and not fail otherwise.
    decided="NOT OPEN"
    grep -q "^Error: Invariant ${fid} is violated" "${OUT_DIR}/${fid}-decided/${fid}-decided/tlc.log" 2>/dev/null && decided=OPEN
  fi
  result="violated"
  if [[ $named != yes || $shape != yes ]]; then result="NOT SHOWN"; failures=$((failures + 1)); fi
  [[ $decided == PASS || $decided == OPEN ]] || failures=$((failures + 1))
  echo "| ${fid} | ${family} | ${result} | ${laststep:--} | ${path:--} | ${decided} |" >> "$SUMMARY"
  echo "${fid} (${family}): codetoday ${result}, last step ${laststep:--}, decided ${decided}; path: ${path:--}"
done

echo
cat "$SUMMARY"
if [[ $failures -gt 0 ]]; then
  echo "FINDINGS: ${failures} problem(s); see ${SUMMARY}" >&2
  exit 1
fi
echo "FINDINGS: F3, F4, F4b, F5, F9, F10, F15 and F16 appear in codetoday and hold in the decided cfgs; F17 appears in codetoday and stays open in the decided cfg (issue #100)"
exit 0
