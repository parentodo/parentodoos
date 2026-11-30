#!/usr/bin/env bash
# Proves every invariant of the decided cfgs can fail. For each block in mutations.txt: copy this folder to a temp
# dir, apply one mutation to the behaviour, keep only the named invariant (or property) in the named decided cfg,
# run TLC on it, and require TLC to stop on that name. An invariant or property of a decided cfg that no mutant
# breaks, an anchor that does not match exactly once, or a mutant that stops for another reason fails this script.
#   .agents/skills/formal-sync-scheduler/mutations.sh [out-dir] [mutant-number ...]
# MUTATIONS_PARSE_ONLY=1 stops before TLC: it applies each mutant, checks that its invariant is listed in its cfg, and
# runs SANY (the parser) on the mutated model. That proves the anchors and the syntax, not that a mutant is caught.
# Exit codes: 0 every mutant was caught by its invariant (or parsed, in parse-only mode), 1 at least one was not,
# 2 toolchain missing.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib.sh
source "${SCRIPT_DIR}/lib.sh"
# lib.sh sources scripts/verify/lib/tla-toolchain.sh: the jar and Java (for TLC and SANY) come from there.
OUT_DIR="${1:-/tmp/formal-sync-scheduler-mutations}"
SUMMARY="${OUT_DIR}/mutations.md"
shift || true
ONLY=("$@")
# shellcheck source=../../../scripts/verify/lib/mutation-runs.sh
source "${SCRIPT_DIR}/../../../scripts/verify/lib/mutation-runs.sh"

declare -a INV CFG WHY FILE FROM TO
n=0
block=()
flush() {
  [[ ${#block[@]} -eq 0 ]] && return 0
  local line key value inv="" cfg="" why="" file="" from="" to=""
  for line in "${block[@]}"; do
    key="${line%%:*}"
    value="${line#*:}"
    value="${value# }"
    case "$key" in
      invariant) inv="$value" ;; cfg) cfg="$value" ;; why) why="$value" ;;
      file) file="$value" ;; from) from="$value" ;; to) to="$value" ;;
      *) echo "mutations.txt: unknown key '$key'" >&2; exit 1 ;;
    esac
  done
  if [[ -z "$inv" || -z "$cfg" || -z "$file" || -z "$from" ]]; then
    echo "mutations.txt: incomplete block for '${inv:-?}'" >&2
    exit 1
  fi
  INV[n]="$inv"; CFG[n]="$cfg"; WHY[n]="$why"; FILE[n]="$file"; FROM[n]="$from"; TO[n]="$to"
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

find_toolchain
rm -rf "$OUT_DIR"
mkdir -p "$OUT_DIR"

# Every invariant and property of every decided and liveness cfg needs a mutant.
missing=()
for cfg in "${SCRIPT_DIR}"/*-decided.cfg "${SCRIPT_DIR}"/*-live.cfg; do
  [[ "$(basename "$cfg")" == TwoParents-decided.cfg ]] && continue
  while read -r _ name; do
    found=0
    for ((i = 0; i < n; i++)); do [[ "${INV[i]}" == "$name" ]] && found=1; done
    [[ $found -eq 1 ]] || [[ " ${missing[*]:-} " == *" $name "* ]] || missing+=("$name")
  done < <(cfg_names "$cfg")
done

failures=0
ran=0
{
  echo "# SyncScheduler mutation proof"
  echo
  echo "| # | Invariant | Cfg | Mutation | TLC stopped on | Caught |"
  echo "|---|-----------|-----|----------|----------------|--------|"
} > "$SUMMARY"

for ((i = 0; i < n; i++)); do
  mutation_selected "$((i + 1))" ${ONLY[@]+"${ONLY[@]}"} || continue
  ran=$((ran + 1))
  copy="$(mktemp -d /tmp/sync-mutant.XXXXXX)"
  cp "${SCRIPT_DIR}"/*.tla "${SCRIPT_DIR}"/*.cfg "$copy/"
  if ! FROM="${FROM[i]}" TO="${TO[i]}" perl -0pi -e '$c = s/\Q$ENV{FROM}\E/$ENV{TO}/g; die "matched $c times\n" unless $c == 1' "${copy}/${FILE[i]}"; then
    echo "| $((i + 1)) | ${INV[i]} | ${CFG[i]} | ${WHY[i]} | - | anchor not found |" >> "$SUMMARY"
    failures=$((failures + 1))
    rm -rf "$copy"
    continue
  fi
  one_cfg="${copy}/mutant.cfg"
  if [[ "${MUTATIONS_PARSE_ONLY:-0}" == 1 ]]; then
    parsed=yes
    listed="$(cfg_names "${copy}/${CFG[i]}")"
    grep -q -E -e "^(INVARIANTS|PROPERTIES) ${INV[i]}\$" <<<"$listed" || parsed="no (not in that cfg)"
    sany="${OUT_DIR}/$((i + 1))-${INV[i]}.sany"
    set +e
    (cd "$copy" && "$JAVA" -cp "$TLA2TOOLS" tla2sany.SANY SyncScheduler.tla SyncGraph.tla) > "$sany" 2>&1
    code=$?
    set -e
    if [[ $code -ne 0 ]] || grep -q -E '^(\*\*\* Errors|Fatal errors|Parse Error|Semantic errors)' "$sany"; then parsed="no (SANY)"; fi
    [[ $parsed == yes ]] || failures=$((failures + 1))
    echo "| $((i + 1)) | ${INV[i]} | ${CFG[i]} | ${WHY[i]} | parse-only | parsed ${parsed} |" >> "$SUMMARY"
    echo "mutant $((i + 1))/${n}: ${INV[i]} on ${CFG[i]} -> parsed ${parsed}"
    rm -rf "$copy"
    continue
  fi
  keep_only "${copy}/${CFG[i]}" "$one_cfg" "${INV[i]}"
  run_tlc "${copy}/SyncScheduler.tla" "$one_cfg" "${OUT_DIR}/$((i + 1))-${INV[i]}"
  caught=no
  stopped_on "${INV[i]}" && caught=yes
  [[ $caught == yes ]] || failures=$((failures + 1))
  echo "| $((i + 1)) | ${INV[i]} | ${CFG[i]} | ${WHY[i]} | ${TLC_VIOLATED:-nothing} | ${caught} |" >> "$SUMMARY"
  echo "mutant $((i + 1))/${n}: ${INV[i]} on ${CFG[i]} -> stopped on ${TLC_VIOLATED:-nothing} (${TLC_SECS} s), caught ${caught}"
  rm -rf "$copy"
done

if [[ ${#missing[@]} -gt 0 && ${#ONLY[@]} -eq 0 ]]; then
  echo >> "$SUMMARY"
  echo "Invariants or properties with no mutant: ${missing[*]}" >> "$SUMMARY"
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
echo "MUTATIONS: all ${ran} mutants caught by their invariant"
exit 0
