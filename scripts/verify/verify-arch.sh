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
build_inputs=(ArchitectureRules/Package.swift ArchitectureRules/Package.resolved ArchitectureRules/Sources)
# The tests also read ../scripts/verify/arch-ratchet-baseline.json and, in testAppSourcesPassEveryRule, Parentodo/Sources.
# That one test runs the same check as the architecture-check call below (ArchitectureChecker plus the default
# baseline, as main.swift does), which runs on every call, so the app sources are left out of this key.
test_inputs=("${build_inputs[@]}" ArchitectureRules/Tests ../scripts/verify/arch-ratchet-baseline.json)

# A pass of swift test is a function of its inputs, so a pass recorded for the same digest on this Mac stands. Its
# .build lives in each worktree and takes about 5 minutes cold. A failure records nothing.
test_digest="$(arch_digest tests "${test_inputs[@]}")"
test_stamp="$cache/tests/$test_digest.pass"
if [ -n "$test_digest" ] && [ -f "$test_stamp" ]; then
  echo "architecture tests: cache hit ${test_digest:0:12} (swift test passed on these inputs)"
else
  swift test -c release --package-path ArchitectureRules 2>&1 | tail -4
  if [ "${PIPESTATUS[0]}" -ne 0 ]; then
    status=1
  elif [ -n "$test_digest" ] && [ "$(arch_digest tests "${test_inputs[@]}")" = "$test_digest" ]; then
    mkdir -p "$cache/tests" && : > "$test_stamp"
  fi
fi

# swift test does not relink the CLI, so a checker older than its rules could run here. The CLI is kept per digest of
# its inputs, so every worktree with the same rules shares one build. A miss builds in a scratch path under the build
# volume, apart from swift test's .build and from checks.d/11-architecture.sh, so no build undoes another.
# $scratch ends as the directory whose release/architecture-check runs: the cached copy, or the build's own output.
build_scratch="$cache/verify-arch-build"
build_digest="$(arch_digest checker "${build_inputs[@]}")"
scratch="$cache/verify-arch/${build_digest:-none}"
if [ -n "$build_digest" ] && [ -x "$scratch/release/architecture-check" ]; then
  echo "architecture-check: cache hit ${build_digest:0:12}"
elif swift build -c release --package-path ArchitectureRules --scratch-path "$build_scratch" --product architecture-check 2>&1 | tail -2 && [ "${PIPESTATUS[0]}" -eq 0 ]; then
  scratch="$build_scratch"
  # Kept only when the inputs did not change during the build, so a cached binary always matches its digest.
  if [ -n "$build_digest" ] && [ "$(arch_digest checker "${build_inputs[@]}")" = "$build_digest" ]; then
    mkdir -p "$cache/verify-arch/$build_digest/release" &&
      cp "$build_scratch/release/architecture-check" "$cache/verify-arch/$build_digest/release/architecture-check.$$" &&
      mv "$cache/verify-arch/$build_digest/release/architecture-check.$$" "$cache/verify-arch/$build_digest/release/architecture-check"
  fi
else
  scratch=""
  echo "error: [Architecture] The architecture checker does not build. Fix: run 'swift build -c release --package-path parentodo-ios/ArchitectureRules' and repair the error it prints."
  status=1
fi
if [ -n "$scratch" ]; then
  "$scratch/release/architecture-check" Parentodo/Sources || status=1
fi

# Git hooks run this from scripts/verify/checks.d/31-arch-ratchet-raise.sh.
node "$SCRIPT_DIR/check-arch-ratchet-raise.js" --all || status=1

# Same flags as the Xcode "[Lint] SwiftLint" phase in project.yml (check-verify-arch-parity.js keeps them equal).
swiftlint lint --strict --config .swiftlint.yml --no-cache Parentodo/Sources 2>&1 | tail -2
[ "${PIPESTATUS[0]}" -eq 0 ] || status=1

"$SCRIPT_DIR/check-ds-catalog.sh" || status=1

exit "$status"
