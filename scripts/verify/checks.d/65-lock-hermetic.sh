#!/usr/bin/env bash
# run-checks: tree
# run-checks: track B
# LOCK_HERMETIC: a test that reads this Mac's dev/build lock (runs a shipped gate-hold-check.sh or gate-running.sh, copies a lock script without re-pointing it, or names the real lock path): see scripts/verify/check-lock-hermeticity.js. Git-hook check contract: --staged (pre-commit), --all (pre-push and CI).
set -euo pipefail
root="${PARENTODO_CHECK_ROOT:-$(git rev-parse --show-toplevel)}"
cd "$root"
exec node "$root/scripts/verify/check-lock-hermeticity.js" "$@"
