#!/usr/bin/env bash
# Sourced by review-receipt.sh: whether a self receipt may cover a range. Which paths a self receipt may cover is the
# tier tool's answer (its RECEIPT floor, judged by the base of the range); the conditions on what the range does to
# tests are here. Uses SPLIT_CHECK from the caller.

# The plan lines of <from>..<to> from scripts/verify/risk-tier.js as <from> holds it. This file reads that copy from git
# itself, so lib/risk-tier.sh of the tree under review has no say in the floor. Prints nothing when <from> has no tool
# or the tool gives no verdict, and every caller reads nothing as independent. This file itself and review-receipt.sh
# still run as the checker's tree holds them.
# A subshell body: the cleanup trap and "set +e" stay out of the script that sourced this file.
base_plan() (
  set +e
  export GIT_NO_REPLACE_OBJECTS=1
  base="$(git rev-parse --verify --quiet --end-of-options "${1:-}^{commit}" 2>/dev/null)" || exit 0
  dir="$(mktemp -d "${TMPDIR:-/tmp}/receipt-floor.XXXXXX")" || exit 0
  trap 'rm -rf "$dir"' EXIT
  git cat-file blob "$base:scripts/verify/risk-tier.js" >"$dir/risk-tier.js" 2>/dev/null || exit 0
  out="$(node "$dir/risk-tier.js" --plan "$base" "${2:-}" 2>/dev/null)" || exit 0
  case "$out" in TIER=T[0-3]$'\n'TOKENS=*) printf '%s\n' "$out" ;; esac
  exit 0
)

# The lowest receipt kind that may cover <from>..<to>: self, attack or independent. Anything unclear is independent.
receipt_floor() {
  local floor
  floor="$(base_plan "$1" "$2" | sed -n 's/^RECEIPT=//p')"
  case "$floor" in self|attack) printf '%s\n' "$floor" ;; *) printf 'independent\n' ;; esac
}

# True when <from>..<to> touches only docs/tests and drops no test or test file (--no-renames shows a rename as a delete). Sets SELF_REASON when it does not.
SELF_REASON=""
self_eligible() {
  local from="$1" to="$2" plan out
  plan="$(base_plan "$from" "$to")"
  if [ -z "$plan" ]; then
    SELF_REASON="independent receipt is required: $from..$to cannot be judged, because its base holds no tier tool that gives a verdict (scripts/verify/risk-tier.js); start the range at a commit that holds one (in a lane: git merge dev/build first)"
    return 1
  fi
  if [ "$(printf '%s\n' "$plan" | sed -n 's/^TIER=//p;s/^TOKENS=/:/p' | tr -d '\n')" = "T0:" ]; then
    SELF_REASON="independent receipt is required: $from..$to changes no files, so there is nothing a self receipt can cover"
    return 1
  fi
  if [ "$(printf '%s\n' "$plan" | sed -n 's/^RECEIPT=//p')" != self ]; then
    out="$(printf '%s\n' "$plan" | sed -n 's/^FLOOR=[a-z]* /  /p')"
    SELF_REASON="independent receipt is required: $from..$to changes files that are not docs or tests:"$'\n'"${out:-  $(printf '%s\n' "$plan" | sed -n 's/^REASON=//p')}"
    return 1
  fi
  # Every rule of the tier tool that takes a test has "test" in its id.
  if printf '%s\n' "$plan" | grep '^HIT=.* [a-z0-9-]*test[a-z0-9-]*$' >/dev/null; then
    command -v node >/dev/null 2>&1 || { SELF_REASON="independent receipt is required: node is missing, so removed tests cannot be ruled out"; return 1; }
    if ! out="$(node "$SPLIT_CHECK" --self "$from" "$to" 2>&1)"; then
      SELF_REASON="independent receipt is required: $from..$to removes or renames tests:"$'\n'"$out"
      return 1
    fi
    # A test that pins a design value may only change under an independent review (check-pinned-test-values.js).
    # Fail closed: a missing checker, or one that cannot run, means no self receipt.
    local pinned="${SPLIT_CHECK%/*}/check-pinned-test-values.js"
    if [ ! -f "$pinned" ]; then
      SELF_REASON="independent receipt is required: $pinned is missing, so pinned design values in tests cannot be ruled out"
      return 1
    fi
    if ! out="$(PARENTODO_CHECK_ROOT="$(git rev-parse --show-toplevel)" node "$pinned" --range "$from..$to" --count 2>&1)"; then
      SELF_REASON="independent receipt is required: the pinned test value check did not run on $from..$to:"$'\n'"$out"
      return 1
    fi
    if [ "$out" != 0 ]; then
      SELF_REASON="independent receipt is required: $from..$to changes $out pinned design value(s) in tests (node scripts/verify/check-pinned-test-values.js --range $from..$to lists them)"
      return 1
    fi
  fi
  return 0
}
