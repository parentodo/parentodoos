#!/usr/bin/env bash
# run-checks: tree
# run-checks: track both
# GLOSSARY: see scripts/verify/check-glossary.js. Contract: scripts/verify/checks.d runner passes --staged or --all.
set -euo pipefail
cd "${PARENTODO_CHECK_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)}"
exec node scripts/verify/check-glossary.js "${@:---all}"
