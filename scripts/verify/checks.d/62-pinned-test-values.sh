#!/usr/bin/env bash
# Git-hook check contract: --staged (pre-commit) or --all (pre-push and CI). Exit 1 prints the problem and its fix.
set -euo pipefail
cd "$(dirname "$0")/../../.."
exec node scripts/verify/check-pinned-test-values.js "$@"
