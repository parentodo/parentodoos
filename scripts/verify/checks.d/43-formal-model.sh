#!/usr/bin/env bash
# run-checks: push-range
# run-checks: outside
# run-checks: runner scripts/verify/check-formal-model.js
# run-checks: runner scripts/verify/check-formal-sync.js
# run-checks: runner scripts/verify/lib/repo-files.js
# run-checks: runner scripts/verify/checks.d/40-formal-sync.sh
# FORMAL_TRACES: see scripts/verify/check-formal-model.js. Contract: scripts/verify/checks.d runner passes --staged or --all.
set -euo pipefail
cd "${PARENTODO_CHECK_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)}"
# run-checks: dynamic scripts/verify/check-formal-model.js:93 -> .agents/skills/formal-date-scheduler/check-traces-current.sh .agents/skills/formal-date-scheduler/check.sh
exec node scripts/verify/check-formal-model.js "${@:---all}"
