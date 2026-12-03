#!/usr/bin/env bash
# run-checks: outside
# run-checks: track A
# FORMAL_SYNC: see scripts/verify/check-formal-sync.js. Contract: scripts/verify/checks.d runner passes --staged or --all.
set -euo pipefail
cd "${PARENTODO_CHECK_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)}"
exec node scripts/verify/check-formal-sync.js "${@:---all}"
