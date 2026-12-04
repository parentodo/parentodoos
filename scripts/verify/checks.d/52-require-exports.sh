#!/bin/bash
# run-checks: tree
# run-checks: track both
# REQUIRE:*: every name taken from a relative require in functions/ and scripts/ is one the target module exports.
# Usage: $(basename "$0") --staged | --all   (exit 0 pass, 1 violation)
set -euo pipefail
root="${PARENTODO_CHECK_ROOT:-$(git rev-parse --show-toplevel)}"
mode="${1:---all}"
case "$mode" in --staged|--all) ;; *) echo "usage: $0 --staged|--all" >&2; exit 2 ;; esac

exec node "$root/scripts/verify/check-require-exports.js" "$mode"
