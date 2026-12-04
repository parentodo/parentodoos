#!/usr/bin/env bash
# run-checks: outside
# run-checks: track both
# DOC_LINE_EOF and DOC_LINE_DRIFT: see scripts/verify/check-doc-line-cites.js. Git-hook check contract: --staged (pre-commit), --all (pre-push and CI).
set -euo pipefail
root="${PARENTODO_CHECK_ROOT:-$(git rev-parse --show-toplevel)}"
cd "$root"
exec node "$root/scripts/verify/check-doc-line-cites.js" "$@"
