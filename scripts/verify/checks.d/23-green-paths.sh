#!/usr/bin/env bash
# run-checks: tree
set -euo pipefail
cd "${PARENTODO_CHECK_ROOT:-"$(dirname "$0")/../../.."}"
exec node scripts/verify/check-green-paths.js "$@"
