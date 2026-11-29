#!/usr/bin/env bash
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
IOS_DIR="$(cd "$SCRIPT_DIR/../../parentodo-ios" && pwd)"
status=0

cd "$IOS_DIR"

# The rule tests (a swift test pass kept per digest of its inputs) are shared with git-hook check 11: arch-rule-tests.sh.
"$SCRIPT_DIR/arch-rule-tests.sh" || status=1

# SwiftLint with the Xcode build's flags and the architecture checker are git-hook checks 10 and 11, which own them
# (check-verify-arch-parity.js keeps check 10's flags equal to the "[Lint] SwiftLint" phase in project.yml). Check 11
# builds the checker once per version of the rules into a cache every worktree shares. Through run-checks.sh a pass on
# this tree from a hook is not run again, except in the merge gate.
"$SCRIPT_DIR/run-checks.sh" --all --only 10-swiftlint,11-architecture || status=1

# Git hooks run this from scripts/verify/checks.d/31-arch-ratchet-raise.sh.
node "$SCRIPT_DIR/check-arch-ratchet-raise.js" --all || status=1

"$SCRIPT_DIR/check-ds-catalog.sh" || status=1

exit "$status"
