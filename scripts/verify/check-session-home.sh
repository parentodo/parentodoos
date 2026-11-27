#!/bin/bash
# SessionStart: warns when this folder's .claude/settings.json or the hook files it names differ from
# the local dev/build ref, so an agent does not run on stale guards. Warns only; always exits 0.
# Also runnable from any checkout: git -C <repo> show dev/build:scripts/verify/check-session-home.sh | bash -s -- "$CLAUDE_PROJECT_DIR"
set -uo pipefail
dir="${1:-${CLAUDE_PROJECT_DIR:-$PWD}}"
tag="SESSION-HOME:"
home_hint="start lanes in /Volumes/Build/Worktrees/lane-home (M4) or ~/lane-home (imac)"

common="$(git -C "$dir" rev-parse --path-format=absolute --git-common-dir 2>/dev/null)" || {
  echo "$tag $dir is not a git folder, so its hooks cannot be compared with dev/build. $home_hint"
  exit 0
}
if ! git --git-dir="$common" rev-parse --verify -q refs/heads/dev/build >/dev/null; then
  echo "$tag no dev/build ref in $common, so this folder's hooks cannot be compared. $home_hint"
  exit 0
fi

ref_file() { git --git-dir="$common" show "dev/build:$1" 2>/dev/null; }
settings=.claude/settings.json
hooks="$( { ref_file "$settings"; cat "$dir/$settings" 2>/dev/null; } | grep -o '\.claude/hooks/[A-Za-z0-9._-]*' | sort -u)"

stale=0
for rel in "$settings" $hooks; do
  want_ok=0; have_ok=0
  want="$(ref_file "$rel" && echo x)" && want_ok=1
  have="$(cat "$dir/$rel" 2>/dev/null && echo x)" && have_ok=1
  [ "$want_ok$have_ok" = 00 ] && continue
  if [ "$have_ok" = 0 ]; then
    echo "$tag $rel is missing in $dir but dev/build has it."
  elif [ "$want" != "$have" ]; then
    echo "$tag $rel differs from dev/build in $dir."
  else
    continue
  fi
  stale=1
done
[ "$stale" = 1 ] && echo "$tag $home_hint"
exit 0
