#!/usr/bin/env bash
# run-checks: tree
# run-checks: track both
# TIGHT_BOUND: a time bound below its floor in a gated test or script (owner order 2026-11-26): see scripts/verify/check-tight-bounds.js. Git-hook check contract: --staged (pre-commit), --all (pre-push and CI).
set -euo pipefail
root="${PARENTODO_CHECK_ROOT:-$(git rev-parse --show-toplevel)}"
cd "$root"
exec node "$root/scripts/verify/check-tight-bounds.js" "$@"
