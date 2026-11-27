#!/usr/bin/env bash
# run-checks: tree
# TOKENS: generated DSColor/DSFont/DSDimension must match tokens/tokens.json, and token pairs must keep WCAG contrast.
# Contract: scripts/verify/checks.d runner passes --staged or --all.
#   --all     checks the working tree
#   --staged  checks the git index (what will be committed), so a staged tokens.json with unstaged generated files fails
set -euo pipefail
cd "${PARENTODO_CHECK_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)}"
mode="${1:---all}"
root="."
TOKEN_DIR=parentodo-ios/Parentodo/Sources/DesignSystem/Tokens
if [ "$mode" = "--staged" ]; then
  source scripts/verify/lib/select.sh
  select_staged TOKENS -- tokens/ parentodo-ios/Parentodo/Sources/DesignSystem/Tokens/ 'scripts/tools/generate-tokens*' 'scripts/tools/check-token-contrast*' 'scripts/tools/token-contrast*'
  root="$(mktemp -d)"
  trap 'rm -rf "$root"' EXIT
  git checkout-index --prefix="$root/" -- tokens/tokens.json "$TOKEN_DIR/DSColor.swift" "$TOKEN_DIR/DSFont.swift" "$TOKEN_DIR/DSDimension.swift" \
    scripts/tools/token-contrast-pairs.json scripts/tools/token-contrast-baseline.json
fi
rc=0
generated=0
output="$(node scripts/tools/generate-tokens.js --check --root "$root" 2>&1)" || generated=$?
if [ "$generated" -ne 0 ]; then
  # The generator's "error: [TOKENS] ..." lines become this folder's contract line; any other line (a crash) stays as it
  # is, and a failure with no "error: [TOKENS]" line gets one contract line that names the crash: the line node prints
  # before the first stack frame, whatever the error is called, else the exit status and the last line.
  printf '%s\n' "$output" | LC_ALL=C ended="exit $generated" awk 'BEGIN { ended = ENVIRON["ended"] }
    /^error: \[TOKENS\] [^ ]+ does not match tokens\/tokens\.json\./ {
      printf "TOKENS: %s does not match tokens/tokens.json, the file it is generated from, at %s:1. Fix: do not edit it. Change tokens/tokens.json, then run: node scripts/tools/generate-tokens.js. Commit tokens.json and the 3 generated files together.\n", $3, $3
      found = 1; next
    }
    /^error: \[TOKENS\] / {
      sub(/^error: \[TOKENS\] /, "")
      printf "TOKENS: the generator could not compare the token files (%s) at tokens/tokens.json:1. Fix: repair what that message names, then run: node scripts/tools/generate-tokens.js --check.\n", $0
      found = 1; next
    }
    { print }
    /^    at / { if (why == "") why = head; next }
    /^[ \t]*$/ { blank = 1; next }
    { if (blank || head == "") head = $0; blank = 0; last = $0 }
    END {
      if (why == "") why = (last == "" ? ended ", and it printed nothing" : ended " with no stack trace; its last line: " last)
      if (!found) printf "TOKENS: the generator stopped before it compared the token files (%s) at tokens/tokens.json:1. Fix: repair what that error names (a SyntaxError means tokens/tokens.json is not valid JSON), then run: node scripts/tools/generate-tokens.js --check.\n", why
    }' >&2
  rc=1
fi
node scripts/tools/check-token-contrast.js --root "$root" || rc=1
exit $rc
