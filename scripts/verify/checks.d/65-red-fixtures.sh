#!/usr/bin/env bash
# run-checks: tree
# RED-FIXTURE: every check in this folder has a red entry in scripts/verify/red-fixtures.js, and a staged check or red
# test of a delegated entry still fails when the check is replaced by "exit 0" (scripts/verify/check-red-fixtures.js).
# Contract: --staged (pre-commit), --all (pre-push and CI).
set -euo pipefail
cd "${PARENTODO_CHECK_ROOT:-"$(dirname "$0")/../../.."}"
exec node scripts/verify/check-red-fixtures.js "$@"
