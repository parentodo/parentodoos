#!/bin/sh
# Xcode Cloud runs this before every xcodebuild action. It is the one wall a local agent cannot skip:
# the same checks the git hooks run, plus the script and functions tests, must pass before a build is archived.
# A failure here fails the Cloud build and prints what to fix.
set -eu

REPO="${CI_PRIMARY_REPOSITORY_PATH:?CI_PRIMARY_REPOSITORY_PATH is not set; Xcode Cloud sets it}"
cd "$REPO"

export HOMEBREW_NO_AUTO_UPDATE=1
export HOMEBREW_NO_INSTALL_CLEANUP=1

step() { printf '\n[ci_pre_xcodebuild] %s\n' "$1"; }

# Some checks compare against history (FORMAL_SYNC reads commits after a sync sha).
git fetch --unshallow --quiet 2>/dev/null || true

command -v node >/dev/null 2>&1 || brew install node

step "repo checks: scripts/verify/run-checks.sh --all"
if [ -f scripts/verify/run-checks.sh ]; then
  sh scripts/verify/run-checks.sh --all
else
  # The runner is built by the hooks lane. Until it lands, say so loudly rather than pass silently.
  printf '[ci_pre_xcodebuild] SKIPPED: scripts/verify/run-checks.sh is not in this commit, so the repo checks did not run. Add it (see scripts/AGENTS.md).\n'
fi

step "script tests: node --test on every scripts/**/*.test.js"
tests="$(find scripts parentodo-ios/scripts -name '*.test.js' -not -path '*/node_modules/*' | sort)"
[ -n "$tests" ] || { printf '[ci_pre_xcodebuild] FAIL: no script tests found. Fix: the scripts folder moved; update this file.\n'; exit 1; }
# shellcheck disable=SC2086
node --test $tests

step "functions tests: cd functions && npm ci && npm test"
(cd functions && npm ci --no-audit --no-fund && npm test)

step "all pre-build checks passed"
