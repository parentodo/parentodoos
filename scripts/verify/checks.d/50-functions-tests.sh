#!/bin/bash
# run-checks: push-range
# run-checks: tree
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
# Usage: $(basename "$0") --staged | --all | --warm   (exit 0 pass, 1 violation)
set -euo pipefail
root="${PARENTODO_CHECK_ROOT:-$(git rev-parse --show-toplevel)}"
mode="${1:---all}"
case "$mode" in --staged|--all|--warm) ;; *) echo "usage: $0 --staged|--all|--warm" >&2; exit 2 ;; esac
deps="$root/scripts/verify/functions-test-deps.js"
# Set by an outer node --test (a script test that commits): with it, the node --test below runs no test and exits 0.
unset NODE_TEST_CONTEXT
# One line for the person at the terminal: the runner shows a check's output only when it fails.
say() { { printf '%s\n' "$1" >&3; } 2>/dev/null || printf '%s\n' "$1" >&2; }

plan=all
selected=()
if [ "$mode" = "--staged" ]; then
  work="$(mktemp -d)"
  trap 'rm -rf "$work"' EXIT
  # Every staged path, deletions included: a deleted module changes the tests that load it. Through a file, because a
  # shell variable cannot hold the NUL separators and a git failure must stop the check.
  (cd "$root" && node scripts/verify/lib/changed-paths.js --staged -z) > "$work/changed"
  [ -s "$work/changed" ] || exit 0
fi
if [ "$mode" != --warm ] && ! command -v node >/dev/null 2>&1; then
  echo "FUNCTIONS:NODE_MISSING: node is not installed, so the Cloud Functions tests cannot run, at functions/package.json:1. Fix: brew install node, or run: make setup INSTALL=1" >&2
  exit 1
fi
if [ "$mode" = "--staged" ]; then
  # A selector that cannot answer (missing, crashed, unknown answer) means the full set, never no test.
  answer="$(node "$deps" --select < "$work/changed" 2> "$work/why")" || answer=""
  plan="${answer%%$'\n'*}"
  case "$plan" in
    none) say "$(cat "$work/why")"; exit 0 ;;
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
  [ "$plan" != broken ] || say "FUNCTIONS: full set: selector error: scripts/verify/functions-test-deps.js --select gave no usable answer ($(tail -n 1 "$work/why" 2>/dev/null || true))"
fi
source "$root/scripts/build/lib/functions-deps.sh"
modules="$root/functions/node_modules"
if [ "$mode" = --warm ] || ! functions_deps_installed "$modules"; then
  # Only a link or an empty folder is replaced; a folder with files is someone's install and stays.
  if [ "$mode" != --warm ] && [ -e "$modules" ] && [ ! -L "$modules" ] && ! rmdir "$modules" 2>/dev/null; then
    echo "FUNCTIONS:NODE_MODULES_MISSING: functions/node_modules has files but no finished npm install with firebase-admin (node_modules/.package-lock.json and node_modules/firebase-admin), so the install is broken, at functions/package.json:1. Fix: (cd functions && npm ci)" >&2
    exit 1
  fi
  lock="$root/functions/package-lock.json"
  if [ ! -f "$lock" ]; then
    echo "FUNCTIONS:NODE_MODULES_MISSING: functions/package-lock.json is missing, so the functions dependencies cannot be installed, at functions/package.json:1. Fix: git checkout dev/build -- functions/package-lock.json" >&2
    exit 1
  fi
  key="$(cat "$root/functions/package.json" "$lock" | shasum -a 256 | cut -c1-16)"
  cache="$("$root/scripts/build/build-paths.sh" derived-data-root)/functions-node-modules/$key"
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
    node -e 'require("fs").renameSync(process.argv[1], process.argv[2])' "$stage" "$cache" 2>/dev/null || rm -rf "$stage"
  fi
  [ "$mode" = --warm ] || ln -sfn "$cache/node_modules" "$modules"
fi
[ "$mode" != --warm ] || exit 0
status=0
case "$plan" in
  some) out="$(node "$deps" --run "${selected[@]}" 2>&1)" || status=$? ;;
  broken) out="$(cd "$root/functions" && node tools/unit-tests.js 2>&1)" || status=$? ;;
  *) out="$(node "$deps" --check 2>&1)" || status=$? ;;
esac
[ "$status" -ne 0 ] || exit 0
printf '%s\n' "$out" | grep -E '^(not ok |✖ )' | sed -n '1,20p' >&2 || true
if ! printf '%s\n' "$out" | grep -E '^FUNCTIONS:' >&2; then
  echo "FUNCTIONS:TESTS_FAILED: Cloud Functions unit tests failed (listed above) at functions/test:1. Fix: run cd functions && npm test, then fix each failing test." >&2
fi
exit 1
