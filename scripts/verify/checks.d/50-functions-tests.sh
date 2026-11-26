#!/bin/bash
# FUNCTIONS:TESTS: the Cloud Functions unit tests, every functions/test/*.test.js except the emulator suites.
# --staged runs them when a functions/ file is staged, or the shift parity vectors or their generator, which
# functions/test/shift-parity-vectors.test.js regenerates and compares.
# The tree under check has no node_modules when it is a snapshot of a commit, and a new worktree has none either.
# The check then links functions/node_modules to a copy installed once per package-lock.json under
# <derived-data-root>/functions-node-modules, and installs that copy itself (npm ci --ignore-scripts, about a minute) when that copy is missing.
# Installed means npm finished an install (node_modules/.package-lock.json) and firebase-admin resolves
# (scripts/build/lib/functions-deps.sh); an empty folder or an interrupted install is not installed.
# --warm (make setup) only fills that cache; it links nothing and runs no test.
# --link (run-merge-gate.sh, before any gate row) fills the cache when needed and links it, and runs no test.
# Usage: $(basename "$0") --staged | --all | --warm | --link   (exit 0 pass, 1 violation)
set -euo pipefail
root="${PARENTODO_CHECK_ROOT:-$(git rev-parse --show-toplevel)}"
mode="${1:---all}"
case "$mode" in --staged|--all|--warm|--link) ;; *) echo "usage: $0 --staged|--all|--warm|--link" >&2; exit 2 ;; esac

if [ "$mode" = "--staged" ]; then
  staged="$(git -C "$root" diff --cached --name-only)"
  [[ $'\n'"$staged" == *$'\n'functions/* \
    || $'\n'"$staged" == *$'\n'parentodo-ios/ParentodoTests/Fixtures/ShiftParity/* \
    || $'\n'"$staged" == *$'\n'scripts/tools/generate-shift-parity-vectors* ]] || exit 0
fi
if ! command -v node >/dev/null 2>&1; then
  echo "FUNCTIONS:NODE_MISSING: node is not installed, so the Cloud Functions tests cannot run, at functions/package.json:1. Fix: brew install node, or run: make setup INSTALL=1" >&2
  exit 1
fi
source "$root/scripts/build/lib/functions-deps.sh"
modules="$root/functions/node_modules"
lock="$root/functions/package-lock.json"
cache=""
if [ -f "$lock" ]; then
  key="$(cat "$root/functions/package.json" "$lock" | shasum -a 256 | cut -c1-16)"
  cache="$("$root/scripts/build/build-paths.sh" derived-data-root)/functions-node-modules/$key"
fi
# A link counts only when it points at this package-lock.json's cached install. A link made for an older lock kept
# the old dependencies after a lock change, and the gate passed on them (review of 7bb837d3). A real folder stays.
if [ "$mode" = --warm ] || ! functions_deps_installed "$modules" \
   || { [ -L "$modules" ] && [ "$(readlink "$modules")" != "$cache/node_modules" ]; }; then
  # Only a link or an empty folder is replaced; a folder with files is someone's install and stays.
  if [ "$mode" != --warm ] && [ -e "$modules" ] && [ ! -L "$modules" ] && ! rmdir "$modules" 2>/dev/null; then
    echo "FUNCTIONS:NODE_MODULES_MISSING: functions/node_modules has files but no finished npm install with firebase-admin (node_modules/.package-lock.json and node_modules/firebase-admin), so the install is broken, at functions/package.json:1. Fix: (cd functions && npm ci)" >&2
    exit 1
  fi
  if [ -z "$cache" ]; then
    echo "FUNCTIONS:NODE_MODULES_MISSING: functions/package-lock.json is missing, so the functions dependencies cannot be installed, at functions/package.json:1. Fix: git checkout dev/build -- functions/package-lock.json" >&2
    exit 1
  fi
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
case "$mode" in --warm|--link) exit 0 ;; esac
if ! out="$(cd "$root/functions" && node tools/unit-tests.js 2>&1)"; then
  printf '%s\n' "$out" | grep -E '^(not ok |✖ )' | sed -n '1,20p' >&2 || true
  echo "FUNCTIONS:TESTS_FAILED: Cloud Functions unit tests failed (listed above) at functions/test:1. Fix: run cd functions && npm test, then fix each failing test." >&2
  exit 1
fi
