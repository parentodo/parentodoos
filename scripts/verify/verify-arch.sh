#!/usr/bin/env bash
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
IOS_DIR="$(cd "$SCRIPT_DIR/../../parentodo-ios" && pwd)"
status=0

cd "$IOS_DIR"

# shellcheck source=../build/lib/input-digest.sh
source "$SCRIPT_DIR/../build/lib/input-digest.sh"
cache="$("$SCRIPT_DIR/../build/build-paths.sh" derived-data-root)/architecture-check"
toolchain="$(swift --version 2>&1; xcode-select -p 2>&1; uname -m)"

# Digest of the files on disk (an untracked rule file compiles in too) plus the toolchain. Empty when any input cannot
# be read: the caller then runs the step, never skips it.
arch_digest() {
  local kind="$1" files
  shift
  files="$(find "$@" -type f ! -name .DS_Store | LC_ALL=C sort)" || return 0
  printf '%s\n' "$files" | input_digest "$IOS_DIR" "verify-arch $kind
$toolchain" || true
}
# The tests also read ../scripts/verify/arch-ratchet-baseline.json and, in testAppSourcesPassEveryRule, Parentodo/Sources.
# That one test runs the same check as git-hook check 11 below (ArchitectureChecker plus the default baseline, as
# main.swift does), which runs on every call or stands on a pass recorded for this tree, so the app sources are left out
# of this key.
test_inputs=(ArchitectureRules/Package.swift ArchitectureRules/Package.resolved ArchitectureRules/Sources ArchitectureRules/Tests ../scripts/verify/arch-ratchet-baseline.json)

# A pass of swift test is a function of its inputs, so a pass recorded for the same digest on this Mac stands, except
# in the merge gate (MERGE_GATE=true reads no pass). .build is per worktree, about 5 minutes cold. A failure records nothing.
test_digest="$(arch_digest tests "${test_inputs[@]}")"
test_stamp="$cache/tests/$test_digest.pass"
if [ -n "$test_digest" ] && [ -f "$test_stamp" ] && [ "${MERGE_GATE:-false}" != true ]; then
  echo "architecture tests: cache hit ${test_digest:0:12} (swift test passed on these inputs)"
else
  swift test -c release --package-path ArchitectureRules 2>&1 | tail -4
  if [ "${PIPESTATUS[0]}" -ne 0 ]; then
    status=1
  elif [ -n "$test_digest" ] && [ "$(arch_digest tests "${test_inputs[@]}")" = "$test_digest" ]; then
    mkdir -p "$cache/tests" && : > "$test_stamp"
  fi
fi

# SwiftLint with the Xcode build's flags and the architecture checker are git-hook checks 10 and 11, which own them
# (check-verify-arch-parity.js keeps check 10's flags equal to the "[Lint] SwiftLint" phase in project.yml). Check 11
# builds the checker once per version of the rules into a cache every worktree shares. Check 15 (the iOS source scans)
# runs here because a merge commit skips the commit hook, so this is where a tree that only a merge makes is scanned.
# Check 14 (only two symlink shapes) runs here because the tier cannot follow every link: a changed middle link of a
# chain, or a changed folder or gitlink above a link's target, gets the tier of its own path (review r3 of
# fix/ios-scan-checks). Every new link outside docs/** makes a design or full change, so it meets check 14 here, which
# refuses every link but the two allowed shapes. A name spelled in another case than its link target (agents.md behind
# CLAUDE.md -> AGENTS.md) is a known gap of the tier: see issue #137 (https://github.com/parentodo/parentodoos/issues/137).
# Through run-checks.sh a pass on this tree from a hook is not run again, except in the merge gate.
"$SCRIPT_DIR/run-checks.sh" --all --only 10-swiftlint,11-architecture,14-symlinks,15-ios-source-scans || status=1

# Git hooks run this from scripts/verify/checks.d/31-arch-ratchet-raise.sh.
node "$SCRIPT_DIR/check-arch-ratchet-raise.js" --all || status=1

"$SCRIPT_DIR/check-ds-catalog.sh" || status=1

exit "$status"
