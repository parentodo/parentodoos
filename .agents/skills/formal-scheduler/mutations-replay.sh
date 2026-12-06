#!/usr/bin/env bash
# Proves the Swift graph replay catches real defects. For each block of swift-mutations.txt: apply it to the real
# coordinator source (every "--- old" text exactly once), build, and run FormalReconcilerGraphReplayTests on the
# default shards (one in 16); when none fails, on every shard (FSCHED_GRAPH_SHARDS=all). A mutant is caught when a
# shard reports failing walks; a mutant that does not build is an error, not a catch. The source is restored after
# each mutant (git checkout), also on interrupt.
#   DESTINATION='platform=iOS Simulator,id=<udid>' DERIVED_DATA=<path> .agents/skills/formal-scheduler/mutations-replay.sh [ID ...]
# Exit codes: 0 every mutant caught, 1 at least one survived or errored, 2 usage.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/../../.." && pwd)"
[[ -n "${DESTINATION:-}" && -n "${DERIVED_DATA:-}" ]] || { echo "usage: DESTINATION=... DERIVED_DATA=... $0 [ID ...]" >&2; exit 2; }
# shellcheck source=../../../scripts/build/lib/m4-simulator.sh
source "${REPO_ROOT}/scripts/build/lib/m4-simulator.sh"
# shellcheck source=../../../scripts/verify/lib/mutation-runs.sh
source "${REPO_ROOT}/scripts/verify/lib/mutation-runs.sh"
m4_destination "formal-scheduler swift mutants" "$DESTINATION" "set DESTINATION to the iPhone Duo id"
OUT="${MUTANT_LOGS:-${TMPDIR:-/tmp}/formal-scheduler-swift-mutants}"
rm -rf "$OUT"
mkdir -p "$OUT"
n_total=$(grep -c '^## ' "${SCRIPT_DIR}/swift-mutations.txt" || true)
mutation_ids_check "$n_total" "$@"

# One line per block: id, name, file; the patched files land in $OUT/<id>.patched.
perl - "$SCRIPT_DIR/swift-mutations.txt" "$REPO_ROOT" "$OUT" "$@" > "$OUT/blocks.txt" <<'PERL'
use strict; use warnings;
my ($spec, $root, $out, @want) = @ARGV;
my %want = map { $_ => 1 } @want;
local $/;
open my $fh, '<', $spec or die "$spec: $!\n";
my @blocks = split /\n## /, <$fh>; shift @blocks; close $fh;
for my $b (@blocks) {
  my ($head, $body) = split /\n/, $b, 2;
  my ($idname, $file) = split / \| /, $head;
  my ($id, $name) = split / /, $idname, 2;
  next if @want && !$want{$id};
  open my $src, '<', "$root/$file" or die "$file: $!\n";
  my $s = <$src>; close $src;
  my $pairs = 0;
  while ($body =~ /--- old\n(.*?)\n\+\+\+ new\n(.*?)(?=\n--- old\n|\n*\z)/gs) {
    my ($old, $new) = ($1, $2); $pairs++;
    my $count = () = $s =~ /\Q$old\E/g;
    die "$id: anchor occurs $count times: " . substr($old, 0, 60) . "\n" unless $count == 1;
    $s =~ s/\Q$old\E/$new/;
  }
  die "$id: no --- old / +++ new pair\n" unless $pairs;
  open my $o, '>', "$out/$id.patched" or die; print $o $s; close $o;
  print "$id\t$name\t$file\n";
}
PERL

failures=0
current=""
n=$(wc -l < "$OUT/blocks.txt" | tr -d ' ')
mutation_runs_verdict "$n" "$n_total"
completed=false; trap 'exit_status=$?; [[ -n "$current" ]] && git -C "$REPO_ROOT" checkout -- "$current"; [ "$exit_status" -ne 0 ] || [ "$completed" = true ] || exit_status=1; exit "$exit_status"' EXIT  # #139: bash 3.2 enters this trap with $? = 0 after a set -u death, so only a run that set completed=true ends 0
while IFS=$'\t' read -r id name file; do
  current="$file"
  cp "$OUT/$id.patched" "$REPO_ROOT/$file"
  log="$OUT/$id.log"
  verdict=""
  if ! "$REPO_ROOT/scripts/build/xcodebuild-test.sh" build -derivedDataPath "$DERIVED_DATA" -destination "$DESTINATION" > "$log" 2>&1; then
    verdict="ERROR (does not build; log $log)"
  else
    for shards in default all; do
      set +e
      if [[ "$shards" == all ]]; then
        TEST_RUNNER_FSCHED_GRAPH_SHARDS=all "$REPO_ROOT/scripts/build/xcodebuild-test.sh" test -derivedDataPath "$DERIVED_DATA" \
          -destination "$DESTINATION" -only-testing:ParentodoTests/FormalReconcilerGraphReplayTests >> "$log" 2>&1
      else
        "$REPO_ROOT/scripts/build/xcodebuild-test.sh" test -derivedDataPath "$DERIVED_DATA" \
          -destination "$DESTINATION" -only-testing:ParentodoTests/FormalReconcilerGraphReplayTests >> "$log" 2>&1
      fi
      set -e
      first="$(grep -m1 -o 'walks fail; first: .*' "$log" || true)"
      if [[ -n "$first" ]]; then
        verdict="CAUGHT on $shards shards: $(grep -c 'walks fail' "$log") shard(s), ${first:0:220}"
        break
      fi
    done
    [[ -n "$verdict" ]] || verdict="SURVIVED every shard (log $log)"
  fi
  git -C "$REPO_ROOT" checkout -- "$file"
  current=""
  echo "$id $name: $verdict"
  [[ "$verdict" == CAUGHT* ]] || failures=$((failures + 1))
done < "$OUT/blocks.txt"

if [[ $failures -gt 0 ]]; then
  echo "SWIFT MUTANTS: $failures not caught" >&2
  exit 1
fi
echo "SWIFT MUTANTS: all caught"
completed=true
