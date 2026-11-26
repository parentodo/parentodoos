#!/bin/bash
# run-checks: push-range
# SWIFTLINT_RATCHET: old SwiftLint sites may only go down (scripts/verify/swiftlint-ratchet.json).
set -euo pipefail
exec node "$(dirname "$0")/../check-swiftlint-ratchet.js" "$@"
