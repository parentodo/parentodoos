#!/usr/bin/env bash
# run-checks: push-range
# run-checks: tree
# run-checks: toolchain swift --version
# ArchitectureRules source check ([ARCH:*] rules) on parentodo-ios/Parentodo/Sources.
# The checker binary is cached under <derived-data-root>/architecture-check/<key>, where the key hashes what the binary
# is built from (Package.swift, Package.resolved and Sources/, an untracked file there included, never the rule tests,
# which arch-rule-tests.sh keys its swift test pass on) and the toolchain. Every worktree with the same key shares one
# build. A new key builds once (about 5 minutes on the M4, 7 on an Intel Mac), in a scratch path of its own that is
# removed after, so two lanes never wait on one build lock or copy each other's binary; the check says so on the
# terminal before it starts. Each use touches the key's folder. A build first removes the key folders unused for 30
# days and any scratch path older than a day (a build that was killed). The merge gate (MERGE_GATE=true) runs no
# cached binary, since its own user can write that file like a pass: it builds in its scratch path, runs that build,
# and still puts it in the cache for lane runs.
# --warm (make setup) only builds that cached checker, so the first commit does not wait for it. --key prints the key.
# --staged also runs the rule tests (scripts/verify/arch-rule-tests.sh, the same pass stamp as verify-arch.sh) after the
# checker passes, when a file under parentodo-ios/ArchitectureRules is staged: a rule change is judged by its own tests.
# --all, --warm and --key never run swift test (check 32 and the hook e2e tests call --all, and a script test may not
# start a build). The tests build in a scratch path under the cache that every snapshot tree shares.
set -euo pipefail
rules_staged=""
cd "${PARENTODO_CHECK_ROOT:-"$(dirname "$0")/../../.."}"

case "${1:-}" in
  --staged)
    git diff --cached --quiet -- 'parentodo-ios/Parentodo/Sources/*.swift' 'parentodo-ios/ArchitectureRules' scripts/verify/checks.d/11-architecture.sh && exit 0
    rules_staged="$(node scripts/verify/lib/changed-paths.js --staged -- parentodo-ios/ArchitectureRules)" ;;
  --all|--warm|--key) ;;
  *) echo "usage: 11-architecture.sh --staged|--all|--warm|--key" >&2; exit 2 ;;
esac

package=parentodo-ios/ArchitectureRules
cache="$(scripts/build/build-paths.sh derived-data-root)/architecture-check"
inputs=("$package/Package.swift" "$package/Package.resolved" "$package/Sources")
untracked="$(git ls-files -o --exclude-standard -- "${inputs[@]}")"
toolchain="$({ swift --version; xcode-select -p; uname -m; } 2>&1 || true)"
# An untracked file joins the key only when there is one, so the key of a clean checkout stays that of its tree.
key="$({ git ls-files -s -- "${inputs[@]}"; git diff -- "${inputs[@]}"; [ -z "$untracked" ] || { printf '%s\n' "$untracked"; git hash-object --stdin-paths <<<"$untracked"; }; printf '%s\n' "$toolchain"; } | shasum -a 256 | cut -c1-16)"
cached="$cache/$key/architecture-check"
[ "${1:-}" != --key ] || { printf '%s\n' "$key"; exit 0; }
binary="$cached"
if [ -x "$cached" ] && [ "${MERGE_GATE:-false}" != true ]; then
  touch "$cache/$key" 2>/dev/null || true
else
  if ! command -v xcrun >/dev/null 2>&1 || ! command -v swift >/dev/null 2>&1; then
    echo "ARCH: the Swift toolchain (xcrun and swift) is not installed, so the architecture checker cannot be built and the Swift sources cannot be checked, at $package/Package.swift:1. Fix: install Xcode, then run sudo xcode-select -s /Applications/Xcode.app (use the name of your Xcode app). Or run: make setup"
    exit 1
  fi
  note="ARCH: building the architecture checker once for this version of the rules, about 5 minutes. Later runs take under a second."
  [ "${MERGE_GATE:-false}" != true ] || note="ARCH: the merge gate builds the architecture checker itself, about 5 minutes."
  { printf '%s\n' "$note" >&3; } 2>/dev/null || printf '%s\n' "$note" >&2
  mkdir -p "$cache/scratch"
  for old in "$cache"/*/; do
    old="${old%/}"
    if [[ "${old##*/}" =~ ^[0-9a-f]{16}$ ]] && [ -n "$(find "$old" -maxdepth 0 -mmin +43200)" ]; then rm -rf "$old"; fi
  done
  find "$cache/scratch" -mindepth 1 -maxdepth 1 -mmin +1440 -exec rm -rf {} +
  scratch="$cache/scratch/$key.$$"
  trap 'rm -rf "$scratch"' EXIT
  status=0
  build="$(SDKROOT="$(xcrun --sdk macosx --show-sdk-path)" swift build -c release --package-path "$package" --scratch-path "$scratch" --product architecture-check 2>&1)" || status=$?
  if [ "$status" -ne 0 ]; then
    printf '%s\n' "$build" | tail -20
    echo "ARCH: the architecture checker does not build, so the Swift sources cannot be checked, at $package/Package.swift:1. Fix: run swift build -c release --package-path $package and repair the error it prints."
    exit 1
  fi
  mkdir -p "$cache/$key"
  cp "$scratch/release/architecture-check" "$cached.tmp.$$"
  mv "$cached.tmp.$$" "$cached"
  binary="$scratch/release/architecture-check"
fi

[ "${1:-}" != --warm ] || exit 0
status=0
output="$("$binary" parentodo-ios/Parentodo/Sources 2>&1)" || status=$?
if [ "$status" -eq 0 ]; then
  [ -n "$rules_staged" ] || exit 0
  tests_scratch="$cache/tests-build"
  [ "${MERGE_GATE:-false}" != true ] || tests_scratch=""
  output="$(ARCH_TESTS_SCRATCH_PATH="$tests_scratch" scripts/verify/arch-rule-tests.sh 2>&1)" || status=$?
  [ "$status" -ne 0 ] || exit 0
  printf '%s\n' "$output"
  echo "ARCH: the architecture rule tests fail, so a staged rule change breaks what the rules promise, at $package/Tests:1. Fix: run scripts/verify/arch-rule-tests.sh (or swift test -c release --package-path $package), repair the rule or its test at the file:line printed above, and stage again."
  exit 1
fi
printf '%s\n' "$output"
echo "ARCH: the Swift sources break an architecture rule at the file:line of each [ARCH:...] error above. Fix: apply the Fix text of each error. Do not edit the rules to make it pass."
exit 1
