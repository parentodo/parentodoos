#!/bin/bash
# SessionStart: warns when this folder's hook setup differs from the local dev/build branch, so an agent does
# not run on stale guards. Warns only; always exits 0. Prints nothing outside a Parentodo checkout.
# Also runnable from any checkout, see "한계" in docs/policies/operations/worktree-rules.md.
set -uo pipefail
export LC_ALL=C
dir="${1:-${CLAUDE_PROJECT_DIR:-$PWD}}"
tag="SESSION-HOME:"
home_hint="start lanes in /Volumes/Build/Worktrees/lane-home (M4) or ~/lane-home (imac), unless this lane changes hooks on purpose"
ref=refs/heads/dev/build
guard=.claude/hooks/bash-guard.sh
nl=$'\n'

# Every file a hook runs or loads, directly or through a wrapper. Tests are left out because no hook runs them.
# Paths that settings.json names beyond this table are added at run time; a test pins the table to settings.json.
covered() {
  case "$1" in
    scripts/verify/agent-command-*.test.js) return 1 ;;
    .claude/settings.json|.claude/hooks/*|scripts/install-git-hooks.sh|scripts/build/install-git-hooks.sh|scripts/build/git-hooks/*) return 0 ;;
    scripts/verify/run-checks.sh|scripts/verify/merge-gate.js|scripts/verify/check-session-home.sh|scripts/verify/agent-command-*.js) return 0 ;;
    scripts/review/*.sh|scripts/review/lib/*) return 0 ;;
  esac
  return 1
}
if [ -n "${SESSION_HOME_COVERS:-}" ]; then covered "$SESSION_HOME_COVERS"; exit $?; fi

# Control, non-ASCII and other non-printable bytes become \xHH so a file name cannot forge a line.
esc() {
  local s="$1" out="" i c hex
  case "$s" in *[![:print:]]*) ;; *) printf '%s' "$s"; return ;; esac
  for ((i = 0; i < ${#s}; i++)); do
    c="${s:i:1}"
    case "$c" in
      [[:print:]]) out+="$c" ;;
      *) printf -v hex '%02x' "'$c"; out+="\\x${hex: -2}" ;;
    esac
  done
  printf '%s' "$out"
}

if rp="$(git -C "$dir" rev-parse --path-format=absolute --git-common-dir --show-toplevel 2>/dev/null)"; then
  common="${rp%%$nl*}"; top="${rp#*$nl}"
else
  common="$(git -C "$dir" rev-parse --path-format=absolute --git-common-dir 2>/dev/null)" || exit 0
  top="$dir"
fi

if ! git --git-dir="$common" rev-parse --verify -q "$ref" >/dev/null; then
  [ -e "$top/$guard" ] && echo "$tag no local $ref in $(esc "$common"), so this folder's hooks cannot be compared. Fix: ask the land lane to refresh dev/build. $home_hint"
  exit 0
fi

settings_text="$(git --git-dir="$common" cat-file blob "$ref:.claude/settings.json" 2>/dev/null)"
extras="$nl"
extra_specs=()
while IFS= read -r named; do
  [ -n "$named" ] || continue
  extras+="$named$nl"; extra_specs+=("$named")
done < <({
  grep -oE 'CLAUDE_PROJECT_DIR\}?\\?"?/[A-Za-z0-9_./-]+' <<<"$settings_text" | sed -E 's|^CLAUDE_PROJECT_DIR\}?\\?"?/||'
  grep -oE '(^|[ "'"'"'\\;&|(])[A-Za-z0-9_.-]+(/[A-Za-z0-9_.-]+)+\.(sh|js|mjs|cjs|py)' <<<"$settings_text" | sed -E 's|^[^A-Za-z0-9_.]||'
})
watched() {
  covered "$1" && return 0
  case "$extras" in *"$nl$1$nl"*) return 0 ;; esac
  return 1
}

rels=(); modes=(); shas=(); listed="$nl"; guard_listed=0
while IFS= read -r -d '' entry; do
  meta="${entry%%$'\t'*}"; rel="${entry#*$'\t'}"
  case "$rel" in *"$nl"*) continue ;; esac
  watched "$rel" || continue
  [ "$rel" = "$guard" ] && guard_listed=1
  read -r mode _ sha <<<"$meta"
  rels+=("$rel"); modes+=("$mode"); shas+=("$sha"); listed+="$rel$nl"
done < <(git --git-dir="$common" ls-tree -r -z "$ref" -- .claude scripts/build scripts/install-git-hooks.sh scripts/verify scripts/review ${extra_specs[@]+"${extra_specs[@]}"})
[ "$guard_listed" = 1 ] || exit 0

stale=0
warn() { echo "$tag $(esc "$1") $2 in $(esc "$top")."; stale=1; }

present=(); i=0
while [ "$i" -lt "${#rels[@]}" ]; do
  if [ -f "$top/${rels[$i]}" ]; then present+=("$i"); else warn "${rels[$i]}" "is missing but dev/build has it"; fi
  i=$((i + 1))
done
if [ "${#present[@]}" -gt 0 ]; then
  paths=""
  for i in "${present[@]}"; do paths+="${rels[$i]}$nl"; done
  hashes=()
  while IFS= read -r got; do hashes+=("$got"); done < <(printf '%s' "$paths" | (cd "$top" && git hash-object --no-filters --stdin-paths))
  n=0
  for i in "${present[@]}"; do
    rel="${rels[$i]}"; mode="${modes[$i]}"
    if [ "${hashes[$n]-}" != "${shas[$i]}" ]; then warn "$rel" "differs from dev/build"
    elif { [ "$mode" = 100755 ] && [ ! -x "$top/$rel" ]; } || { [ "$mode" = 100644 ] && [ -x "$top/$rel" ]; }; then warn "$rel" "exec bit differs from dev/build"
    fi
    n=$((n + 1))
  done
fi

# Tracked or untracked-but-not-ignored files only, so .DS_Store and ignored leftovers stay quiet. A folder with no work tree is walked.
dirs=(.claude scripts/build scripts/install-git-hooks.sh scripts/verify scripts/review)
if folder_files="$(git -C "$top" ls-files -z --cached --others --exclude-standard -- "${dirs[@]}" 2>/dev/null | tr '\0' '\n')" && [ -e "$top/.git" ]; then :; else
  folder_files="$(cd "$top" 2>/dev/null && find "${dirs[@]}" -type f 2>/dev/null)"
fi
while IFS= read -r rel; do
  [ -n "$rel" ] || continue
  watched "$rel" || continue
  case "$listed" in *"$nl$rel$nl"*) continue ;; esac
  [ -f "$top/$rel" ] && warn "$rel" "is not in dev/build"
done <<<"$folder_files"

local_settings="$top/.claude/settings.local.json"
if [ -f "$local_settings" ]; then
  rc=2
  if command -v node >/dev/null 2>&1; then
    node -e 'const fs=require("fs");let s;try{s=JSON.parse(fs.readFileSync(process.argv[1],"utf8"))}catch(e){process.exit(2)}process.exit(s&&typeof s==="object"&&(s.disableAllHooks===true||Object.prototype.hasOwnProperty.call(s,"hooks"))?3:0)' "$local_settings" 2>/dev/null
    rc=$?
  elif json="$(plutil -convert json -o - -- "$local_settings" 2>/dev/null)"; then
    if grep -Eq '"disableAllHooks" ?: ?true|"hooks" ?:' <<<"$json"; then rc=3; else rc=0; fi
  fi
  case "$rc" in
    0) ;;
    3) warn .claude/settings.local.json "turns hooks off or overrides them" ;;
    *) warn .claude/settings.local.json "cannot be parsed, so whether it turns hooks off is unknown" ;;
  esac
fi

[ "$stale" = 1 ] && echo "$tag $home_hint"
exit 0
