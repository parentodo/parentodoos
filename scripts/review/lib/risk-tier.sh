# shellcheck shell=bash
# The tier of a landing range for a person and for a script that sources it; also a program:
# bash scripts/review/lib/risk-tier.sh tier|plan <base> <head>.
# risk_tier <base> <head> prints the tier of a landing range in three lines: T0|T1|T2|T3, the sorted comma-separated
# tokens (from docs,tests,scripts,ios,server,policy,gate,config,unknown), one reason sentence. Anything else on line 1
# counts as T3 (fail closed). risk_plan <base> <head> prints the same verdict as KEY=VALUE lines: TIER, TOKENS, REASON,
# GATE, ACCEPTS, RECEIPT, then STEP and HIT lines.
# Both always exit 0, and both run the tier tool as the BASE commit holds it, so a range cannot lower its own tier by
# editing scripts/verify/risk-tier.js. A base with no tool, a base that is not an ancestor of the head, and any failure
# give T3 with the token unknown.
# The checks that bind a landing do not go through this file: merge-gate.js and lib/self-eligible.sh each read the
# base's tool from git themselves, so an edit of this file changes what a person reads, not what may land.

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
  trap 'rm -rf "$dir"' EXIT  # exit-trap-ok: this subshell runs under set +e, and the bash 3.2 exit-0 death needs set -e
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

risk_tier() {
  risk_plan "$@" | sed -n -e 's/^TIER=//p' -e 's/^TOKENS=//p' -e 's/^REASON=//p'
}

if [ "${BASH_SOURCE[0]}" = "$0" ]; then
  set -euo pipefail
  case "${1:-}" in
    tier) shift; risk_tier "$@" ;;
    plan) shift; risk_plan "$@" ;;
    *) echo "usage: risk-tier.sh tier|plan <base> <head>" >&2; exit 2 ;;
  esac
fi
