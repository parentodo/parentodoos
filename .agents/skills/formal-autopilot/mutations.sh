#!/usr/bin/env bash
# Proves every safety invariant can fail. For each block in mutations.txt: copy this folder to a temp
# dir, apply one mutation to the behaviour, keep only the named invariant in the safety cfg, run the
# copy's check.sh --cfg safety, and require exit 1 with "Invariant <name> is violated" in its log. An
# invariant that no mutant breaks, or a mutant that fails for another reason (a parse error, the wrong
# invariant), fails this script.
#   .agents/skills/formal-autopilot/mutations.sh [out-dir] [mutant-number ...]
# Exit codes: 0 every mutant was caught by its invariant, 1 at least one was not, 2 toolchain missing.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# The pinned jar and the Java and jar lookup: scripts/verify/lib/tla-toolchain.sh (TLA_TOOLCHAIN when run from a copy).
TLA_TOOLCHAIN="${TLA_TOOLCHAIN:-${SCRIPT_DIR}/../../../scripts/verify/lib/tla-toolchain.sh}"
[[ -f "$TLA_TOOLCHAIN" ]] || { echo "ERROR: the TLA+ toolchain file is missing at $TLA_TOOLCHAIN (set TLA_TOOLCHAIN)" >&2; exit 2; }
# shellcheck source=../../../scripts/verify/lib/tla-toolchain.sh
source "$TLA_TOOLCHAIN"
OUT_DIR="${1:-/tmp/formal-autopilot-mutations}"
SUMMARY="${OUT_DIR}/mutations.md"
rm -rf "$OUT_DIR"
mkdir -p "$OUT_DIR"
shift || true
ONLY=("$@")
# shellcheck source=../../../scripts/verify/lib/mutation-runs.sh
source "${SCRIPT_DIR}/../../../scripts/verify/lib/mutation-runs.sh"

declare -a INV WHY FILE FROM TO
n=0
block=()
flush() {
  [[ ${#block[@]} -eq 0 ]] && return 0
  local line key value
  local inv="" why="" file="" from="" to=""
  for line in "${block[@]}"; do
    key="${line%%: *}"
    value="${line#*: }"
    case "$key" in
      invariant) inv="$value" ;; why) why="$value" ;;
      file) file="$value" ;; from) from="$value" ;; to) to="$value" ;;
      *) echo "mutations.txt: unknown key '$key'" >&2; exit 1 ;;
    esac
  done
  if [[ -z "$inv" || -z "$file" || -z "$from" || -z "$to" ]]; then
    echo "mutations.txt: incomplete block for '${inv:-?}'" >&2
    exit 1
  fi
  INV[n]="$inv"; WHY[n]="$why"; FILE[n]="$file"; FROM[n]="$from"; TO[n]="$to"
  n=$((n + 1))
  block=()
}
while IFS= read -r line || [[ -n "$line" ]]; do
  [[ "$line" == \#* ]] && continue
  if [[ -z "$line" ]]; then flush; else block+=("$line"); fi
done < "${SCRIPT_DIR}/mutations.txt"
flush
[[ $n -gt 0 ]] || { echo "mutations.txt holds no mutants" >&2; exit 1; }
mutation_ids_check "$n" ${ONLY[@]+"${ONLY[@]}"}

# Every invariant in the safety cfg needs at least one mutant.
missing=()
while IFS= read -r inv; do
  found=0
  for ((i = 0; i < n; i++)); do [[ "${INV[i]}" == "$inv" ]] && found=1; done
  [[ $found -eq 1 ]] || missing+=("$inv")
done < <(sed -n '/^INVARIANTS/,/^CHECK_/p' "${SCRIPT_DIR}/AutopilotSafety.cfg" | grep -E '^[[:space:]]+[A-Za-z][A-Za-z0-9_]*$' | sed 's/^[[:space:]]*//')

failures=0
ran=0
{
  echo "# AutopilotTrain mutation proof"
  echo
  echo "| # | Invariant | Mutation | check.sh exit | Named invariant violated |"
  echo "|---|-----------|----------|---------------|--------------------------|"
} > "$SUMMARY"

for ((i = 0; i < n; i++)); do
  mutation_selected "$((i + 1))" ${ONLY[@]+"${ONLY[@]}"} || continue
  ran=$((ran + 1))
  copy="$(mktemp -d /tmp/fa-mutant.XXXXXX)"
  cp "${SCRIPT_DIR}"/*.tla "${SCRIPT_DIR}"/*.cfg "${SCRIPT_DIR}/check.sh" "$copy/"
  target="${copy}/${FILE[i]}"
  if ! FROM="${FROM[i]}" TO="${TO[i]}" perl -0pi -e '$c = s/\Q$ENV{FROM}\E/$ENV{TO}/g; die "matched $c times\n" unless $c == 1' "$target"; then
    echo "| $((i + 1)) | ${INV[i]} | ${WHY[i]} | - | anchor not found |" >> "$SUMMARY"
    failures=$((failures + 1))
    rm -rf "$copy"
    continue
  fi
  cfg="${copy}/AutopilotSafety.cfg"
  INVNAME="${INV[i]}" perl -0pi -e 's/(^INVARIANTS\n)((?:[ \t]+\S+\n)+)/$1    $ENV{INVNAME}\n/m' "$cfg"
  # The rewrite must leave exactly the named invariant; a silent no-op would let a wrong
  # invariant's violation pass as the named one.
  inv_count="$(grep -cE '^    [A-Za-z][A-Za-z0-9_]*$' "$cfg" || true)"
  if ! grep -qx "    ${INV[i]}" "$cfg" || [[ "$inv_count" -ne 1 ]]; then
    echo "| $((i + 1)) | ${INV[i]} | ${WHY[i]} | - | cfg rewrite kept the wrong invariant list |" >> "$SUMMARY"
    failures=$((failures + 1))
    rm -rf "$copy"
    continue
  fi
  mut_out="${OUT_DIR}/$((i + 1))-${INV[i]}"
  set +e
  bash "${copy}/check.sh" --cfg safety "$mut_out" > "${mut_out}.stdout" 2>&1
  code=$?
  set -e
  if [[ $code -eq 2 ]]; then
    echo "toolchain missing (check.sh exit 2)" >&2
    exit 2
  fi
  named=no
  grep -q "Invariant ${INV[i]} is violated" "${mut_out}/safety/tlc.log" 2>/dev/null && named=yes
  if [[ $code -ne 1 || $named != yes ]]; then failures=$((failures + 1)); fi
  echo "| $((i + 1)) | ${INV[i]} | ${WHY[i]} | ${code} | ${named} |" >> "$SUMMARY"
  echo "mutant $((i + 1))/${n}: ${INV[i]} -> exit ${code}, named ${named}"
  rm -rf "$copy"
done

if [[ ${#missing[@]} -gt 0 && ${#ONLY[@]} -eq 0 ]]; then
  echo >> "$SUMMARY"
  echo "Invariants with no mutant: ${missing[*]}" >> "$SUMMARY"
  failures=$((failures + ${#missing[@]}))
fi
echo
cat "$SUMMARY"
mutation_runs_verdict "$ran" "$n"
if [[ $failures -gt 0 ]]; then
  echo "MUTATIONS: ${failures} problem(s); see ${SUMMARY}" >&2
  exit 1
fi
echo "MUTATIONS: all ${ran} mutants caught by their invariant"
exit 0
