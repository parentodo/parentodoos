#!/bin/bash
# run-checks: tree
# run-checks: track A
# FUNCTIONS:*: static rules for Cloud Functions JS (syntax, undefined names, civil dates, clock reads, local-time getters, camelCase write keys, test wiring).
# Usage: $(basename "$0") --staged | --all   (exit 0 pass, 1 violation)
set -euo pipefail
root="${PARENTODO_CHECK_ROOT:-$(git rev-parse --show-toplevel)}"
mode="${1:---all}"
case "$mode" in --staged|--all) ;; *) echo "usage: $0 --staged|--all" >&2; exit 2 ;; esac

exec node "$root/functions/tools/check-functions.js" "$mode"
