#!/usr/bin/env bash
# run-checks: tree
# run-checks: track B
set -euo pipefail
cd "${PARENTODO_CHECK_ROOT:-"$(dirname "$0")/../../.."}"
exec node scripts/verify/check-green-paths.js "$@"
