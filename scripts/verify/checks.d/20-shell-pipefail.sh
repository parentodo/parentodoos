#!/usr/bin/env bash
# run-checks: tree
# run-checks: track B
# An executable shell script that runs a pipeline must set pipefail (check-shell-pipefail.js), and the EXIT trap of a
# set -e script must read a completion flag (lib/exit-trap-flag.js, #139).
set -euo pipefail
cd "${PARENTODO_CHECK_ROOT:-"$(dirname "$0")/../../.."}"
exec node scripts/verify/check-shell-pipefail.js "$@"
