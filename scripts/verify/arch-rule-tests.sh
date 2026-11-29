#!/usr/bin/env bash
# The ArchitectureRules swift test, run once per digest of its inputs. verify-arch.sh and git-hook check 11 (--staged,
# when a file under parentodo-ios/ArchitectureRules is staged) both call it, so they share one pass stamp under
# <derived-data-root>/architecture-check/tests. Exit 0: swift test passed now or on a pass recorded for the same inputs
# on this Mac. Exit 1: swift test failed; nothing is recorded. It prints the last lines of swift test, or the cache hit.
# ARCH_TESTS_SCRATCH_PATH (check 11) keeps the build, swift-syntax included, in a folder every snapshot tree shares:
# a hook runs in a fresh tree whose own .build would be cold every time.
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
IOS_DIR="$(cd "$SCRIPT_DIR/../../parentodo-ios" && pwd)"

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
# That one test runs the same check as git-hook check 11 (ArchitectureChecker plus the default baseline, as
# main.swift does), which runs on every call or stands on a pass recorded for this tree, so the app sources are left out
# of this key.
test_inputs=(ArchitectureRules/Package.swift ArchitectureRules/Package.resolved ArchitectureRules/Sources ArchitectureRules/Tests ../scripts/verify/arch-ratchet-baseline.json)

# A pass of swift test is a function of its inputs, so a pass recorded for the same digest on this Mac stands, except
# in the merge gate (MERGE_GATE=true reads no pass). Its .build lives in each worktree and takes about 5 minutes cold.
# A failure records nothing.
test_digest="$(arch_digest tests "${test_inputs[@]}")"
test_stamp="$cache/tests/$test_digest.pass"
if [ -n "$test_digest" ] && [ -f "$test_stamp" ] && [ "${MERGE_GATE:-false}" != true ]; then
  echo "architecture tests: cache hit ${test_digest:0:12} (swift test passed on these inputs)"
  exit 0
fi
note="ARCH: running the architecture rule tests once for these rules, about 5 minutes when cold. Later runs on the same rules take under a second."
{ printf '%s\n' "$note" >&3; } 2>/dev/null || printf '%s\n' "$note" >&2
scratch_args=()
[ -z "${ARCH_TESTS_SCRATCH_PATH:-}" ] || scratch_args=(--scratch-path "$ARCH_TESTS_SCRATCH_PATH")
swift test -c release --package-path ArchitectureRules ${scratch_args[@]+"${scratch_args[@]}"} 2>&1 | tail -40
[ "${PIPESTATUS[0]}" -eq 0 ] || exit 1
if [ -n "$test_digest" ] && [ "$(arch_digest tests "${test_inputs[@]}")" = "$test_digest" ]; then
  mkdir -p "$cache/tests" && : > "$test_stamp"
fi
exit 0
