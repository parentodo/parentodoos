#!/bin/bash
# SessionStart: warns when this folder's hook setup differs from the local dev/build branch, so an agent does
# not run on stale guards. Warns only; always exits 0. Prints nothing outside a Parentodo checkout.
# Also runnable from any checkout: git -C <repo> show dev/build:scripts/verify/check-session-home.sh | bash -s -- "$CLAUDE_PROJECT_DIR"
set -uo pipefail
dir="${1:-${CLAUDE_PROJECT_DIR:-$PWD}}"
tag="SESSION-HOME:"
home_hint="start lanes in /Volumes/Build/Worktrees/lane-home (M4) or ~/lane-home (imac), unless this lane changes hooks on purpose"
ref=refs/heads/dev/build
guard=.claude/hooks/bash-guard.sh

esc() { printf '%s' "$1" | LC_ALL=C tr '\000-\037\177' '?'; }

# Files the hooks load. Tests are left out because no hook runs them.
watched() {
  case "$1" in
    .claude/settings.json|.claude/hooks/*|scripts/install-git-hooks.sh|scripts/build/git-hooks/*|scripts/verify/check-session-home.sh) return 0 ;;
    scripts/verify/agent-command-*.test.js) return 1 ;;
    scripts/verify/agent-command-*.js) return 0 ;;
  esac
  return 1
}

common="$(git -C "$dir" rev-parse --path-format=absolute --git-common-dir 2>/dev/null)" || exit 0
if ! git --git-dir="$common" rev-parse --verify -q "$ref" >/dev/null; then
  [ -e "$dir/$guard" ] && echo "$tag no local $ref in $(esc "$common"), so this folder's hooks cannot be compared. Fix: git -C $(esc "$dir") fetch origin dev/build:dev/build. $home_hint"
  exit 0
fi
git --git-dir="$common" cat-file -e "$ref:$guard" 2>/dev/null || exit 0

stale=0
warn() { echo "$tag $(esc "$1") $2 in $(esc "$dir")."; stale=1; }

while IFS= read -r -d '' entry; do
  meta="${entry%%$'\t'*}"; rel="${entry#*$'\t'}"
  watched "$rel" || continue
  read -r mode _ sha <<<"$meta"
  if [ ! -f "$dir/$rel" ]; then warn "$rel" "is missing but dev/build has it"; continue; fi
  if [ "$(git hash-object --no-filters -- "$dir/$rel")" != "$sha" ]; then warn "$rel" "differs from dev/build"
  elif { [ "$mode" = 100755 ] && [ ! -x "$dir/$rel" ]; } || { [ "$mode" = 100644 ] && [ -x "$dir/$rel" ]; }; then warn "$rel" "exec bit differs from dev/build"
  fi
done < <(git --git-dir="$common" ls-tree -r -z "$ref" -- .claude scripts/build/git-hooks scripts/install-git-hooks.sh scripts/verify)

while IFS= read -r -d '' rel; do
  rel="${rel#./}"
  watched "$rel" || continue
  git --git-dir="$common" cat-file -e "$ref:$rel" 2>/dev/null || warn "$rel" "is not in dev/build"
done < <(cd "$dir" 2>/dev/null && find .claude/hooks scripts/build/git-hooks scripts/verify -type f -print0 2>/dev/null)

local_settings="$dir/.claude/settings.local.json"
if [ -f "$local_settings" ] && grep -Eq '"disableAllHooks"[[:space:]]*:[[:space:]]*true|"hooks"[[:space:]]*:' "$local_settings"; then
  warn .claude/settings.local.json "turns hooks off or overrides them"
fi

[ "$stale" = 1 ] && echo "$tag $home_hint"
exit 0
