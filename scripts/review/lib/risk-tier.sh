# shellcheck shell=bash
risk_tier() {
  local out="" tier
  if [ -f "$SCRIPT_DIR/../verify/diff-risk.js" ]; then
    out="$(node "$SCRIPT_DIR/../verify/diff-risk.js" --review-tier "$1" "$2" 2>/dev/null)" || out=""
  fi
  tier="$(printf '%s\n' "$out" | sed -n 1p)"
  case "$tier" in
    T0|T1|T2|T3) printf '%s\n' "$out" | sed -n 1,3p ;;
    *) printf 'T3\nunknown\nreview tier tool not installed\n' ;;
  esac
}
