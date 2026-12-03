#!/usr/bin/env bash
# run-checks: outside
# run-checks: track both
# TEST_RENAME: see scripts/verify/check-split-equivalence.js (hookMain). Git-hook check contract: --staged (pre-commit), --all (pre-push and CI).
set -euo pipefail
root="${PARENTODO_CHECK_ROOT:-$(git rev-parse --show-toplevel)}"
cd "$root"
exec node "$root/scripts/verify/check-split-equivalence.js" "$@"
