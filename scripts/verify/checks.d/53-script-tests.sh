#!/bin/bash
# run-checks: push-range
# run-checks: tree
# SCRIPT_TESTS: the script tests (scripts/**/*.test.js and parentodo-ios/scripts/**/*.test.js).
# --staged runs the script tests the staged change can affect (scripts/verify/script-test-deps.js --select, from the
# list in scripts/verify/script-test-deps.txt) under the read tracer, and every script test when a file of the selector
# harness is staged or the selector errs. --all only checks that the list names exactly the script test files on disk.
# push-range although a command that is not node is not traced: the merge gate runs every script test (preflight
# check_script_tests), so what the hook misses fails there. The README entry for check 53 has the details.
# Usage: $(basename "$0") --staged | --all   (exit 0 pass, 1 violation)
set -euo pipefail
root="${PARENTODO_CHECK_ROOT:-$(git rev-parse --show-toplevel)}"
mode="${1:---all}"
case "$mode" in --staged|--all) ;; *) echo "usage: $0 --staged|--all" >&2; exit 2 ;; esac
deps="$root/scripts/verify/script-test-deps.js"
# Set by an outer node --test (a script test that commits): with it, the node --test below runs no test and exits 0.
unset NODE_TEST_CONTEXT
# Set by run-checks.sh for this check. A script test that runs a check on its own fixture repo would check this tree
# instead (the tokens, doc-cite and functions-link tests failed that way in the hook).
unset PARENTODO_CHECK_ROOT
# The same for the timing switch of run-checks.sh, the push values of the pre-push hook, and the author, committer and
# editor that git commit exports to its hook: a fixture repo's own -c user.name or base must decide.
unset PARENTODO_CHECKS_TIMING PARENTODO_PUSH_REF PARENTODO_PUSH_BASE GIT_EDITOR \
  GIT_AUTHOR_NAME GIT_AUTHOR_EMAIL GIT_AUTHOR_DATE GIT_COMMITTER_NAME GIT_COMMITTER_EMAIL GIT_COMMITTER_DATE
# One line for the person at the terminal: the runner shows a check's output only when it fails.
say() { { printf '%s\n' "$1" >&3; } 2>/dev/null || printf '%s\n' "$1" >&2; }

if ! command -v node >/dev/null 2>&1; then
  echo "SCRIPT_TESTS:NODE_MISSING: node is not installed, so the script tests cannot run, at scripts/verify/script-test-deps.js:1. Fix: brew install node, or run: make setup INSTALL=1" >&2
  exit 1
fi
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
# The selector's own files (the harness of scripts/verify/script-test-deps.js; script-test-deps.test.js pins that the two
# lists are equal). When one of them is staged, the full set runs as plain node --test, decided here with git alone: a
# broken lister or selector must never decide whether it is tested (review r2 of script-test-deps).
harness_files=(scripts/verify/functions-test-trace.js scripts/verify/lib/test-deps.js scripts/verify/script-test-deps.js
  scripts/verify/script-test-deps.txt scripts/verify/script-test-gate-only.txt scripts/verify/checks.d/53-script-tests.sh
  scripts/verify/lib/changed-paths.js)
harness_staged=""
if [ "$mode" = "--staged" ] && ! git -C "$root" diff --cached --quiet --no-ext-diff -- "${harness_files[@]}"; then
  harness_staged=1
fi
if [ "$mode" = "--staged" ] && [ -z "$harness_staged" ]; then
  # Every staged path, deletions included. Through a file, because a shell variable cannot hold the NUL separators
  # and a git failure must stop the check.
  (cd "$root" && node scripts/verify/lib/changed-paths.js --staged -z) > "$work/changed"
  if [ ! -s "$work/changed" ]; then
    # No changed path is a pass only when git agrees that nothing is staged. A changed-paths.js that lists nothing for
    # a real change would otherwise pass every commit, the one that broke it included.
    git -C "$root" diff --cached --quiet --no-ext-diff && exit 0
    echo "SCRIPT_TESTS:NO_CHANGED_PATHS: git diff --cached shows staged changes, but scripts/verify/lib/changed-paths.js --staged lists no path, so no test could be selected, at scripts/verify/lib/changed-paths.js:1. Fix: run node --test scripts/verify/lib/changed-paths.test.js and repair changed-paths.js; an empty list for a non-empty change is a bug, never a pass." >&2
    exit 1
  fi
fi
(cd "$root" && node "$deps" --current)
# On every run, the list must name exactly the test files find lists. --current, --select and --check take their test
# set from listTests in scripts/verify/script-test-deps.js, which can be wrong on a later tree than the one it was
# committed with: a lister that drops a name no test has yet would hide every later test of that name (pre-review
# attack 2 of r3, A1; review r1 of the delta, B1). LC_ALL=C: in a UTF-8 locale sort -u counts two Hangul names as one
# line (pre-review attack 3, F1).
on_disk=()
for top in scripts parentodo-ios/scripts; do
  [ -d "$root/$top" ] || continue
  while IFS= read -r -d '' one; do on_disk+=("$one"); done < <(cd "$root" && find "$top" -name node_modules -prune -o -name '*.test.js' -type f -print0)
done
listed="$(grep -v '^#' "$root/scripts/verify/script-test-deps.txt" | cut -f1 | LC_ALL=C sort -u)"
found="$([ "${#on_disk[@]}" -eq 0 ] || printf '%s\n' "${on_disk[@]}" | LC_ALL=C sort -u)"
if [ "$listed" != "$found" ]; then
  echo "SCRIPT_TESTS:LIST_MISMATCH: scripts/verify/script-test-deps.txt does not name exactly the script test files on disk ($(LC_ALL=C comm -3 <(printf '%s\n' "$listed") <(printf '%s\n' "$found") | tr -d '\t' | sed -n '1,3p' | tr '\n' ' ')), so the selector's own file list is wrong, at scripts/verify/script-test-deps.js:1. Fix: repair listTests in scripts/verify/script-test-deps.js, then node scripts/verify/script-test-deps.js --record" >&2
  exit 1
fi
# --all runs no test: the merge gate runs every script test, and a full run here would add minutes to each push.
if [ "$mode" = --all ]; then
  say "SCRIPT_TESTS: --all checks only that scripts/verify/script-test-deps.txt names exactly the script test files on disk; the merge gate runs them all."
  exit 0
fi

plan=full
selected=()
if [ -n "$harness_staged" ]; then
  plan=harness
  [ "${#on_disk[@]}" -eq 0 ] || selected=("${on_disk[@]}")
  if [ "${#selected[@]}" -eq 0 ]; then
    echo "SCRIPT_TESTS:NO_TESTS_FOUND: a file of the selector harness is staged, but find lists no *.test.js under scripts or parentodo-ios/scripts, so nothing could run, at scripts/verify/checks.d/53-script-tests.sh:1. Fix: run the check from the repo root of a full checkout." >&2
    exit 1
  fi
  say "SCRIPT_TESTS: full set (${#selected[@]} files, the gate-only ones too): a file of the selector harness is staged, so every script test runs as plain node --test, without the selector."
elif [ "$mode" = "--staged" ]; then
  # A selector that cannot answer (missing, crashed, unknown answer) means the full set, never no test.
  answer="$(cd "$root" && node "$deps" --select < "$work/changed" 2> "$work/why")" || answer=""
  plan="${answer%%$'\n'*}"
  case "$plan" in
    none) say "$(cat "$work/why")"; exit 0 ;;
    full|some)
      rest=""
      [ "$answer" = "$plan" ] || rest="${answer#*$'\n'}"
      while IFS= read -r one; do
        [ -n "$one" ] || continue
        selected+=("$one")
        case "$one" in scripts/*.test.js|parentodo-ios/scripts/*.test.js) [ -f "$root/$one" ] || plan=broken ;; *) plan=broken ;; esac
      done <<<"$rest"
      if [ "$plan" = broken ] || [ "${#selected[@]}" -eq 0 ]; then plan=broken; else say "$(cat "$work/why")"; fi ;;
    *) plan=broken ;;
  esac
  if [ "$plan" = broken ]; then
    say "SCRIPT_TESTS: full set: selector error: scripts/verify/script-test-deps.js --select gave no usable answer ($(tail -n 1 "$work/why" 2>/dev/null || true))"
  fi
fi
# Some script tests load the functions dependencies; the tree under check has none of its own.
[ ! -f "$root/functions/package-lock.json" ] || "$root/scripts/verify/checks.d/50-functions-tests.sh" --link
# One file at a time beside a merge gate on this Mac, or when that cannot be told (the M4 gate quiet rule: no
# multi-file node --test beside a gate).
jobs=1
gate="$root/scripts/build/gate-running.sh"
gate_rc=0
[ ! -x "$gate" ] || "$gate" >/dev/null 2>&1 || gate_rc=$?
# Exit 1 is "no gate". 0 is a gate, and any other exit (a crash) cannot tell, so it counts as a gate too.
if [ -x "$gate" ] && [ "$gate_rc" -eq 1 ]; then
  cores="$(sysctl -n hw.ncpu 2>/dev/null || nproc 2>/dev/null || echo 2)"
  jobs=$(( cores / 2 ))
  [ "$jobs" -le 4 ] || jobs=4
  [ "$jobs" -ge 1 ] || jobs=1
elif [ -x "$gate" ]; then
  say "SCRIPT_TESTS: a merge gate runs on this Mac (scripts/build/gate-running.sh), so the selected tests run one at a time."
fi
status=0
case "$plan" in
  broken) out="$(cd "$root" && node "$deps" --check --jobs "$jobs" 2>&1)" || status=$? ;;
  # Then the traced --check, so a staged list that lacks a real read fails too (pre-review attack of r3, F1).
  harness)
    out="$(cd "$root" && node --test --test-concurrency="$jobs" "${selected[@]}" 2>&1)" || status=$?
    [ "$status" -ne 0 ] || { out="$(cd "$root" && node "$deps" --check --jobs "$jobs" 2>&1)" || status=$?; } ;;
  *) out="$(cd "$root" && node "$deps" --run --jobs "$jobs" "${selected[@]}" 2>&1)" || status=$? ;;
esac
[ "$status" -ne 0 ] || exit 0
log="$(mktemp "${TMPDIR:-/tmp}/parentodo-script-tests.XXXXXX")"
printf '%s\n' "$out" > "$log"
printf '%s\n' "$out" | grep -E '^(not ok |✖ )' | sed -n '1,20p' >&2 || true
echo "SCRIPT_TESTS: the whole test output is in $log" >&2
if ! printf '%s\n' "$out" | grep -E '^SCRIPT_TESTS:' >&2; then
  echo "SCRIPT_TESTS:TESTS_FAILED: script tests failed (listed above) at scripts:1. Fix: run node --test on each file named above, then fix each failing test." >&2
fi
exit 1
