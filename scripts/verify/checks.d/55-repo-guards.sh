#!/usr/bin/env bash
# REPO_GUARDS: see scripts/verify/check-repo-guards.js. Contract: scripts/verify/checks.d runner passes --staged or --all.
set -euo pipefail
cd "${PARENTODO_CHECK_ROOT:-$(cd "${PARENTODO_CHECK_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)}" && pwd)}"
exec node scripts/verify/check-repo-guards.js "${@:---all}"
