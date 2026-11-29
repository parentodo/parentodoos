#!/usr/bin/env bash
# run-checks: push-range
# run-checks: outside
# FORMAL_TRACES: see scripts/verify/check-formal-model.js. Contract: scripts/verify/checks.d runner passes --staged or --all.
set -euo pipefail
cd "${PARENTODO_CHECK_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)}"
exec node scripts/verify/check-formal-model.js "${@:---all}"
