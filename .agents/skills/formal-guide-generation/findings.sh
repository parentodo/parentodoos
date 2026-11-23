#!/usr/bin/env bash
# Plan step 12: shows that codetoday.cfg (every fix flag FALSE, the code as it is) fails with each named finding.
# TLC stops at its first violation, so each finding runs on its own: a copy of codetoday.cfg narrowed to the
# finding's scenario family, with the finding's invariant only (F3, F4, F4b, F5, F9, F10 in GuideGeneration.tla:
# one invariant restricted to the step that shows the finding). Each must be violated by name, and the trace must
# end in one of the finding's steps. The same invariant must hold on the decided cfg of that family.
#   .agents/skills/formal-guide-generation/findings.sh [out-dir]
# Prints one line per finding with the action path of its counterexample; the traces stay in out-dir.
# Exit codes: 0 every finding appeared in codetoday and held in the decided cfg, 1 otherwise, 2 toolchain missing.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
OUT_DIR="${1:-${TMPDIR:-/tmp}/formal-guide-generation-findings}"
rm -rf "$OUT_DIR"
mkdir -p "$OUT_DIR"
SUMMARY="${OUT_DIR}/findings.md"

# finding | family cfg (decided) | the steps its trace may end in
FINDINGS=(
  "F3|resub|Drain"
  "F4|upgrade|UpgradeRacing"
  "F4b|upgrade|UpgradeResume"
  "F5|create|Drain"
  "F9|upgrade|UpgradeCall UpgradeRacing UpgradeResume"
  "F10|upgrade|UpgradeCall UpgradeInterrupted UpgradeResume"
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
  IFS='|' read -r fid family ends <<< "$row"
  bad="${copy}/${fid}-codetoday.cfg"
  good="${copy}/${fid}-decided.cfg"
  # codetoday narrowed to the family: its flags and bounds, the family's Scenarios block, this invariant only.
  SCEN="$(scenarios_of "$family")" perl -0pe 's/^    Scenarios = \{.*?\}\n/$ENV{SCEN}\n/ms' "${SCRIPT_DIR}/codetoday.cfg" > "$bad"
  cp "${SCRIPT_DIR}/${family}.cfg" "$good"
  only_check "$bad" "$fid"
  only_check "$good" "$fid"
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
  result="violated"
  if [[ $named != yes || $shape != yes ]]; then result="NOT SHOWN"; failures=$((failures + 1)); fi
  [[ $decided == PASS ]] || failures=$((failures + 1))
  echo "| ${fid} | ${family} | ${result} | ${laststep:--} | ${path:--} | ${decided} |" >> "$SUMMARY"
  echo "${fid} (${family}): codetoday ${result}, last step ${laststep:--}, decided ${decided}; path: ${path:--}"
done

echo
cat "$SUMMARY"
if [[ $failures -gt 0 ]]; then
  echo "FINDINGS: ${failures} problem(s); see ${SUMMARY}" >&2
  exit 1
fi
echo "FINDINGS: F3, F4, F4b, F5, F9 and F10 each appear in codetoday and hold in the decided cfgs"
exit 0
