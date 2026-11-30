#!/usr/bin/env bash
# One command to start a lane and to check one, the same way for a person and for an agent.
# A lane is (type, area, what): branch <type>/<area>-<what>, worktree <root>/<area>-<what>,
# report $HOME/lane-<area>-<what>.md. The areas are the names in work-areas.txt next to this file.
set -euo pipefail

script_dir="$(CDPATH= cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
areas_file="$script_dir/work-areas.txt"

usage() {
  cat <<'EOF'
usage: scripts/work.sh start <area> <what> [--type feat|fix|docs|chore|design] [--base <ref>]
       scripts/work.sh check [--base <ref>]

start opens a lane: a branch, a worktree and a report path.
check prints the gate tier and the steps for this branch's diff.

branch rule: ^(feat|fix|docs|chore|design)/<area>-<what>$
areas:       scripts/dev/work-areas.txt (one name per line)

environment:
  PARENTODO_WORKTREE_ROOT  worktree root; default is 'scripts/build/build-paths.sh worktree-root'
                           (~/parentodo-wt when the Build volume is absent), else $HOME/parentodo-wt
  PARENTODO_SOURCE_REPO    repository a lane branches from (default: the main worktree of this checkout)
  HOME                     the report path is $HOME/lane-<area>-<what>.md
EOF
}

refuse() {
  printf 'work: %s. Fix: %s.\n' "$1" "$2" >&2
  exit 2
}

trim() {
  local s="$1"
  s="${s%%#*}"
  s="${s#"${s%%[![:space:]]*}"}"
  s="${s%"${s##*[![:space:]]}"}"
  printf '%s' "$s"
}

area_known() {
  local want="$1" line
  [ -f "$areas_file" ] || return 1
  while IFS= read -r line; do
    line="$(trim "$line")"
    if [ "$line" = "$want" ]; then return 0; fi
  done < "$areas_file"
  return 1
}

area_prefix_known() {
  local rest="$1" line
  [ -f "$areas_file" ] || return 1
  while IFS= read -r line; do
    line="$(trim "$line")"
    if [ -n "$line" ]; then
      case "$rest" in
        "$line"-*) return 0 ;;
      esac
    fi
  done < "$areas_file"
  return 1
}

resolve_source() {
  local top list
  if [ -n "${PARENTODO_SOURCE_REPO:-}" ]; then
    src="$PARENTODO_SOURCE_REPO"
  else
    if ! top="$(git rev-parse --show-toplevel 2>/dev/null)"; then
      refuse "not inside a git checkout" "run this from the repository, or set PARENTODO_SOURCE_REPO"
    fi
    list="$(git -C "$top" worktree list --porcelain | sed -n 's/^worktree //p')"
    src="${list%%$'\n'*}"
    if [ -z "$src" ]; then
      refuse "could not find the main worktree of '$top'" "run 'git worktree list' there, or set PARENTODO_SOURCE_REPO"
    fi
  fi
  local resolved
  if ! resolved="$(git -C "$src" rev-parse --show-toplevel 2>/dev/null)"; then
    refuse "the source '$src' is not a git checkout" "point PARENTODO_SOURCE_REPO at the repository root"
  fi
  src="$resolved"
}

resolve_root() {
  if [ -n "${PARENTODO_WORKTREE_ROOT:-}" ]; then
    root="$PARENTODO_WORKTREE_ROOT"
  elif [ -x "$src/scripts/build/build-paths.sh" ] && root="$(cd "$src" && scripts/build/build-paths.sh worktree-root 2>/dev/null)" && [ -n "$root" ]; then
    :
  else
    root="$HOME/parentodo-wt"
  fi
}

cmd_start() {
  local area="" what="" type="feat" base="dev/build" arg
  local positional=()
  while [ $# -gt 0 ]; do
    arg="$1"
    case "$arg" in
      --type)
        [ $# -ge 2 ] || refuse "--type needs a value" "use one of feat, fix, docs, chore, design"
        type="$2"; shift 2 ;;
      --base)
        [ $# -ge 2 ] || refuse "--base needs a value" "pass a ref, for example dev/build"
        base="$2"; shift 2 ;;
      -h|--help) usage; exit 0 ;;
      -*) refuse "unknown option '$arg'" "run 'scripts/work.sh --help'" ;;
      *) positional+=("$arg"); shift ;;
    esac
  done
  if [ "${#positional[@]}" -ne 2 ]; then
    refuse "start takes <area> and <what>" "run 'scripts/work.sh --help' for usage"
  fi
  area="${positional[0]}"
  what="${positional[1]}"

  case "$type" in
    feat|fix|docs|chore|design) ;;
    *) refuse "unknown type '$type'" "use one of feat, fix, docs, chore, design" ;;
  esac
  if ! area_known "$area"; then
    refuse "unknown area '$area'" "add it to scripts/dev/work-areas.txt, one name per line, or pick a listed area"
  fi
  if ! [[ "$area" =~ ^[a-z0-9][a-z0-9-]*$ ]]; then
    refuse "the area '$area' in scripts/dev/work-areas.txt is not lowercase letters, digits and hyphens" "rename that registry line, then run start again"
  fi
  if ! [[ "$what" =~ ^[a-z0-9]+(-[a-z0-9]+)*$ ]]; then
    refuse "the what '$what' is not lowercase words joined by single hyphens" "write it like 'sync-fix' (no slash, no uppercase, no leading, trailing or doubled hyphen)"
  fi

  local branch="$type/$area-$what"
  local root lane_path report

  resolve_source
  resolve_root
  lane_path="$root/$area-$what"
  report="$HOME/lane-$area-$what.md"

  if git -C "$src" show-ref --verify --quiet "refs/heads/$branch"; then
    refuse "branch '$branch' already exists" "pick another what, or delete it with 'git -C $src branch -D $branch'"
  fi
  if [ -e "$lane_path" ]; then
    refuse "the worktree path '$lane_path' already exists" "remove it, or pick another what"
  fi
  if [ -n "$(git -C "$src" status --porcelain)" ]; then
    refuse "the source repo is dirty at '$src'" "commit or stash the changes there, then run start again"
  fi
  if ! git -C "$src" rev-parse --verify --quiet "$base^{commit}" >/dev/null; then
    refuse "base '$base' does not resolve in '$src'" "pass --base with a ref that exists there, for example dev/build"
  fi

  mkdir -p "$root"
  git -C "$src" worktree add -b "$branch" "$lane_path" "$base" >&2

  printf 'work: lane ready\n'
  printf '  branch:   %s\n' "$branch"
  printf '  worktree: %s\n' "$lane_path"
  printf '  report:   %s\n' "$report"
  printf "  checks:   run 'scripts/work.sh check' in the worktree after your first commit; it prints the gate tier and the steps for this branch's diff\n"
}

cmd_check() {
  local base="" arg
  while [ $# -gt 0 ]; do
    arg="$1"
    case "$arg" in
      --base)
        [ $# -ge 2 ] || refuse "--base needs a value" "pass a ref, for example dev/build"
        base="$2"; shift 2 ;;
      -h|--help) usage; exit 0 ;;
      -*) refuse "unknown option '$arg'" "run 'scripts/work.sh --help'" ;;
      *) refuse "check takes no positional argument ('$arg')" "run 'scripts/work.sh --help' for usage" ;;
    esac
  done

  local toplevel branch rest count report checker status
  if ! toplevel="$(git rev-parse --show-toplevel 2>/dev/null)"; then
    refuse "not inside a git worktree" "run check from the lane worktree"
  fi
  if ! branch="$(git symbolic-ref --quiet --short HEAD 2>/dev/null)"; then
    refuse "HEAD is detached, so there is no lane branch" "check out the lane branch, then run check again"
  fi
  if ! [[ "$branch" =~ ^(feat|fix|docs|chore|design)/[a-z0-9]+(-[a-z0-9]+)*-[a-z0-9]+(-[a-z0-9]+)*$ ]]; then
    refuse "branch '$branch' is not <type>/<area>-<what>" "name it like feat/ios-sync-fix; areas are in scripts/dev/work-areas.txt"
  fi
  rest="${branch#*/}"
  if ! area_prefix_known "$rest"; then
    refuse "branch '$branch' has an area outside the registry" "use an area from scripts/dev/work-areas.txt, or add it there"
  fi

  if [ -z "$base" ]; then
    if git -C "$toplevel" rev-parse --verify --quiet "dev/build^{commit}" >/dev/null; then
      base="dev/build"
    elif git -C "$toplevel" rev-parse --verify --quiet "origin/dev/build^{commit}" >/dev/null; then
      base="origin/dev/build"
    else
      refuse "no base ref resolves, neither dev/build nor origin/dev/build" "pass --base with a ref that exists here"
    fi
  elif ! git -C "$toplevel" rev-parse --verify --quiet "$base^{commit}" >/dev/null; then
    refuse "base '$base' does not resolve in '$toplevel'" "pass --base with a ref that exists here"
  fi

  if ! git -C "$toplevel" merge-base "$base" HEAD >/dev/null 2>&1; then
    refuse "'$base' and HEAD have no common commit" "pass --base with a ref on this branch's history"
  fi

  count="$(git -C "$toplevel" rev-list --count "$base..HEAD")"
  report="$HOME/lane-$rest.md"
  if [ "$count" = "0" ]; then
    printf 'work: no commits on %s since %s; nothing to check\n' "$branch" "$base"
    printf '  report:   %s\n' "$report"
    exit 0
  fi

  checker="$toplevel/scripts/verify/diff-risk.js"
  if [ ! -f "$checker" ]; then
    refuse "scripts/verify/diff-risk.js is missing in '$toplevel'" "merge dev/build into this branch so it has the checker"
  fi

  printf 'work: %s against %s\n' "$branch" "$base" >&2
  if [ -n "$(git -C "$toplevel" status --porcelain)" ]; then
    printf 'work: uncommitted changes are not checked; only %s..HEAD counts\n' "$base" >&2
  fi
  status=0
  ( cd "$toplevel" && node "$checker" --range "$base..HEAD" ) || status=$?
  printf '  report:   %s\n' "$report"
  exit "$status"
}

if [ $# -eq 0 ]; then
  usage
  exit 0
fi
case "$1" in
  start) shift; cmd_start "$@" ;;
  check) shift; cmd_check "$@" ;;
  -h|--help) usage; exit 0 ;;
  *) usage >&2; exit 2 ;;
esac
