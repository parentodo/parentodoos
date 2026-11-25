#!/usr/bin/env bash
# run-checks: push-range
# run-checks: tree
# run-checks: toolchain swift --version
# ArchitectureRules source check ([ARCH:*] rules) on parentodo-ios/Parentodo/Sources.
# The checker binary is cached under <derived-data-root>/architecture-check/<hash of the ArchitectureRules sources>, so
# every worktree with the same rules shares one build. A new version of the rules builds once (about 5 minutes on
# the M4, 7 on an Intel Mac), and the check says so on the terminal before it starts.
# --warm (make setup) only builds that cached checker, so the first commit does not wait for it.
set -euo pipefail
cd "${PARENTODO_CHECK_ROOT:-"$(dirname "$0")/../../.."}"

case "${1:-}" in
  --staged)
    git diff --cached --quiet -- 'parentodo-ios/Parentodo/Sources/*.swift' 'parentodo-ios/ArchitectureRules' scripts/verify/checks.d/11-architecture.sh && exit 0 ;;
  --all|--warm) ;;
  *) echo "usage: 11-architecture.sh --staged|--all|--warm" >&2; exit 2 ;;
esac

package=parentodo-ios/ArchitectureRules
cache="$(scripts/build/build-paths.sh derived-data-root)/architecture-check"
key="$({ git ls-files -s -- "$package"; git diff -- "$package"; } | shasum -a 256 | cut -c1-16)"
binary="$cache/$key/architecture-check"
if [ ! -x "$binary" ]; then
  if ! command -v xcrun >/dev/null 2>&1 || ! command -v swift >/dev/null 2>&1; then
    echo "ARCH: the Swift toolchain (xcrun and swift) is not installed, so the architecture checker cannot be built and the Swift sources cannot be checked, at $package/Package.swift:1. Fix: install Xcode, then run sudo xcode-select -s /Applications/Xcode.app (use the name of your Xcode app). Or run: make setup"
    exit 1
  fi
  note="ARCH: building the architecture checker once for this version of the rules, about 5 minutes. Later runs take under a second."
  { printf '%s\n' "$note" >&3; } 2>/dev/null || printf '%s\n' "$note" >&2
  status=0
  build="$(SDKROOT="$(xcrun --sdk macosx --show-sdk-path)" swift build -c release --package-path "$package" --scratch-path "$cache/build" --product architecture-check 2>&1)" || status=$?
  if [ "$status" -ne 0 ]; then
    printf '%s\n' "$build" | tail -20
    echo "ARCH: the architecture checker does not build, so the Swift sources cannot be checked, at $package/Package.swift:1. Fix: run swift build -c release --package-path $package and repair the error it prints."
    exit 1
  fi
  mkdir -p "$cache/$key"
  cp "$cache/build/release/architecture-check" "$binary.tmp.$$"
  mv "$binary.tmp.$$" "$binary"
fi

[ "${1:-}" != --warm ] || exit 0
status=0
output="$("$binary" parentodo-ios/Parentodo/Sources 2>&1)" || status=$?
[ "$status" -ne 0 ] || exit 0
printf '%s\n' "$output"
echo "ARCH: the Swift sources break an architecture rule at the file:line of each [ARCH:...] error above. Fix: apply the Fix text of each error. Do not edit the rules to make it pass."
exit 1
