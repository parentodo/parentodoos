#!/bin/bash
# Sourced by scripts/verify/run-checks.sh when --track is given. Reads the declared track of every check in $dir and sets
# $tracked to ",<id>," for the checks of $track and the shared ones. A check with no single valid line refuses the run.
check_track() {
  local line count=0 value=""
  while IFS= read -r line; do
    case "$line" in
      "# run-checks: track "*) count=$((count + 1)); value="${line#"# run-checks: track "}" ;;
    esac
  done <<<"$(sed -n '1,10p' "$1" 2>/dev/null)"
  [ "$count" -eq 1 ] || return 1
  case "$value" in A|B|both) printf '%s\n' "$value" ;; *) return 1 ;; esac
}
tracked=","
for check in "$dir"/[0-9][0-9]-*.sh; do
  name="${check##*/}"
  [ -f "$check" ] || continue
  if ! declared_track="$(check_track "$check")"; then
    refuse "RUN-CHECKS: $name has no single valid \"# run-checks: track <A|B|both>\" line in its first 10 lines, so --track $track cannot tell whether it runs, at scripts/verify/checks.d/$name:1. Fix: add exactly one such line in the first 10 lines of scripts/verify/checks.d/$name, then run the same command again."
  fi
  case "$declared_track" in "$track"|both) tracked+="${name%.sh}," ;; esac
done
