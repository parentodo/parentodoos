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

is_test_path() {
  case "$1" in
    parentodo-ios/ParentodoTests/*|parentodo-ios/ParentodoUITests/*|functions/test/*|scripts/*.test.js) return 0 ;;
  esac
  return 1
}

# AGENTS.md and CLAUDE.md define this gate and agent behavior wherever they sit, so no lane approves them itself.
# docs/ is an allowlist with carve-outs: agent skill configuration (docs/agents), editor config (docs/.obsidian),
# and anything named skills/ or hooks/, which Claude Code can run. The Macs' disks ignore case, so policy names compare
# lower-cased (issue #137).
is_self_path() {
  local lower
  lower="$(printf '%s' "$1" | LC_ALL=C tr '[:upper:]' '[:lower:]')" || return 1
  case "${lower##*/}" in agents.md|claude.md) return 1 ;; esac
  is_test_path "$1" && return 0
  case "$lower" in
    docs/.obsidian/*|docs/agents/*|*/skills/*|*/hooks/*|*/.claude/*|*/.agents/*) return 1 ;;
  esac
  case "$1" in docs/*) return 0 ;; esac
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

# <from>..<to> changes a test: no test may be removed or renamed, and no pinned design value may change. Sets
# SELF_REASON and returns 1 when one does.
self_tests_ok() {
  local from="$1" to="$2" out pinned
  command -v node >/dev/null 2>&1 || { SELF_REASON="independent receipt is required: node is missing, so removed tests cannot be ruled out"; return 1; }
  if ! out="$(node "$SPLIT_CHECK" --self "$from" "$to" 2>&1)"; then
    SELF_REASON="independent receipt is required: $from..$to removes or renames tests:"$'\n'"$out"
    return 1
  fi
  # A test that pins a design value may only change under an independent review (check-pinned-test-values.js).
  # Fail closed: a missing checker, or one that cannot run, means no self receipt.
  pinned="${SPLIT_CHECK%/*}/check-pinned-test-values.js"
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
  return 0
}

# True when <from>..<to> touches only docs/tests and drops no test or test file (--no-renames shows a rename as a delete). Sets SELF_REASON when it does not.
# <only>, when given, limits which changed files are judged: a newline-framed list of printf %q names, each of which
# must be changed in the range. The test checks still read the whole range.
SELF_REASON=""
self_eligible() {
  # In a UTF-8 locale read -d '' swallows the NUL after a name that ends in a lead byte and loses the next record.
  local LC_ALL=C
  local from="$1" to="$2" only="${3-}" plan out meta path key seen=$'\n' any=0 touches_tests=0 bad="" old_mode new_mode status
  if [ -z "$only" ]; then
    # The tier table has no row for a symlink or for a .gitattributes at any depth, and its submodule row words its
    # refusal differently; these three are refused here first. Plumbing with --ignore-submodules=none: no user config
    # (diff.relative, diff.ignoreSubmodules) or .gitmodules hides a path.
    while IFS= read -r -d '' meta; do
      IFS= read -r -d '' path
      read -r old_mode new_mode _ _ status <<<"${meta#:}"
      if [ "$old_mode" = 120000 ] || [ "$new_mode" = 120000 ]; then
        bad="$bad  $path (symlink)"$'\n'
      elif [ "$old_mode" = 160000 ] || [ "$new_mode" = 160000 ]; then
        bad="$bad  $path (submodule)"$'\n'
      elif is_policy_path "$path"; then
        bad="$bad  $path (agent or git configuration)"$'\n'
      fi
    done < <(git diff-tree -r -z --no-renames --ignore-submodules=none "$from" "$to")
    if [ -n "$bad" ]; then
      SELF_REASON="independent receipt is required: $from..$to changes files that are not docs or tests:"$'\n'"$bad"
      return 1
    fi
    # The base's tier tool says which paths a self receipt may cover. No verdict from it, or a floor above self, refuses.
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
  fi
  # The tier table has no row for a symlink or for a .gitattributes at any depth, so those are refused here. A chain
  # passes <only>, the paths no independent link changed, and every rule below judges those paths alone.
  # Plumbing with --ignore-submodules=none: no user config (diff.relative, diff.ignoreSubmodules) or .gitmodules hides a path.
  while IFS= read -r -d '' meta; do
    IFS= read -r -d '' path
    if [ -n "$only" ]; then
      printf -v key '%q' "$path"
      case "$only" in *$'\n'"$key"$'\n'*) seen="$seen$key"$'\n' ;; *) continue ;; esac
    fi
    any=1
    read -r old_mode new_mode _ _ status <<<"${meta#:}"
    if [ "$old_mode" = 120000 ] || [ "$new_mode" = 120000 ]; then
      bad="$bad  $path (symlink)"$'\n'
    elif is_policy_path "$path"; then
      bad="$bad  $path (agent or git configuration)"$'\n'
    elif [ -n "$only" ]; then
      if [ "$old_mode" = 160000 ] || [ "$new_mode" = 160000 ]; then
        bad="$bad  $path (submodule)"$'\n'
      elif [ "$status" = D ] && is_test_path "$path"; then
        bad="$bad  $path (test file deleted or renamed)"$'\n'
      elif ! is_self_path "$path"; then
        bad="$bad  $path"$'\n'
      elif is_test_path "$path"; then
        touches_tests=1
      fi
    fi
  done < <(git diff-tree -r -z --no-renames --ignore-submodules=none "$from" "$to")
  if [ -n "$only" ]; then
    while IFS= read -r key; do
      case "$seen" in *$'\n'"$key"$'\n'*) ;; *) [ -z "$key" ] || bad="$bad  $key (not changed in $from..$to)"$'\n' ;; esac
    done <<<"$only"
  fi
  if [ "$any" -eq 0 ]; then
    SELF_REASON="independent receipt is required: $from..$to changes no files, so there is nothing a self receipt can cover"
    return 1
  fi
  if [ -n "$bad" ]; then
    SELF_REASON="independent receipt is required: $from..$to changes files that are not docs or tests:"$'\n'"$bad"
    return 1
  fi
  # Every rule of the tier tool that takes a test has "test" in its id.
  if [ -n "$plan" ]; then
    if printf '%s\n' "$plan" | grep '^HIT=.* [a-z0-9-]*test[a-z0-9-]*$' >/dev/null; then touches_tests=1; fi
  fi
  if [ "$touches_tests" -eq 1 ]; then
    self_tests_ok "$from" "$to" || return 1
  fi
  return 0
}
