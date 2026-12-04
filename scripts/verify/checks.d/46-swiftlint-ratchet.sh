#!/bin/bash
# run-checks: push-range
# run-checks: tree
# run-checks: toolchain swiftlint version
# run-checks: runner scripts/verify/check-swiftlint-ratchet.js
# run-checks: track A
# SWIFTLINT_RATCHET: old SwiftLint sites may only go down (scripts/verify/swiftlint-ratchet.json).
set -euo pipefail
exec node "$(dirname "$0")/../check-swiftlint-ratchet.js" "$@"
