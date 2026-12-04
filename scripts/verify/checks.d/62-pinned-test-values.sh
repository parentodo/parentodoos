#!/usr/bin/env bash
# run-checks: commit-msg
# run-checks: outside
# run-checks: track both
# TEST_PINNED_VALUE: see scripts/verify/check-pinned-test-values.js. Git-hook check contract: --staged (pre-commit), --all (pre-push and CI), --commit-msg FILE (commit-msg).
set -euo pipefail
root="${PARENTODO_CHECK_ROOT:-$(git rev-parse --show-toplevel)}"
cd "$root"
exec node "$root/scripts/verify/check-pinned-test-values.js" "$@"
