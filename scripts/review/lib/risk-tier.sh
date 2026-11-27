# shellcheck shell=bash
# Sourced by review-receipt.sh; the JS callers run it as a program: bash scripts/review/lib/risk-tier.sh tier|plan|landing-plan <base> <head>.
# risk_tier <base> <head> prints the tier of a landing range in three lines: T0|T1|T2|T3, the sorted comma-separated
# tokens (from docs,tests,scripts,ios,server,policy,gate,config,unknown), one reason sentence. Anything else on line 1
# counts as T3 (fail closed). risk_plan <base> <head> prints the same verdict as KEY=VALUE lines: TIER, TOKENS, REASON,
# GATE, ACCEPTS, RECEIPT, then STEP and HIT lines.
# Both always exit 0, and both run the tier tool as the BASE commit holds it, so a range cannot lower its own tier by
# editing scripts/verify/risk-tier.js. A base with no tool, a base that is not an ancestor of the head, and any failure
# give T3 with the token unknown.
# landing_plan <base> <head> is risk_plan for a checker that also has to judge history: a base from before the tier
# tool has no copy to run, so the copy beside this file judges it. Every base after the tool landed holds its own copy.

_risk_unknown() {
  printf 'TIER=T3\nTOKENS=unknown\nREASON=%s\nGATE=full\nACCEPTS=full\nRECEIPT=independent\n' "$1"
}

# A subshell body: the cleanup trap and "set +e" stay out of the script that sourced this file.
risk_plan() (
  set +e
  export GIT_NO_REPLACE_OBJECTS=1
  base="$(git rev-parse --verify --quiet --end-of-options "${1:-}^{commit}" 2>/dev/null)" && [ $# -eq 2 ] \
    && head="$(git rev-parse --verify --quiet --end-of-options "$2^{commit}" 2>/dev/null)" \
    || { _risk_unknown "The range needs two commits, <base> and <head>."; exit 0; }
  dir="$(mktemp -d "${TMPDIR:-/tmp}/risk-tier.XXXXXX")" || { _risk_unknown "There is no temp folder for the base copy of the tier tool."; exit 0; }
  trap 'rm -rf "$dir"' EXIT
  if ! git show "$base:scripts/verify/risk-tier.js" >"$dir/risk-tier.js" 2>/dev/null; then
    _risk_unknown "The base ${base:0:12} has no tier tool (scripts/verify/risk-tier.js)."
    exit 0
  fi
  _risk_run "$dir/risk-tier.js" "$base" "$head"
  exit 0
)

_risk_run() {
  local out
  out="$(node "$1" --plan "$2" "$3" 2>/dev/null)" || out=""
  case "$out" in
    TIER=T[0-3]$'\n'TOKENS=*) printf '%s\n' "$out" ;;
    *) _risk_unknown "The tier tool for the base ${2:0:12} gave no verdict." ;;
  esac
}

_RISK_OWN_TOOL="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../verify" 2>/dev/null && pwd)/risk-tier.js"
landing_plan() {
  if [ $# -ne 2 ] || GIT_NO_REPLACE_OBJECTS=1 git cat-file -e "$1^{commit}:scripts/verify/risk-tier.js" 2>/dev/null; then
    risk_plan "$@"
  else
    _risk_run "$_RISK_OWN_TOOL" "$1" "$2" || true
  fi
}

risk_tier() {
  risk_plan "$@" | sed -n -e 's/^TIER=//p' -e 's/^TOKENS=//p' -e 's/^REASON=//p'
}

if [ "${BASH_SOURCE[0]}" = "$0" ]; then
  set -euo pipefail
  case "${1:-}" in
    tier) shift; risk_tier "$@" ;;
    plan) shift; risk_plan "$@" ;;
    landing-plan) shift; landing_plan "$@" ;;
    *) echo "usage: risk-tier.sh tier|plan|landing-plan <base> <head>" >&2; exit 2 ;;
  esac
fi
