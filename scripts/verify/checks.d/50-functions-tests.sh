#!/bin/bash
# run-checks: push-range
# run-checks: tree
# run-checks: runner scripts/verify/functions-test-deps.js
# run-checks: runner scripts/verify/functions-test-trace.js
# run-checks: runner scripts/build/lib/functions-deps.sh
# run-checks: runner scripts/build/build-paths.sh
# run-checks: runner functions/tools/unit-tests.js
# run-checks: runner scripts/build/lib/proc-start.sh
# run-checks: track A
# FUNCTIONS:TESTS: the Cloud Functions unit tests (functions/test/*.test.js except the emulator suites).
# --staged runs only the test files that the staged change can affect: a staged test file, and every test that loads
# or reads a staged path according to scripts/verify/functions-test-deps.txt (scripts/verify/functions-test-deps.js
# --select; the list is recorded by running the tests under a read tracer). It prints one line that says which tests
# were selected and why. The selected tests run under the tracer, and a read that the list lacks fails the commit.
# A change to the test harness, and any selector error, runs the full set. A change no test reads runs none.
# --all (by hand, CI) runs every test once under the tracer and fails when the list is incomplete or stale; the merge
# gate runs the same command (scripts/build/local-build.sh run_functions_tests).
# The tree under check has no node_modules when it is a snapshot of a commit, and a new worktree has none either.
# The check then links functions/node_modules to a copy installed once per package-lock.json under
# <derived-data-root>/functions-node-modules, and installs that copy itself (npm ci --ignore-scripts, about a minute) when that copy is missing.
# Installed means npm finished an install (node_modules/.package-lock.json) and firebase-admin resolves
# (scripts/build/lib/functions-deps.sh); an empty folder or an interrupted install is not installed.
# --warm (make setup) only fills that cache; it links nothing, selects nothing and runs no test.
# --link (run-merge-gate.sh, before any gate row) fills the cache when needed and links it, and runs no test.
# Usage: $(basename "$0") --staged | --all | --warm | --link   (exit 0 pass, 1 violation)
# run-checks: dynamic scripts/verify/checks.d/50-functions-tests.sh:73 "$deps" -> scripts/verify/functions-test-deps.js
# run-checks: dynamic scripts/verify/checks.d/50-functions-tests.sh:165 "$deps" -> scripts/verify/functions-test-deps.js
# run-checks: dynamic scripts/verify/checks.d/50-functions-tests.sh:166 tools/unit-tests.js -> functions/tools/unit-tests.js
# run-checks: dynamic scripts/verify/checks.d/50-functions-tests.sh:167 "$deps" -> scripts/verify/functions-test-deps.js
# run-checks: dynamic scripts/verify/functions-test-deps.js:156 --require -> scripts/verify/functions-test-trace.js
# run-checks: dynamic scripts/verify/functions-test-deps.js:157 '...tests.map((test) => path.relative("functions", test))' -> functions/test/*.test.js
# run-checks: dynamic scripts/verify/functions-test-trace.js:24 "node:module" -> none
# run-checks: dynamic scripts/verify/functions-test-trace.js:25 "node:child_process" -> none
# run-checks: dynamic scripts/verify/functions-test-trace.js:27 "node:worker_threads" -> none
# run-checks: dynamic scripts/verify/functions-test-trace.js:156 --require -> scripts/verify/functions-test-trace.js
# run-checks: dynamic functions/tools/unit-tests.js:27 ...process.argv.slice(2) -> functions/test/*.test.js
# run-checks: dynamic functions/tools/unit-tests.js:27 '...unit.map((name) => path.join("test", name))' -> functions/test/*.test.js
set -euo pipefail
root="${PARENTODO_CHECK_ROOT:-$(git rev-parse --show-toplevel)}"
mode="${1:---all}"
case "$mode" in --staged|--all|--warm|--link) ;; *) echo "usage: $0 --staged|--all|--warm|--link" >&2; exit 2 ;; esac
deps="$root/scripts/verify/functions-test-deps.js"
# Every "source" comes before the first EXIT trap: /bin/bash 3.2 ends a script whose "source" names a missing file
# with the status of its EXIT trap, which is 0.
source "$root/scripts/build/lib/functions-deps.sh"
if [ "$mode" = "--staged" ]; then
  source "$root/scripts/verify/lib/select.sh"
  # Every staged path, deletions included: a deleted module changes the tests that load it. Before the EXIT trap,
  # because select_staged ends the check with exit 0 when nothing is staged.
  PARENTODO_CHECK_ROOT="$root" select_staged FUNCTIONS
fi
# Set by an outer node --test (a script test that commits): with it, the node --test below runs no test and exits 0.
unset NODE_TEST_CONTEXT
# One line for the person at the terminal: the runner shows a check's output only when it fails.
say() { { printf '%s\n' "$1" >&3; } 2>/dev/null || printf '%s\n' "$1" >&2; }

plan=all
selected=()
work=""; turn_dir=""; completed=false
trap 'exit_status=$?; [ -z "$turn_dir" ] || functions_install_turn_end "$turn_dir"; [ -z "$work" ] || rm -rf "$work"; [ "$exit_status" -ne 0 ] || [ "$completed" = true ] || exit_status=1; exit "$exit_status"' EXIT  # #139: bash 3.2 enters this trap with $? = 0 after a set -u death, so only a run that set completed=true ends 0
if [ "$mode" = "--staged" ]; then
  # Through a file, because a shell variable cannot hold the NUL separators and a git failure must stop the check.
  work="$(mktemp -d)"
  printf '%s\0' "${SELECTED[@]}" > "$work/changed"
fi
if [ "$mode" != --warm ] && ! command -v node >/dev/null 2>&1; then
  echo "FUNCTIONS:NODE_MISSING: node is not installed, so the Cloud Functions tests cannot run, at functions/package.json:1. Fix: brew install node, or run: make setup INSTALL=1" >&2
  exit 1
fi
if [ "$mode" = "--staged" ]; then
  # A selector that cannot answer (missing, crashed, unknown answer) means the full set, never no test.
  answer="$(node "$deps" --select < "$work/changed" 2> "$work/why")" || answer=""  # green-ok: an empty answer is the broken plan below, which runs the full set
  plan="${answer%%$'\n'*}"
  if [ "$SELECT_SCOPE" = all ] && [ "$plan" != full ]; then plan=own; fi
  case "$plan" in
    own) say "FUNCTIONS: full set: the commit changes a script this check runs, sources or loads, or deletes the test beside one" ;;
    none) say "$(cat "$work/why")"; completed=true; exit 0 ;;  # green-ok: the selector read the staged paths and found no test that reads one; its line, printed here, says so
    full) say "$(cat "$work/why")" ;;
    some)
      rest=""
      [ "$answer" = "$plan" ] || rest="${answer#*$'\n'}"
      while IFS= read -r one; do
        [ -n "$one" ] || continue
        selected+=("$one")
        # Every selected path has to be a test file of this tree; anything else is not an answer.
        case "$one" in functions/test/*.test.js) [ -f "$root/$one" ] || plan=broken ;; *) plan=broken ;; esac
      done <<<"$rest"
      if [ "$plan" = broken ] || [ "${#selected[@]}" -eq 0 ]; then plan=broken; else say "$(cat "$work/why")"; fi ;;
    *) plan=broken ;;
  esac
  [ "$plan" != broken ] || say "FUNCTIONS: full set: selector error: scripts/verify/functions-test-deps.js --select gave no usable answer ($(tail -n 1 "$work/why" 2>/dev/null || true))"  # green-ok: only the selector's last line for this message; the full set runs either way
fi
modules="$root/functions/node_modules"
lock="$root/functions/package-lock.json"
cache=""
if [ -f "$lock" ]; then
  # One hash per file, so no shift of bytes between the two files gives two trees one key.
  key="$({ shasum -a 256 <"$root/functions/package.json"; shasum -a 256 <"$lock"; } | shasum -a 256 | cut -c1-16)"
  cache="$("$root/scripts/build/build-paths.sh" derived-data-root)/functions-node-modules/$key"
  turn_dir="$cache.lock"
fi
# A link counts only when it points at this package-lock.json's cached install. A link made for an older lock kept
# the old dependencies after a lock change, and the gate passed on them (review of 7bb837d3). A real folder counts
# only when npm's record of it lists the versions of functions/package-lock.json (review of 4f47cdc9, finding 2).
if [ "$mode" = --warm ] || ! functions_deps_installed "$modules" \
   || { [ -L "$modules" ] && [ "$(readlink "$modules")" != "$cache/node_modules" ]; } \
   || { [ ! -L "$modules" ] && functions_deps_stale "$modules" "$lock"; }; then
  # Only a link or an empty folder is replaced; a folder with files is someone's install and is refused, not deleted.
  if [ "$mode" != --warm ] && [ -e "$modules" ] && [ ! -L "$modules" ] && ! rmdir "$modules" 2>/dev/null; then
    if functions_deps_installed "$modules"; then
      echo "FUNCTIONS:NODE_MODULES_STALE: functions/node_modules is a folder installed for another package-lock.json (its node_modules/.package-lock.json lists other package versions than functions/package-lock.json), so the tests would run on old dependencies, at functions/package-lock.json:1. Fix: rm -rf functions/node_modules, then run scripts/verify/checks.d/50-functions-tests.sh --link (it links the copy installed once per package-lock.json on the build volume; a folder that npm ci made in functions/ goes stale at the next lock change)" >&2
    else
      echo "FUNCTIONS:NODE_MODULES_MISSING: functions/node_modules has files but no finished npm install with firebase-admin (node_modules/.package-lock.json and node_modules/firebase-admin), so the install is broken, at functions/package.json:1. Fix: rm -rf functions/node_modules, then run scripts/verify/checks.d/50-functions-tests.sh --link (it links the copy installed once per package-lock.json on the build volume; a folder that npm ci made in functions/ goes stale at the next lock change)" >&2
    fi
    exit 1
  fi
  if [ -z "$cache" ]; then
    echo "FUNCTIONS:NODE_MODULES_MISSING: functions/package-lock.json is missing, so the functions dependencies cannot be installed, at functions/package.json:1. Fix: git checkout dev/build -- functions/package-lock.json" >&2
    exit 1
  fi
  # Runs that find no install take turns: one installs, the others wait and then link its copy. Without the turn, a
  # run that found the cache missing could delete the copy another run had just renamed in (review of 4f47cdc9).
  if ! functions_deps_installed "$cache/node_modules"; then functions_install_turn "$cache.lock"; fi
  if ! functions_deps_installed "$cache/node_modules"; then
    # A cache that is not installed is a broken copy; the rename below cannot replace a folder that has files.
    rm -rf "$cache"
    if ! command -v npm >/dev/null 2>&1; then
      echo "FUNCTIONS:NODE_MODULES_MISSING: npm is not installed, so the functions dependencies cannot be installed, at functions/package.json:1. Fix: brew install node, or run: make setup INSTALL=1" >&2
      exit 1
    fi
    note="FUNCTIONS: installing the functions dependencies once for this package-lock.json (npm ci --ignore-scripts, about a minute)."
    { printf '%s\n' "$note" >&3; } 2>/dev/null || printf '%s\n' "$note" >&2
    stage="$cache.tmp.$$"
    rm -rf "$stage"
    mkdir -p "$stage"
    cp "$root/functions/package.json" "$lock" "$stage/"
    if ! out="$(cd "$stage" && npm ci --ignore-scripts --no-audit --no-fund 2>&1)"; then
      printf '%s\n' "$out" | tail -5 >&2
      rm -rf "$stage"
      echo "FUNCTIONS:NODE_MODULES_MISSING: npm ci could not install the functions dependencies (its last lines are above) at functions/package-lock.json:1. Fix: connect to the network, then run the same git command again." >&2
      exit 1
    fi
    if ! functions_deps_installed "$stage/node_modules"; then
      rm -rf "$stage"
      echo "FUNCTIONS:NODE_MODULES_MISSING: npm ci finished but left no firebase-admin or no node_modules/.package-lock.json at functions/package-lock.json:1. Fix: add firebase-admin to functions/package.json dependencies and run (cd functions && npm install); if it is listed, this npm wrote no node_modules/.package-lock.json, so update node and npm (brew upgrade node)." >&2
      exit 1
    fi
    # Two runs can install at once; the first one to finish stays. A rename fails when the target exists, where mv
    # would move the second copy inside the first.
    if ! node -e 'require("fs").renameSync(process.argv[1], process.argv[2])' "$stage" "$cache" 2>/dev/null; then
      rm -rf "$stage"
      if ! functions_deps_installed "$cache/node_modules"; then
        echo "FUNCTIONS:NODE_MODULES_MISSING: the installed functions dependencies could not be moved to $cache, and no other run left an install there, at functions/package-lock.json:1. Fix: rm -rf $cache, then run the same git command again." >&2
        exit 1
      fi
    fi
  fi
  functions_install_turn_end "$cache.lock"
  [ "$mode" = --warm ] || ln -sfn "$cache/node_modules" "$modules"
fi
case "$mode" in --warm|--link) completed=true; exit 0 ;; esac  # green-ok: --warm and --link fill and link the dependency cache and run no test; the runner never passes them
status=0
case "$plan" in
  some) out="$(node "$deps" --run "${selected[@]}" 2>&1)" || status=$? ;;
  broken) out="$(cd "$root/functions" && node tools/unit-tests.js 2>&1)" || status=$? ;;
  *) out="$(node "$deps" --check 2>&1)" || status=$? ;;
esac
if [ "$status" -ne 0 ]; then
  printf '%s\n' "$out" | grep -E '^(not ok |✖ )' | sed -n '1,20p' >&2 || true  # green-ok: prints the failing test names when there are any; the check has failed already
  if ! printf '%s\n' "$out" | grep -E '^FUNCTIONS:' >&2; then
    echo "FUNCTIONS:TESTS_FAILED: Cloud Functions unit tests failed (listed above) at functions/test:1. Fix: run cd functions && npm test, then fix each failing test." >&2
  fi
  exit 1
fi
completed=true
