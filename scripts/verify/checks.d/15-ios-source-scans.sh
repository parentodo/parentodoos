#!/usr/bin/env bash
# run-checks: tree
# run-checks: track A
# IOS-SCAN: text rules over parentodo-ios/Parentodo/Sources and ParentodoUITests, see scripts/verify/check-ios-source-scans.js. Git-hook check contract: --staged (pre-commit), --all (pre-push and CI).
set -euo pipefail
root="${PARENTODO_CHECK_ROOT:-$(git rev-parse --show-toplevel)}"
cd "$root"
exec node "$root/scripts/verify/check-ios-source-scans.js" "$@"
