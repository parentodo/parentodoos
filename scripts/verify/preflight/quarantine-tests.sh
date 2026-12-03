#!/bin/bash
# The flaky quarantine selection for check_script_tests (scripts/verify/preflight/checks-scripts.sh). Sourced by that
# file, so it reads and writes the caller's globals (root, list, quarantined) and calls its err and warn helpers. The
# registry comes from the tree under check; an active entry is skipped, its id and expiry join the script-test digest
# key, and a malformed registry or one that hides every test refuses the run.
#
# quarantine_command <root> <mode>: the tree's flaky-quarantine module, or a refusal when a registry has no module.
quarantine_command() {
  local root="$1" mode="$2"
  if [ ! -f "$root/scripts/verify/lib/flaky-quarantine.js" ]; then
    [ ! -f "$root/scripts/verify/flaky-quarantine.txt" ] || {
      printf 'FLAKY-QUARANTINE: the tree has scripts/verify/flaky-quarantine.txt but no scripts/verify/lib/flaky-quarantine.js, so no entry can be read, at scripts/verify/flaky-quarantine.txt:1. Fix: restore the module with git checkout dev/build -- scripts/verify/lib/flaky-quarantine.js, or delete the registry.\n' >&2
      return 1
    }
    return 0
  fi
  (cd "$root" && node scripts/verify/lib/flaky-quarantine.js "$mode" "$root")
}
quarantine_key() {
  local root="$1" out
  [ -f "$root/scripts/verify/flaky-quarantine.txt" ] || return 0
  out="$(quarantine_command "$root" key 2>/dev/null)" || return 1
  [ -z "$out" ] || printf '%s\n' "$out"
}

# filter_quarantined <root>: removes every active entry from the caller's `list`, prints each skip and each expiry, and
# fills the caller's `quarantined`. 0 kept at least one test, 1 a malformed registry (err printed), 2 every discovered
# test is quarantined (warn printed).
filter_quarantined() {
  local root="$1" out rc=0 qid qexpiry qowner qreason kept=() f
  out="$(quarantine_command "$root" active 2>&1)" || rc=$?
  if [ "$rc" -ne 0 ]; then
    err "$out"
    return 1
  fi
  if [ -n "$out" ]; then
    while IFS=$'\t' read -r qid qexpiry qowner qreason; do
      [ -n "$qid" ] || continue
      printf 'FLAKY-QUARANTINE: %s skipped until %s, owner %s: %s\n' "$qid" "$qexpiry" "$qowner" "$qreason" >&2
      quarantined+=("$qid")
      kept=()
      for f in ${list[@]+"${list[@]}"}; do
        [ "$f" = "$qid" ] || kept+=("$f")
      done
      list=(${kept[@]+"${kept[@]}"})
    done <<<"$out"
  fi
  out="$(quarantine_command "$root" expired 2>/dev/null)" || out=""
  if [ -n "$out" ]; then
    while IFS=$'\t' read -r qid qexpiry; do
      [ -n "$qid" ] || continue
      printf 'FLAKY-QUARANTINE: %s expired on %s, so it runs normally.\n' "$qid" "$qexpiry" >&2
    done <<<"$out"
  fi
  if [ ${#list[@]} -eq 0 ]; then
    warn "script tests: every discovered test is quarantined (${#quarantined[@]})"
    return 2
  fi
  return 0
}
