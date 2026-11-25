#!/usr/bin/env bash
# run-checks: tree
# An executable shell script that runs a pipeline must set pipefail (check-shell-pipefail.js).
set -euo pipefail
cd "${PARENTODO_CHECK_ROOT:-"$(dirname "$0")/../../.."}"
exec node scripts/verify/check-shell-pipefail.js "$@"
