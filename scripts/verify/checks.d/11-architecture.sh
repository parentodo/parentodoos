#!/usr/bin/env bash
# ArchitectureRules source check ([ARCH:*] rules) on parentodo-ios/Parentodo/Sources.
# The checker builds once per clone into <git-common-dir>/parentodo-arch-build (about 4 minutes), then rebuilds in seconds.
set -euo pipefail
cd "$(dirname "$0")/../../.."

case "${1:-}" in
  --staged)
    git diff --cached --quiet -- 'parentodo-ios/Parentodo/Sources/*.swift' 'parentodo-ios/ArchitectureRules' && exit 0 ;;
  --all) ;;
  *) echo "usage: 11-architecture.sh --staged|--all" >&2; exit 2 ;;
esac

scratch="$(git rev-parse --path-format=absolute --git-common-dir)/parentodo-arch-build"
package=parentodo-ios/ArchitectureRules
status=0
build="$(SDKROOT="$(xcrun --sdk macosx --show-sdk-path)" swift build -c release --package-path "$package" --scratch-path "$scratch" --product architecture-check 2>&1)" || status=$?
if [ "$status" -ne 0 ]; then
  printf '%s\n' "$build" | tail -20
  echo "ARCH: the architecture checker does not build, so the Swift sources cannot be checked, at $package/Package.swift:1. Fix: run swift build -c release --package-path $package and repair the error it prints."
  exit 1
fi

status=0
output="$("$scratch/release/architecture-check" parentodo-ios/Parentodo/Sources 2>&1)" || status=$?
[ "$status" -ne 0 ] || exit 0
printf '%s\n' "$output"
echo "ARCH: the Swift sources break an architecture rule at the file:line of each [ARCH:...] error above. Fix: apply the Fix text of each error. Do not edit the rules to make it pass."
exit 1
