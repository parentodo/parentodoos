#!/bin/bash
# FUNCTIONS:TESTS: the Cloud Functions unit tests, every functions/test/*.test.js except the emulator suites.
# Usage: $(basename "$0") --staged | --all   (exit 0 pass, 1 violation)
set -euo pipefail
root="$(git rev-parse --show-toplevel)"
mode="${1:---all}"
case "$mode" in --staged|--all) ;; *) echo "usage: $0 --staged|--all" >&2; exit 2 ;; esac

if [ "$mode" = "--staged" ]; then
  staged="$(git -C "$root" diff --cached --name-only)"
  [[ $'\n'"$staged" == *$'\n'functions/* ]] || exit 0
fi
if [ ! -d "$root/functions/node_modules" ]; then
  echo "FUNCTIONS:NODE_MODULES_MISSING: the functions dependencies are not installed at functions/package.json:1. Fix: cd functions && npm ci" >&2
  exit 1
fi
if ! out="$(cd "$root/functions" && node tools/unit-tests.js 2>&1)"; then
  printf '%s\n' "$out" | grep -E '^(not ok |✖ )' | head -20 >&2 || true
  echo "FUNCTIONS:TESTS_FAILED: Cloud Functions unit tests failed (listed above) at functions/test:1. Fix: run cd functions && npm test, then fix each failing test." >&2
  exit 1
fi
