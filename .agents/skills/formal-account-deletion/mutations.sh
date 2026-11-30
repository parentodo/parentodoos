#!/usr/bin/env bash
# Proves every check can fail. For each block in mutations.txt: copy this folder to a temp dir, apply the block's
# from/to pairs to the behaviour, keep only the named invariant or property in the named cfg, run the copy's
# check.sh on that cfg, and require exit 1 with that check named as violated ("Invariant X is violated",
# "Action property X is violated", or "Temporal properties were violated" for EveryRequestCompletes). A check of
# the five decided cfgs that no mutant breaks, or a mutant that fails for another reason (a parse error, an
# evaluation error, another check), fails this script.
#   .agents/skills/formal-account-deletion/mutations.sh [out-dir] [mutant-number ...]
# MUTATIONS_PARSE_ONLY=1 stops before TLC: it applies each mutant, checks its check is listed in its cfg, and
# runs SANY (the parser) on the mutated model. It proves the anchors and the syntax, not that a mutant is caught.
# Exit codes: 0 every mutant was caught by its check (or parsed, in parse-only mode), 1 at least one was not,
# 2 toolchain missing.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# The pinned jar and the Java and jar lookup: scripts/verify/lib/tla-toolchain.sh (TLA_TOOLCHAIN when run from a copy).
TLA_TOOLCHAIN="${TLA_TOOLCHAIN:-${SCRIPT_DIR}/../../../scripts/verify/lib/tla-toolchain.sh}"
[[ -f "$TLA_TOOLCHAIN" ]] || { echo "ERROR: the TLA+ toolchain file is missing at $TLA_TOOLCHAIN (set TLA_TOOLCHAIN)" >&2; exit 2; }
# shellcheck source=../../../scripts/verify/lib/tla-toolchain.sh
source "$TLA_TOOLCHAIN"
OUT_DIR="${1:-/tmp/formal-account-deletion-mutations}"
shift || true
ONLY=("$@")
SUMMARY="${OUT_DIR}/mutations.md"
rm -rf "$OUT_DIR"
mkdir -p "$OUT_DIR"
# shellcheck source=../../../scripts/verify/lib/mutation-runs.sh
source "${SCRIPT_DIR}/../../../scripts/verify/lib/mutation-runs.sh"

declare -a INV CFG WHY FILE PAIRS
n=0
block=()
flush() {
  [[ ${#block[@]} -eq 0 ]] && return 0
  local line key value inv="" cfg="" why="" file="" pairs="" pending_from=""
  for line in "${block[@]}"; do
    key="${line%%: *}"
    value="${line#*: }"
    case "$key" in
      invariant) inv="$value" ;; cfg) cfg="$value" ;; why) why="$value" ;; file) file="$value" ;;
      from) [[ -z "$pending_from" ]] || { echo "mutations.txt: 'from' without 'to' for '$inv'" >&2; exit 1; }
            pending_from="$value" ;;
      to) [[ -n "$pending_from" ]] || { echo "mutations.txt: 'to' without 'from' for '$inv'" >&2; exit 1; }
          pairs+="$pending_from"$'\x1f'"$value"$'\x1e'; pending_from="" ;;
      *) echo "mutations.txt: unknown key '$key'" >&2; exit 1 ;;
    esac
  done
  if [[ -z "$inv" || -z "$cfg" || -z "$file" || -z "$pairs" || -n "$pending_from" ]]; then
    echo "mutations.txt: incomplete block for '${inv:-?}'" >&2
    exit 1
  fi
  INV[n]="$inv"; CFG[n]="$cfg"; WHY[n]="$why"; FILE[n]="$file"; PAIRS[n]="$pairs"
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

# The checks a cfg lists under INVARIANTS and PROPERTIES.
checks_of() { awk '/^(INVARIANTS|PROPERTIES)/{on=1; next} /^[^ \t]/{on=0} on && NF == 1 {print $1}' "$1"; }

missing=()
for cfg in single.cfg race.cfg twodb.cfg liveness.cfg liveness-forged.cfg; do
  while IFS= read -r inv; do
    found=0
    for ((i = 0; i < n; i++)); do [[ "${INV[i]}" == "$inv" ]] && found=1; done
    [[ $found -eq 1 ]] || missing+=("$inv")
  done < <(checks_of "${SCRIPT_DIR}/${cfg}")
done
if [[ ${#missing[@]} -gt 0 ]]; then missing=($(printf '%s\n' "${missing[@]}" | sort -u)); fi

failures=0
ran=0
{
  echo "# AccountDeletion mutation proof"
  echo
  echo "| # | Check | cfg | Mutation | check.sh exit | Named check violated |"
  echo "|---|-------|-----|----------|---------------|----------------------|"
} > "$SUMMARY"

for ((i = 0; i < n; i++)); do
  num=$((i + 1))
  mutation_selected "$num" ${ONLY[@]+"${ONLY[@]}"} || continue
  ran=$((ran + 1))
  copy="$(mktemp -d "${TMPDIR:-/tmp}/account-deletion-mutant.XXXXXX")"
  cp "${SCRIPT_DIR}"/*.tla "${SCRIPT_DIR}"/*.cfg "${SCRIPT_DIR}/check.sh" "$copy/"
  target="${copy}/${FILE[i]}"
  applied=yes
  rest="${PAIRS[i]}"
  while [[ -n "$rest" ]]; do
    pair="${rest%%$'\x1e'*}"; rest="${rest#*$'\x1e'}"
    from="${pair%%$'\x1f'*}"; to="${pair#*$'\x1f'}"
    from="${from//<NL>/$'\n'}"; to="${to//<NL>/$'\n'}"
    if ! FROM="$from" TO="$to" perl -0pi -e '$c = s/\Q$ENV{FROM}\E/$ENV{TO}/g; die "matched $c times\n" unless $c == 1' "$target"; then
      applied=no
      break
    fi
  done
  if [[ $applied == no ]]; then
    echo "| $num | ${INV[i]} | ${CFG[i]} | ${WHY[i]} | - | anchor not found |" >> "$SUMMARY"
    echo "mutant $num/$n: ${INV[i]} -> anchor not found"
    failures=$((failures + 1))
    rm -rf "$copy"
    continue
  fi
  cfgfile="${copy}/${CFG[i]}"
  section=$(awk -v name="${INV[i]}" '/^(INVARIANTS|PROPERTIES)/{s=$1} $1==name && s{print s; exit}' "$cfgfile")
  if [[ -z "$section" ]]; then
    echo "| $num | ${INV[i]} | ${CFG[i]} | ${WHY[i]} | - | not in that cfg |" >> "$SUMMARY"
    echo "mutant $num/$n: ${INV[i]} -> not listed in ${CFG[i]}"
    failures=$((failures + 1))
    rm -rf "$copy"
    continue
  fi
  # Drop both check sections, then list the one named check.
  perl -0pi -e 's/^(INVARIANTS|PROPERTIES)\n(?:[ \t]+\S+\n)+//mg' "$cfgfile"
  SECTION="$section" INVNAME="${INV[i]}" perl -0pi -e 's/^CHECK_DEADLOCK/$ENV{SECTION}\n    $ENV{INVNAME}\nCHECK_DEADLOCK/m' "$cfgfile"
  mut_out="${OUT_DIR}/${num}-${INV[i]}"
  if [[ "${MUTATIONS_PARSE_ONLY:-0}" == 1 ]]; then
    set +e
    (cd "$copy" && "${JAVA:-java}" -cp "${TLA2TOOLS:-${HOME}/.local/share/tla/tla2tools.jar}" tla2sany.SANY AccountDeletion.tla) > "${mut_out}.sany" 2>&1
    code=$?
    set -e
    parsed=yes
    if [[ $code -ne 0 ]] || grep -q -E '^(\*\*\* Errors|Fatal errors|Parse Error|Semantic errors)' "${mut_out}.sany"; then parsed=no; failures=$((failures + 1)); fi
    echo "| $num | ${INV[i]} | ${CFG[i]} | ${WHY[i]} | parse-only | parsed ${parsed} |" >> "$SUMMARY"
    echo "mutant $num/$n: ${INV[i]} (${CFG[i]}) -> parsed ${parsed}"
    rm -rf "$copy"
    continue
  fi
  set +e
  bash "${copy}/check.sh" "$mut_out" "${CFG[i]}" > "${mut_out}.stdout" 2>&1
  code=$?
  set -e
  if [[ $code -eq 2 ]]; then
    echo "toolchain missing (check.sh exit 2)" >&2
    exit 2
  fi
  log="${mut_out}/${CFG[i]%.cfg}/tlc.log"
  named=no
  if grep -q -E "^Error: (Invariant|Action property) ${INV[i]} is violated" "$log" 2>/dev/null; then named=yes; fi
  if [[ "$section" == PROPERTIES ]] && grep -q '^Error: Temporal properties were violated' "$log" 2>/dev/null; then named=yes; fi
  if [[ $code -ne 1 || $named != yes ]]; then failures=$((failures + 1)); fi
  echo "| $num | ${INV[i]} | ${CFG[i]} | ${WHY[i]} | ${code} | ${named} |" >> "$SUMMARY"
  echo "mutant $num/$n: ${INV[i]} (${CFG[i]}) -> exit ${code}, named ${named}"
  rm -rf "$copy"
done

if [[ ${#missing[@]} -gt 0 && ${#ONLY[@]} -eq 0 ]]; then
  echo >> "$SUMMARY"
  echo "Checks with no mutant: ${missing[*]}" >> "$SUMMARY"
  failures=$((failures + ${#missing[@]}))
fi
echo
cat "$SUMMARY"
mutation_runs_verdict "$ran" "$n"
if [[ $failures -gt 0 ]]; then
  echo "MUTATIONS: ${failures} problem(s); see ${SUMMARY}" >&2
  exit 1
fi
if [[ "${MUTATIONS_PARSE_ONLY:-0}" == 1 ]]; then echo "MUTATIONS: all ${ran} mutants apply and parse (parse-only: TLC did not run)"; exit 0; fi
echo "MUTATIONS: all ${ran} mutants caught by their named check"
exit 0
