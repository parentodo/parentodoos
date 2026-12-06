#!/usr/bin/env bash
# Usage: scripts/agent/link-skills.sh <claude|pi|prime-agent|all> [--check]
# .agents/skills/<name>/ is the one copy of every project skill. Claude Code reads .claude/skills only, so that mode
# keeps one relative symlink per skill. pi and prime-agent read .agents/skills themselves, so their modes only verify.
# --check changes nothing and exits 1, listing what is missing or stale.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
SOURCE="$ROOT/.agents/skills"
USAGE="usage: scripts/agent/link-skills.sh <claude|pi|prime-agent|all> [--check]"
problems=()

mode="${1:-}"; check=0
[ $# -le 2 ] && { [ "${2:-}" = "" ] || [ "${2:-}" = "--check" ]; } || { echo "$USAGE" >&2; exit 2; }
[ "${2:-}" = "--check" ] && check=1
case "$mode" in claude|pi|prime-agent|all) ;; *) echo "$USAGE" >&2; exit 2 ;; esac

skills() {
  local d
  for d in "$SOURCE"/*/; do [ -f "${d}SKILL.md" ] && basename "$d"; done
}

[ -d "$SOURCE" ] || { echo "LINK-SKILLS: $SOURCE does not exist, so there is nothing to link. Fix: run this inside a parentodoos checkout." >&2; exit 1; }

link_claude() {
  local dir="$ROOT/.claude/skills" name path want="../../.agents/skills" made=0 fixed=0
  [ "$check" -eq 1 ] || mkdir -p "$dir"
  while IFS= read -r name; do
    path="$dir/$name"
    if [ -L "$path" ]; then
      [ "$(readlink "$path")" = "$want/$name" ] && continue
      problems+=("stale: .claude/skills/$name points to $(readlink "$path"), expected $want/$name")
      [ "$check" -eq 1 ] || { ln -sfn "$want/$name" "$path"; fixed=$((fixed + 1)); }
    elif [ -e "$path" ]; then
      echo "LINK-SKILLS: .claude/skills/$name is a real file or directory, not a link, so it is not replaced. Fix: move it to .agents/skills/$name (or delete it), then run this script again." >&2
      exit 1
    else
      problems+=("missing: .claude/skills/$name")
      [ "$check" -eq 1 ] || { ln -s "$want/$name" "$path"; made=$((made + 1)); }
    fi
  done < <(skills)
  for path in "$dir"/*; do
    [ -L "$path" ] && [ ! -e "$path" ] || continue
    problems+=("stale: .claude/skills/$(basename "$path") points to a skill that no longer exists")
    [ "$check" -eq 1 ] || rm "$path"
  done
  [ "$check" -eq 1 ] || echo "claude: $made linked, $fixed relinked, $(skills | wc -l | tr -d ' ') skills in .claude/skills"
}

verify_reader() {
  local runtime="$1" n
  n="$(skills | wc -l | tr -d ' ')"
  [ "$n" -gt 0 ] || { problems+=("missing: .agents/skills has no <name>/SKILL.md"); return; }
  echo "$runtime: reads .agents/skills itself, no links needed ($n skills there)"
}

[ "$mode" = claude ] || [ "$mode" = all ] && link_claude
[ "$mode" = pi ] || [ "$mode" = all ] && verify_reader pi
[ "$mode" = prime-agent ] || [ "$mode" = all ] && verify_reader prime-agent

if [ "$check" -eq 1 ] && [ ${#problems[@]} -gt 0 ]; then
  printf 'LINK-SKILLS: %s\n' "${problems[@]}" >&2
  echo "Fix: run scripts/agent/link-skills.sh $mode" >&2
  exit 1
fi
exit 0
