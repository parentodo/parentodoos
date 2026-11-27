#!/usr/bin/env bash
# Sourced by review-receipt.sh: whether a self receipt may cover a range. Which paths a self receipt may cover is the
# tier tool's answer (the RECEIPT floor of landing_plan, lib/risk-tier.sh, judged by the base of the range); the
# conditions on what the range does to tests are here. Uses SPLIT_CHECK from the caller.
# shellcheck source=scripts/review/lib/risk-tier.sh
source "${BASH_SOURCE[0]%/*}/risk-tier.sh"

# The lowest receipt kind that may cover <from>..<to>: self, attack or independent. Anything unclear is independent.
receipt_floor() {
  local floor
  floor="$(landing_plan "$1" "$2" | sed -n 's/^RECEIPT=//p')"
  case "$floor" in self|attack) printf '%s\n' "$floor" ;; *) printf 'independent\n' ;; esac
}

# True when <from>..<to> touches only docs/tests and drops no test or test file (--no-renames shows a rename as a delete). Sets SELF_REASON when it does not.
SELF_REASON=""
self_eligible() {
  local from="$1" to="$2" plan out
  plan="$(landing_plan "$from" "$to")"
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
