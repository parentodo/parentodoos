#!/usr/bin/env bash
# The commit hook's manifest check (review r6): regenerates every cfg and compares, checks the schema, and prints one
# POLICY line per change to cfgs.txt, the schema, expected.txt or mutations.txt against HEAD. No Java needed.
# Exit codes: 0 current, 1 refused, 2 Node missing.
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
exec bash "${SCRIPT_DIR}/check.sh" --manifest
