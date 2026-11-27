#!/usr/bin/env bash
# Sourced by review-receipt.sh: which paths a self receipt may cover and whether a range stays inside them, and the
# floor and tier an attack receipt needs (attack_eligible). Uses SPLIT_CHECK, is_ancestor and risk_tier from the caller.

is_test_path() {
  case "$1" in
    parentodo-ios/ParentodoTests/*|parentodo-ios/ParentodoUITests/*|functions/test/*|scripts/*.test.js) return 0 ;;
  esac
  return 1
}

# Policy and agent configuration, wherever it sits: AGENTS.md and CLAUDE.md define this gate and agent behavior, the
# root README.md and GLOSSARY.md are policy, docs/agents is agent skill configuration, docs/.obsidian editor config,
# and Claude Code can run anything under skills/, hooks/, .claude/ or .agents/. The one list of these paths.
is_policy_path() {
  case "${1##*/}" in AGENTS.md|CLAUDE.md) return 0 ;; esac
  case "$1" in
    README.md|GLOSSARY.md|docs/.obsidian/*|docs/agents/*) return 0 ;;
    skills/*|hooks/*|.claude/*|.agents/*|*/skills/*|*/hooks/*|*/.claude/*|*/.agents/*) return 0 ;;
  esac
  return 1
}

# The files that judge receipts and landings, or decide whether the judge runs: the receipt tool, the checks and the
# tier tool, the hooks and their installer, CI, and the submodule list.
is_judge_path() {
  case "$1" in
    scripts/review/*|scripts/verify/*|scripts/build/*|scripts/review-receipt.sh|scripts/install-git-hooks.sh|scripts/setup.sh|.github/*|.gitmodules) return 0 ;;
  esac
  return 1
}

# docs/ and tests, without policy paths. A test file counts as a test wherever it sits.
is_self_path() {
  case "${1##*/}" in AGENTS.md|CLAUDE.md) return 1 ;; esac
  is_test_path "$1" && return 0
  is_policy_path "$1" && return 1
  case "$1" in docs/*) return 0 ;; esac
  return 1
}

# range_test_rule <from> <to>: for a range that touches test files, no test is removed, renamed or disabled and no
# pinned design value changes. Fails closed: a checker that is missing or cannot run refuses. TEST_REASON says why.
TEST_REASON=""
range_test_rule() {
  local from="$1" to="$2" out
  command -v node >/dev/null 2>&1 || { TEST_REASON="node is missing, so removed tests cannot be ruled out"; return 1; }
  if ! out="$(node "$SPLIT_CHECK" --self "$from" "$to" 2>&1)"; then
    TEST_REASON="$from..$to removes or renames tests:"$'\n'"$out"
    return 1
  fi
  # A test that pins a design value may only change under an independent review (check-pinned-test-values.js).
  local pinned="${SPLIT_CHECK%/*}/check-pinned-test-values.js"
  if [ ! -f "$pinned" ]; then
    TEST_REASON="$pinned is missing, so pinned design values in tests cannot be ruled out"
    return 1
  fi
  if ! out="$(PARENTODO_CHECK_ROOT="$(git rev-parse --show-toplevel)" node "$pinned" --range "$from..$to" --count 2>&1)"; then
    TEST_REASON="the pinned test value check did not run on $from..$to:"$'\n'"$out"
    return 1
  fi
  if [ "$out" != 0 ]; then
    TEST_REASON="$from..$to changes $out pinned design value(s) in tests (node scripts/verify/check-pinned-test-values.js --range $from..$to lists them)"
    return 1
  fi
}

# True when <from>..<to> touches only docs/tests and drops no test or test file (--no-renames shows a rename as a delete). Sets SELF_REASON when it does not.
SELF_REASON=""
self_eligible() {
  local from="$1" to="$2" meta path any=0 touches_tests=0 bad="" old_mode new_mode
  while IFS= read -r -d '' meta; do
    IFS= read -r -d '' path
    any=1
    read -r old_mode new_mode _ _ status <<<"${meta#:}"
    if [ "$old_mode" = 160000 ] || [ "$new_mode" = 160000 ]; then
      bad="$bad  $path (submodule)"$'\n'
    elif [ "$status" = D ] && is_test_path "$path"; then
      bad="$bad  $path (test file deleted or renamed)"$'\n'
    elif ! is_self_path "$path"; then
      bad="$bad  $path"$'\n'
    elif is_test_path "$path"; then
      touches_tests=1
    fi
  done < <(git -c core.quotePath=false diff --raw -z --no-renames "$from" "$to")
  if [ "$any" -eq 0 ]; then
    SELF_REASON="independent receipt is required: $from..$to changes no files, so there is nothing a self receipt can cover"
    return 1
  fi
  if [ -n "$bad" ]; then
    SELF_REASON="independent receipt is required: $from..$to changes files that are not docs or tests:"$'\n'"$bad"
    return 1
  fi
  if [ "$touches_tests" -eq 1 ] && ! range_test_rule "$from" "$to"; then
    SELF_REASON="independent receipt is required: $TEST_REASON"
    return 1
  fi
  return 0
}

# The words line 2 of the tier tool's answer may hold (the interface with its owner). ATTACK_TOKENS_REFUSED names the
# words that keep the independent review even at T0-T2; it is empty, so the tier decides.
RISK_TOKENS="docs tests scripts ios server policy gate config unknown"
ATTACK_TOKENS_REFUSED=""

# tier_parse <exit status> <output of risk_tier>: TIER, TIER_TOKENS and TIER_SENTENCE hold the answer. Only a clean
# answer counts: exit 0, three lines, line 1 T0|T1|T2|T3, line 2 sorted comma-separated words of RISK_TOKENS, line 3 not
# empty. Anything else is T3, and so is an answer whose words hold "unknown" or one of ATTACK_TOKENS_REFUSED.
tier_parse() {
  local status="$1" out="$2" tier words sentence word
  TIER=T3; TIER_TOKENS=unknown; TIER_SENTENCE="the tier tool gave no answer of three lines (T0|T1|T2|T3, sorted reason words, one sentence)"
  [ "$status" = 0 ] && [ "$(printf '%s\n' "$out" | wc -l | tr -d ' ')" = 3 ] || return 0
  tier="$(sed -n 1p <<< "$out")"; words="$(sed -n 2p <<< "$out")"; sentence="$(sed -n 3p <<< "$out")"
  case "$tier" in T0|T1|T2|T3) ;; *) return 0 ;; esac
  [[ "$words" =~ ^[a-z]+(,[a-z]+)*$ ]] && [ -n "${sentence//[[:space:]]/}" ] || return 0
  [ "$(tr ',' '\n' <<< "$words" | LC_ALL=C sort -u | paste -sd, -)" = "$words" ] || return 0
  for word in ${words//,/ }; do case " $RISK_TOKENS " in *" $word "*) ;; *) return 0 ;; esac; done
  TIER_TOKENS="$words"; TIER_SENTENCE="$sentence"
  for word in unknown $ATTACK_TOKENS_REFUSED; do case ",$words," in *",$word,"*) return 0 ;; esac; done
  TIER="$tier"
}

# attack_eligible <from> <to>: whether THIS copy of the tool lets an attack receipt cover the range. First the floor,
# whatever the tier says: no judge or policy file, no submodule link, the test protections. Then the tier: T0, T1 or T2.
# Sets ATTACK_REASON when it refuses, and TIER, TIER_TOKENS, TIER_SENTENCE when it does not.
ATTACK_REASON=""
attack_eligible() {
  local from="$1" to="$2" meta path any=0 touches_tests=0 old_mode new_mode status=0 out
  local fix="Fix: get an independent review and record it with --reviewer, --report and --evidence; keep the Pre-review attack section."
  if ! is_ancestor "$from" "$to"; then
    ATTACK_REASON="ATTACK-FLOOR: $from is not an ancestor of $to, so $from..$to is no landing. $fix"
    return 1
  fi
  while IFS= read -r -d '' meta; do
    IFS= read -r -d '' path
    any=1
    read -r old_mode new_mode _ _ status <<<"${meta#:}"
    if [ "$old_mode" = 160000 ] || [ "$new_mode" = 160000 ]; then
      ATTACK_REASON="ATTACK-FLOOR: $from..$to changes a submodule link: $path (submodule). $fix"; return 1
    elif is_judge_path "$path" || is_policy_path "$path"; then
      ATTACK_REASON="ATTACK-FLOOR: $from..$to changes a file that judges receipts or sets policy: $path. $fix"; return 1
    elif [ "$status" = D ] && is_test_path "$path"; then
      ATTACK_REASON="ATTACK-FLOOR: $from..$to drops a test file: $path (test file deleted or renamed). $fix"; return 1
    elif is_test_path "$path"; then
      touches_tests=1
    fi
  done < <(git -c core.quotePath=false diff --raw -z --no-renames "$from" "$to")
  if [ "$any" -eq 0 ]; then
    ATTACK_REASON="ATTACK-FLOOR: $from..$to changes no files, so there is nothing an attack receipt can cover. $fix"
    return 1
  fi
  if [ "$touches_tests" -eq 1 ] && ! range_test_rule "$from" "$to"; then
    ATTACK_REASON="ATTACK-FLOOR: $TEST_REASON"$'\n'"$fix"
    return 1
  fi
  status=0
  out="$(risk_tier "$from" "$to" 2>/dev/null)" || status=$?
  tier_parse "$status" "$out"
  case "$TIER" in T0|T1|T2) return 0 ;; esac
  ATTACK_REASON="ATTACK-TIER: $from..$to is $TIER ($TIER_TOKENS: $TIER_SENTENCE); an attack receipt covers T0, T1 or T2 only. $fix"
  return 1
}
