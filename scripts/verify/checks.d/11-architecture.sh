#!/usr/bin/env bash
# run-checks: push-range
# run-checks: tree
# run-checks: toolchain swift --version
# run-checks: runner scripts/build/build-paths.sh
# run-checks: runner scripts/verify/checks.d/32-arch-baseline-sites.sh
# run-checks: track A
# ArchitectureRules source check ([ARCH:*] rules) on parentodo-ios/Parentodo/Sources.
# The checker binary is cached under <derived-data-root>/architecture-check/<key>, where the key hashes what the binary
# is built from (Package.swift, Package.resolved and Sources/, an untracked file there included, never the rule tests,
# which verify-arch.sh keys its swift test pass on) and the toolchain. Every worktree with the same key shares one
# build. A new key builds once (about 5 minutes on the M4, 7 on an Intel Mac), in a scratch path of its own that is
# removed after, so two lanes never wait on one build lock or copy each other's binary; the check says so on the
# terminal before it starts. Each use touches the key's folder. A build first removes the key folders unused for 30
# days and any scratch path older than a day (a build that was killed). The merge gate (MERGE_GATE=true) runs no
# cached binary, since its own user can write that file like a pass: it builds in its scratch path, runs that build,
# and still puts it in the cache for lane runs.
# --warm (make setup) only builds that cached checker, so the first commit does not wait for it. --key prints the key.
# --staged also runs "swift test" for the rules package when the commit stages a change under it, so a rule test
# fails at the commit that changes it instead of only in the merge gate.
set -euo pipefail
cd "${PARENTODO_CHECK_ROOT:-"$(dirname "$0")/../../.."}"

package=parentodo-ios/ArchitectureRules
case "${1:-}" in
  --staged)
    source scripts/verify/lib/select.sh
    select_staged ARCH -- 'parentodo-ios/Parentodo/Sources/*.swift' 'parentodo-ios/ArchitectureRules'
    # A staged rule or rule test must pass its own suite before the push: the checker build below runs no test, and
    # a rule the push adds has no other gate until the merge gate.
    if ! git diff --cached --quiet -- "$package"; then
      test_status=0
      test_output="$(swift test -c release --package-path "$package" 2>&1)" || test_status=$?
      if [ "$test_status" -ne 0 ]; then
        printf '%s\n' "$test_output" | tail -40
        echo "ARCH: the ArchitectureRules rule tests fail, so a rule that no longer holds cannot pass this check, at $package/Tests:1. Fix: run swift test -c release --package-path $package and repair the failing test or the rule it covers."
        exit 1
      fi
    fi ;;
  --all|--warm|--key) ;;
  *) echo "usage: 11-architecture.sh --staged|--all|--warm|--key" >&2; exit 2 ;;
esac

cache="$(scripts/build/build-paths.sh derived-data-root)/architecture-check"
inputs=("$package/Package.swift" "$package/Package.resolved" "$package/Sources")
untracked="$(git ls-files -o --exclude-standard -- "${inputs[@]}")"
toolchain="$({ swift --version; xcode-select -p; uname -m; } 2>&1 || true)"  # green-ok: the text only keys the cache; a missing toolchain is refused below, where a checker has to be built
# An untracked file joins the key only when there is one, so the key of a clean checkout stays that of its tree.
key="$({ git ls-files -s -- "${inputs[@]}"; git diff -- "${inputs[@]}"; [ -z "$untracked" ] || { printf '%s\n' "$untracked"; git hash-object --stdin-paths <<<"$untracked"; }; printf '%s\n' "$toolchain"; } | shasum -a 256 | cut -c1-16)"
cached="$cache/$key/architecture-check"
[ "${1:-}" != --key ] || { printf '%s\n' "$key"; exit 0; }  # green-ok: --key prints the cache key and judges nothing; the runner never passes it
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
  completed=false; trap 'exit_status=$?; rm -rf "$scratch"; [ "$exit_status" -ne 0 ] || [ "$completed" = true ] || exit_status=1; exit "$exit_status"' EXIT  # #139: bash 3.2 enters this trap with $? = 0 after a set -u death, so only a run that set completed=true ends 0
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

[ "${1:-}" != --warm ] || { completed=true; exit 0; }  # green-ok: --warm (make setup) only builds the cached checker; the runner never passes it
status=0
output="$("$binary" parentodo-ios/Parentodo/Sources 2>&1)" || status=$?
if [ "$status" -ne 0 ]; then
  printf '%s\n' "$output"
  echo "ARCH: the Swift sources break an architecture rule at the file:line of each [ARCH:...] error above. Fix: apply the Fix text of each error. Do not edit the rules to make it pass."
  exit 1
fi
completed=true
# run-checks: dynamic scripts/verify/checks.d/11-architecture.sh:33 swift -> none
# run-checks: dynamic scripts/verify/checks.d/11-architecture.sh:86 "$binary" -> none
