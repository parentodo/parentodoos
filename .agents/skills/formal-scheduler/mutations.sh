#!/usr/bin/env bash
# Proves the model's invariants can fail. For each block of mutations.txt: copy this folder to a work dir, apply
# the block's "--- old" / "+++ new" pairs to RescheduleCoordinator.tla (each old text must occur exactly once), run
# TLC with -workers 1 on the block's cfg through the copy's check.sh --run, and require TLC to name the block's
# invariant. A block whose invariant is "NONE (...)" is a control: its cfg must pass with the mutation applied.
# A patch that does not apply, a parse error or another invariant fails this script, and so does an invariant of
# any cfg that no block names.
#   .agents/skills/formal-scheduler/mutations.sh [-j JOBS] [out-dir] [mutant-number ...]   default -j 4, /tmp/formal-scheduler-mutations
# Exit codes: 0 every block as required, 1 at least one is not, 2 toolchain missing.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# The pinned jar and the Java and jar lookup: scripts/verify/lib/tla-toolchain.sh (TLA_TOOLCHAIN when run from a copy).
TLA_TOOLCHAIN="${TLA_TOOLCHAIN:-${SCRIPT_DIR}/../../../scripts/verify/lib/tla-toolchain.sh}"
[[ -f "$TLA_TOOLCHAIN" ]] || { echo "ERROR: the TLA+ toolchain file is missing at $TLA_TOOLCHAIN (set TLA_TOOLCHAIN)" >&2; exit 2; }
# shellcheck source=../../../scripts/verify/lib/tla-toolchain.sh
source "$TLA_TOOLCHAIN"

# One block, run by xargs: --one OUT ID. Writes OUT/<ID>.row.
if [[ "${1:-}" == --one ]]; then
  out="$2" id="$3"
  work="${out}/work/${id}"
  IFS='|' read -r _ name cfg inv _ < "${work}/block.txt"
  if [[ -f "${work}/patch-failed.txt" ]]; then
    verdict="PATCH FAILED: $(cat "${work}/patch-failed.txt")"
    secs=0
  else
    log="${out}/mut-${id}.log"
    start=$(date +%s)
    bash "${work}/check.sh" --run "$cfg" 1 "$log"
    secs=$(( $(date +%s) - start ))
    violated="$(sed -n 's/.*Invariant \([A-Za-z0-9_]*\) is violated.*/\1/p' "$log" | sed -n 1p)"
    trace="$(grep -c '^State [0-9][0-9]*:' "$log" || true)"
    if [[ "$inv" == NONE* ]]; then
      if grep -q "No error has been found" "$log"; then verdict="SURVIVED AS REQUIRED"
      else verdict="NOT ISOLATED ${violated:-ERROR}"; fi
    elif [[ "$violated" == "$inv" ]]; then verdict="KILLED (${trace}-state trace)"
    elif [[ -n "$violated" ]]; then verdict="WRONG INVARIANT $violated"
    elif grep -q "No error has been found" "$log"; then verdict="SURVIVED"
    else verdict="ERROR (see $log)"
    fi
  fi
  echo "${id} | ${name} | ${cfg} | ${inv} | ${verdict} | ${secs} s" > "${out}/${id}.row"
  rm -rf "$work"
  exit 0
fi

JOBS=4
OUT_DIR=""
IDS=()
while [[ $# -gt 0 ]]; do
  case "$1" in
    -j) JOBS="$2"; shift ;;
    --out) OUT_DIR="$2"; shift ;;
    -*) echo "unknown option $1" >&2; exit 2 ;;
    *) if [[ -z "$OUT_DIR" ]]; then OUT_DIR="$1"; else IDS+=("$1"); fi ;;
  esac
  shift
done
OUT_DIR="${OUT_DIR:-/tmp/formal-scheduler-mutations}"
# shellcheck source=../../../scripts/verify/lib/mutation-runs.sh
source "${SCRIPT_DIR}/../../../scripts/verify/lib/mutation-runs.sh"
n_total=$(grep -c '^## ' "${SCRIPT_DIR}/mutations.txt" || true)
mutation_ids_check "$n_total" ${IDS[@]+"${IDS[@]}"}

bash "${SCRIPT_DIR}/check.sh" --toolchain > /dev/null
rm -rf "$OUT_DIR"
mkdir -p "${OUT_DIR}/work"

# Parse mutations.txt into one patched copy of this folder per block; print the block ids in file order.
# A bare number selects the block with that number (block M3 for 3), as the other runners number their blocks.
perl - "$SCRIPT_DIR" "$OUT_DIR" ${IDS[@]+"${IDS[@]}"} > "${OUT_DIR}/ids.txt" <<'PERL'
use strict; use warnings;
my ($dir, $out, @want) = @ARGV;
my %want = map { $_ => 1 } map { /^\d+$/ ? "M$_" : $_ } @want;
local $/;
open my $fh, '<', "$dir/mutations.txt" or die "mutations.txt: $!\n";
my $text = <$fh>; close $fh;
open $fh, '<', "$dir/RescheduleCoordinator.tla" or die "spec: $!\n";
my $spec = <$fh>; close $fh;
my @blocks = split /\n## /, $text; shift @blocks;
my %seen;
for my $b (@blocks) {
  my ($head, $body) = split /\n/, $b, 2;
  $body //= '';
  my ($idname, $cfg, $inv, $site) = split / \| /, $head;
  my ($id, $name) = split / /, $idname, 2;
  die "mutations.txt: block '$head' is incomplete\n" unless defined $site && defined $name;
  die "mutations.txt: duplicate id $id\n" if $seen{$id}++;
  next if @want && !$want{$id};
  my $work = "$out/work/$id";
  system('mkdir', '-p', $work) == 0 or die;
  system("cp \"$dir\"/*.cfg \"$dir/check.sh\" \"$dir/expected.txt\" \"$work/\"") == 0 or die;
  my $s = $spec; my $bad;
  my $pairs = 0;
  while ($body =~ /--- old\n(.*?)\n\+\+\+ new\n(.*?)(?=\n--- old\n|\n*\z)/gs) {
    my ($old, $new) = ($1, $2); $pairs++;
    my $count = () = $s =~ /\Q$old\E/g;
    if ($count != 1) { $bad = "anchor occurs $count times: " . substr($old, 0, 60); last; }
    $s =~ s/\Q$old\E/$new/;
  }
  $bad //= 'no --- old / +++ new pair' unless $pairs;
  open my $o, '>', "$work/RescheduleCoordinator.tla" or die; print $o $s; close $o;
  if ($bad) { open my $p, '>', "$work/patch-failed.txt" or die; print $p $bad; close $p; }
  open my $m, '>', "$work/block.txt" or die; print $m join('|', $id, $name, $cfg, $inv, $site), "\n"; close $m;
  print "$id\n";
}
for my $w (sort keys %want) { die "mutations.txt has no block $w\n" unless $seen{$w}; }
PERL

n=$(wc -l < "${OUT_DIR}/ids.txt" | tr -d ' ')
[[ $n -gt 0 ]] || { echo "mutations.txt holds no mutants" >&2; exit 1; }
echo "Running ${n} mutant(s), ${JOBS} at a time, TLC -workers 1 each..."
xargs -n 1 -P "$JOBS" bash "${SCRIPT_DIR}/mutations.sh" --one "$OUT_DIR" < "${OUT_DIR}/ids.txt"

SUMMARY="${OUT_DIR}/mutations.md"
failures=0
{
  echo "# RescheduleCoordinator mutation proof"
  echo
  echo "id | mutant | kill cfg | invariant | verdict | wall"
} > "$SUMMARY"
while read -r id; do
  row="$(cat "${OUT_DIR}/${id}.row")"
  echo "$row" >> "$SUMMARY"
  [[ "$row" == *" | KILLED ("* || "$row" == *" | SURVIVED AS REQUIRED | "* ]] || failures=$((failures + 1))
done < "${OUT_DIR}/ids.txt"

# On a full run, every invariant any cfg checks needs a block that must kill with it.
if [[ ${#IDS[@]} -eq 0 ]]; then
  missing=""
  for inv in $(sed -n '/^INVARIANTS/,/^[A-Z_]*$/p' "${SCRIPT_DIR}"/*.cfg | grep -E '^[[:space:]]+[A-Za-z][A-Za-z0-9_]*$' | sort -u); do
    grep -q "^## [^|]* | [^|]* | ${inv} | " "${SCRIPT_DIR}/mutations.txt" || missing="$missing $inv"
  done
  if [[ -n "$missing" ]]; then
    echo >> "$SUMMARY"
    echo "Invariants with no mutant:$missing" >> "$SUMMARY"
    failures=$((failures + 1))
  fi
fi

echo
cat "$SUMMARY"
mutation_runs_verdict "$n" "$n_total"
if [[ $failures -gt 0 ]]; then
  echo "MUTATIONS: ${failures} problem(s); see ${SUMMARY}" >&2
  exit 1
fi
echo "MUTATIONS: all ${n} blocks as required"
exit 0
