#!/usr/bin/env bash
# Sourced by review-receipt.sh: which paths a self receipt may cover, and whether a range stays inside them.
# Uses SPLIT_CHECK from the caller.

is_test_path() {
  case "$1" in
    parentodo-ios/ParentodoTests/*|parentodo-ios/ParentodoUITests/*|functions/test/*|scripts/*.test.js) return 0 ;;
  esac
  return 1
}

# AGENTS.md and CLAUDE.md define this gate and agent behavior wherever they sit, so no lane approves them itself.
# docs/ is an allowlist with carve-outs: agent skill configuration (docs/agents), editor config (docs/.obsidian),
# and anything named skills/ or hooks/, which Claude Code can run.
is_self_path() {
  case "${1##*/}" in AGENTS.md|CLAUDE.md) return 1 ;; esac
  is_test_path "$1" && return 0
  case "$1" in
    docs/.obsidian/*|docs/agents/*|*/skills/*|*/hooks/*|*/.claude/*|*/.agents/*) return 1 ;;
    docs/*) return 0 ;;
  esac
  return 1
}

# The root CLAUDE.md puts skills, hooks, .claude and .agents under an independent receipt at any depth, and
# .gitattributes changes what git diff shows these checks. The Macs' disks ignore case.
is_policy_path() {
  local lower
  lower="$(printf '%s' "$1" | LC_ALL=C tr '[:upper:]' '[:lower:]')" || return 0
  case "/$lower" in */.gitattributes|*/skills/*|*/hooks/*|*/.claude/*|*/.agents/*) return 0 ;; esac
  return 1
}

# True when <from>..<to> touches only docs/tests and drops no test or test file (--no-renames shows a rename as a delete). Sets SELF_REASON when it does not.
# <only>, when given, limits which changed files are judged: a newline-framed list of printf %q names, each of which
# must be changed in the range. The test checks still read the whole range.
SELF_REASON=""
self_eligible() {
  # In a UTF-8 locale read -d '' swallows the NUL after a name that ends in a lead byte and loses the next record.
  local LC_ALL=C
  local from="$1" to="$2" only="${3-}" meta path key seen=$'\n' any=0 touches_tests=0 bad="" out old_mode new_mode
  while IFS= read -r -d '' meta; do
    IFS= read -r -d '' path
    if [ -n "$only" ]; then
      printf -v key '%q' "$path"
      case "$only" in *$'\n'"$key"$'\n'*) seen="$seen$key"$'\n' ;; *) continue ;; esac
    fi
    any=1
    read -r old_mode new_mode _ _ status <<<"${meta#:}"
    if [ "$old_mode" = 160000 ] || [ "$new_mode" = 160000 ]; then
      bad="$bad  $path (submodule)"$'\n'
    elif [ "$old_mode" = 120000 ] || [ "$new_mode" = 120000 ]; then
      bad="$bad  $path (symlink)"$'\n'
    elif is_policy_path "$path"; then
      bad="$bad  $path (agent or git configuration)"$'\n'
    elif [ "$status" = D ] && is_test_path "$path"; then
      bad="$bad  $path (test file deleted or renamed)"$'\n'
    elif ! is_self_path "$path"; then
      bad="$bad  $path"$'\n'
    elif is_test_path "$path"; then
      touches_tests=1
    fi
  # Plumbing with --ignore-submodules=none: no user config (diff.relative, diff.ignoreSubmodules) or .gitmodules hides a path.
  done < <(git diff-tree -r -z --no-renames --ignore-submodules=none "$from" "$to")
  while IFS= read -r key; do
    case "$seen" in *$'\n'"$key"$'\n'*) ;; *) [ -z "$key" ] || bad="$bad  $key (not changed in $from..$to)"$'\n' ;; esac
  done <<<"$only"
  if [ "$any" -eq 0 ]; then
    SELF_REASON="independent receipt is required: $from..$to changes no files, so there is nothing a self receipt can cover"
    return 1
  fi
  if [ -n "$bad" ]; then
    SELF_REASON="independent receipt is required: $from..$to changes files that are not docs or tests:"$'\n'"$bad"
    return 1
  fi
  if [ "$touches_tests" -eq 1 ]; then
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
