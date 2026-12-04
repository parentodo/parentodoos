#!/usr/bin/env bash
# run-checks: tree
# run-checks: track both
# TEST_NO_SLEEP, TEST_WALL_CLOCK, TEST_TAUTOLOGY: see scripts/verify/check-test-hygiene.js. Git-hook check contract: --staged (pre-commit), --all (pre-push and CI).
set -euo pipefail
root="${PARENTODO_CHECK_ROOT:-$(git rev-parse --show-toplevel)}"
cd "$root"
exec node "$root/scripts/verify/check-test-hygiene.js" "$@"
