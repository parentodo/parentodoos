#!/usr/bin/env bash
# Sourced by review-receipt.sh: which shape a two-parent merge has, and the content rule of a pull.

# The merge direction that needs a receipt of its own: the integration line takes a lane. Range mode passes the range
# start as RANGE_BASE: every merge of a train has it in its first parent, and so does a lane cut at the range start that
# merged dev/build into itself, which only keeps_both_sides tells apart. Otherwise the line is local dev/build
# (everything, with no dev/build).
RANGE_BASE=""
CLEAN_MERGE_ERROR=""
on_integration_line() {
  if [ -n "$RANGE_BASE" ]; then is_ancestor "$RANGE_BASE" "$1"; return; fi
  local integ; integ="$(git rev-parse --verify --quiet refs/heads/dev/build 2>/dev/null || true)"
  [ -z "$integ" ] || is_ancestor "$1" "$integ"
}

# The shapes of a two-parent merge, each with its verdict in verify_with:
#   line  the line took a lane: no own content, a receipt of the merged parent covers the merge, and in range mode the
#         merge keeps both sides (keeps_both_sides), since a lane cut at the range start has the range start in both.
#   pull  range mode, the range start is not in the first parent, and the merged parent is the tip of
#         refs/remotes/origin/dev/build (by that full name only): a non-fast-forward pull of origin, such as a Docs Bot
#         commit. The line rule, and the merge is git's clean merge of its parents (is_clean_merge).
#   lane  anything else, such as a lane that merged dev/build into itself: only a receipt of the merge itself covers it.
merge_shape() { # <first parent> <merged parent>
  local origin_tip
  if on_integration_line "$1"; then echo line; return; fi
  origin_tip="$(git show-ref --verify --hash refs/remotes/origin/dev/build 2>/dev/null || true)"
  if [ -n "$RANGE_BASE" ] && [ "$2" = "$origin_tip" ]; then echo pull; else echo lane; fi
}

# Paths where a merge commit holds content that neither parent had: an added or removed line in every parent's column
# (a conflict resolution that only keeps lines from the sides shows none), a binary, or a mode-only change.
merge_own_paths() {
  local parents diff
  parents="$(git rev-list --parents -n 1 "$1" | wc -w | tr -d ' ')"
  diff="$(git -c core.quotePath=false diff-tree -p --cc --no-commit-id "$1")" \
    || fail "MERGE-DIFF: git cannot read the diff of merge ${1:0:12} against its parents (its error is above), so what the merge adds of its own is unknown, at $1. Fix: git fsck --connectivity-only names the missing objects; fetch them (git fetch origin) and check again."
  printf '%s\n' "$diff" | LC_ALL=C n="$((parents - 1))" awk 'BEGIN { n = ENVIRON["n"] + 0 }
    BEGIN { for (i = 0; i < n; i++) { plus = plus "+"; minus = minus "-" } }
    function flush() { if (path != "" && (own || !hunk)) print path }
    /^diff --cc / { flush(); path = substr($0, 11); own = 0; hunk = 0; next }
    /^Binary files .*differ$/ && !hunk { own = 1; next }
    /^@@/ { hunk = 1; next }
    hunk { p = substr($0, 1, n); if (p == plus || p == minus) own = 1 }
    END { flush() }'
}

own_content_message() {
  printf 'a merge on the integration line may not add content of its own, but %s does in:\n%s\nresolve the conflict on the lane (merge dev/build into the lane) and get that receipted' \
    "$1" "$(printf '%s\n' "$2" | sed 's/^/  /')"
}

# git merge-tree --write-tree of two commits into MERGE_TREE_OUT: the tree, then one "<mode> <object> <stage> <path>" line
# per conflicted path's stages and, given a merge, "D <path>" per path where the merge differs from that tree and "K <path>"
# per differing conflicted path whose resolution keeps both sides (kept_conflict).
# Exit 0 clean, 1 conflicts, 2 could not run
# (CLEAN_MERGE_ERROR says why). It runs in a scratch repo over this one's objects and shallow boundary: a merge driver,
# merge.default, GIT_ATTR_SOURCE or .git/info/attributes (which no flag switches off in place) would make git's merge
# here agree with a merge that drops a side.
MERGE_TREE_OUT=""
KEEP_BOTH_PATH=""
# kept_conflict parses git merge-file --diff3 at this marker size, never the reader's merge.conflictStyle: a content line
# would need this many '<', '=', '>' or '|' to read as a marker, and marker_lookalike refuses such a file.
MERGE_MARKER_SIZE=32
isolated_merge_tree() { # <first parent> <merged parent> [<merge>]
  local objects shallow status=0
  CLEAN_MERGE_ERROR=""
  MERGE_TREE_OUT=""
  objects="$(git rev-parse --path-format=absolute --git-path objects)" \
    && shallow="$(git rev-parse --path-format=absolute --git-path shallow)" || { CLEAN_MERGE_ERROR="git rev-parse --git-path failed"; return 2; }
  # shellcheck disable=SC2046
  MERGE_TREE_OUT="$(unset GIT_ATTR_SOURCE $(git rev-parse --local-env-vars)
    # Path names are bytes: under a UTF-8 locale grep stops reading at a byte that is not UTF-8.
    export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 GIT_ATTR_NOSYSTEM=1 LC_ALL=C
    scratch=""
    trap 'rm -rf "${scratch:-}"' EXIT
    made="$(mktemp -d 2>&1)" || { printf 'mktemp -d: %s' "$made"; exit 2; }
    scratch="$made"
    err="$(git init -q --bare --template= "$scratch" 2>&1 && printf '%s\n' "$objects" 2>&1 >"$scratch/objects/info/alternates" \
      && { [ ! -f "$shallow" ] || cp "$shallow" "$scratch/shallow" 2>&1; })" || { printf 'a scratch repo in %s: %s' "$scratch" "$err"; exit 2; }
    out="$(GIT_DIR="$scratch" git -c core.attributesFile=/dev/null -c core.quotePath=false merge-tree --write-tree --no-messages "$1" "$2" 2>"$scratch/stderr")" \
      || { status=$?; [ "$status" = 1 ] || { printf 'git merge-tree: %s' "$(cat <"$scratch/stderr")"; exit "$status"; }; }
    export GIT_DIR="$scratch"
    tree="${out%%$'\n'*}" diff="" kept=""
    if [ -n "${3:-}" ]; then
      diff="$(git -c core.quotePath=false diff-tree -r --no-renames --name-only "$tree" "$3^{tree}" 2>&1)" \
        || { printf 'git diff-tree: %s' "$diff"; exit 2; }
      # One "C <path> <ours oid> <theirs oid> <base oid>" per conflict with both text sides, else "N <path>": a
      # conflict with no two text sides (modify/delete, rename, binary, mode) cannot keep both.
      groups="$(LC_ALL=C awk -F'\t' '
        NR == 1 || NF < 2 { next }
        {
          split($1, f, " ")
          if (f[3] == 1) s1[$2] = f[2]
          else if (f[3] == 2) s2[$2] = f[2]
          else if (f[3] == 3) s3[$2] = f[2]
          seen[$2] = 1
        }
        END {
          for (p in seen) {
            if ((p in s2) && (p in s3)) printf "C\t%s\t%s\t%s\t%s\n", p, s2[p], s3[p], (p in s1 ? s1[p] : "")
            else printf "N\t%s\n", p
          }
        }' <<<"$out")" || { printf 'awk on the git merge-tree stages failed'; exit 2; }
      while IFS=$'\t' read -r kind p a b c; do
        [ -n "$kind" ] || continue
        if [ "$kind" = C ]; then
          if is_binary "$a" || is_binary "$b"; then kept="${kept}N $p"$'\n'; continue; fi
          kept_conflict "$tree" "$3" "$p" "$a" "$b" "$c" \
            || { rc=$?; [ "$rc" = 1 ] || { printf '%s' "${CLEAN_MERGE_ERROR:-kept_conflict exit $rc}"; exit 2; }; continue; }
          kept="${kept}K $p"$'\n'
        else
          kept="${kept}N $p"$'\n'
        fi
      done <<<"$groups"
    fi
    printf '%s\n' "$tree"
    [ -z "$diff" ] || printf '%s\n' "$diff" | sed 's/^/D /' || { printf 'sed failed'; exit 2; }
    printf '%s' "$kept"
    exit "$status")" || status=$?
  case "$status" in
    0 | 1) return "$status" ;;
    *) CLEAN_MERGE_ERROR="${MERGE_TREE_OUT:-exit $status}"; MERGE_TREE_OUT=""; return 2 ;;
  esac
}

# -s ours, or the local copy of a file origin changed, shows no --cc content of its own but reverts origin's change,
# so a pull has to be exactly the tree git's own merge makes from one merge base. A conflict resolved by hand fails too.
is_clean_merge() { # <merge> <first parent> <merged parent>; exit 0 git's clean merge, 1 not, 2 could not run
  local status=0
  CLEAN_MERGE_ERROR=""
  [ "$(git merge-base --all "$2" "$3" | wc -l | tr -d ' ')" = 1 ] || return 1
  isolated_merge_tree "$2" "$3" || status=$?
  case "$status" in
    0) [ "${MERGE_TREE_OUT%%$'\n'*}" = "$(git rev-parse "$1^{tree}")" ] ;;
    1) return 1 ;;
    *) return 2 ;;
  esac
}

tree_entry() { git -c core.precomposeunicode=false --literal-pathspecs ls-tree "$1" -- "$2" | cut -f1; } # <tree-ish> <path>: "<mode> <type> <oid>"

# A stage blob with a NUL byte is binary; a keep-both cannot read it as lines. Run under GIT_DIR on the scratch repo.
is_binary() { # <blob oid>: exit 0 binary, 1 text
  local size clean
  size="$(git cat-file -s "$1")" || return 2
  clean="$(git cat-file blob "$1" | LC_ALL=C tr -d '\000' | wc -c | tr -d ' ')" || return 2
  [ "$size" != "$clean" ]
}

# Fail closed on a side whose content could read as a pinned marker or that holds a CR: at MERGE_MARKER_SIZE a content
# line and a marker line are the same bytes, and a CRLF file writes merge-file's separator with a trailing CR.
marker_lookalike() { # <files...>; exit 0 when a line could read as a pinned marker or holds a CR, 1 when clean
  LC_ALL=C awk -v n="$MERGE_MARKER_SIZE" '
    {
      if (index($0, sprintf("%c", 13))) { bad = 1 }
      c = substr($0, 1, 1)
      if (c == "<" || c == "|" || c == "=" || c == ">") {
        k = 0
        while (substr($0, k + 1, 1) == c) k++
        if (k >= n) bad = 1
      }
    }
    END { exit(bad ? 0 : 1) }' "$@"
}

# R (= the merge commit's blob) keeps both sides when, over the whole file, every line git's clean merge has and every
# line a conflict block carries appears in R between the copies the two sides need at least (max) and the copies they hold
# together (sum), and R holds no line from nowhere. The block sides come from merge-file --diff3, so a line both sides
# hold sits in both sides instead of being trimmed out of one (the wrong refusal d17a1f58), and a side empty in diff3 is a
# genuine delete and cannot keep both (the right refusal cdf06bd4).
KEPT_RANGES_AWK='
BEGIN { for (i = 0; i < n; i++) { lt = lt "<"; bar = bar "|"; eq = eq "="; gt = gt ">" } }
FNR == NR {
  l = $0
  if (state == 0) {
    if (index(l, lt " ") == 1) { state = 1; ocount = 0; tcount = 0; delete oc; delete tc; next }
    lo[l]++; hi[l]++; next
  }
  if (state == 1) {
    if (index(l, bar " ") == 1) { state = 2; next }
    if (l == eq) { state = 3; next }
    if (index(l, gt " ") == 1) { finish(); next }
    oc[l]++; ocount++; next
  }
  if (state == 2) {
    if (l == eq) { state = 3; next }
    if (index(l, gt " ") == 1) { finish(); next }
    next
  }
  if (state == 3) {
    if (index(l, gt " ") == 1) { finish(); next }
    tc[l]++; tcount++; next
  }
  next
}
{ got[$0]++ }
function finish() {
  if (ocount == 0 || tcount == 0) bad = 1
  blocks++
  for (l in oc) { t = (l in tc) ? tc[l] : 0; lo[l] += (oc[l] > t ? oc[l] : t); hi[l] += oc[l] + t }
  for (l in tc) if (!(l in oc)) { lo[l] += tc[l]; hi[l] += tc[l] }
  delete oc; delete tc; state = 0
}
END {
  if (state != 0 || blocks == 0 || bad) exit 1
  for (l in got) { if (!(l in lo) || got[l] > hi[l]) exit 1 }
  for (l in lo) { if ((l in got ? got[l] : 0) < lo[l]) exit 1 }
  exit 0
}'

# A conflicted path keeps both sides when its merge-commit blob has git's clean lines, a keep-both multiset of each
# conflict block's two diff3 sides, and git's mode. Runs with GIT_DIR on the scratch repo and $scratch for its temp files.
kept_conflict() { # <git's merged tree> <merge> <path> <ours oid> <theirs oid> [<base oid>]
  local merged mine f_ours f_base f_theirs f_merged f_res rc=0
  merged="$(tree_entry "$1" "$3")" || return 2
  mine="$(tree_entry "$2" "$3")" || return 2
  { [ "${mine#* blob }" != "$mine" ] && [ "${merged#* blob }" != "$merged" ]; } || return 1
  [ "${mine%% *}" = "${merged%% *}" ] || return 1
  f_ours="$scratch/kc.ours" f_base="$scratch/kc.base" f_theirs="$scratch/kc.theirs" f_merged="$scratch/kc.merged" f_res="$scratch/kc.res"
  git cat-file blob "$4" >"$f_ours" || return 2
  git cat-file blob "$5" >"$f_theirs" || return 2
  if [ -n "${6:-}" ]; then git cat-file blob "$6" >"$f_base" || return 2; else : >"$f_base"; fi
  git cat-file blob "${mine##* }" >"$f_res" || return 2
  if marker_lookalike "$f_ours" "$f_base" "$f_theirs"; then return 1; fi
  git merge-file --diff3 --marker-size="$MERGE_MARKER_SIZE" -p "$f_ours" "$f_base" "$f_theirs" >"$f_merged" || rc=$?
  if [ "$rc" -ge 128 ]; then CLEAN_MERGE_ERROR="git merge-file: exit $rc"; return 2; fi
  [ "$rc" -eq 0 ] && return 1
  LC_ALL=C awk -v n="$MERGE_MARKER_SIZE" "$KEPT_RANGES_AWK" "$f_merged" "$f_res"
}

# The range-mode rule for a line merge, whichever side the lane is on: every path git merges cleanly has git's result,
# and every conflicted path keeps both sides of each conflict block (kept_conflict). A conflict git left no block in
# (modify/delete, rename, binary, mode) cannot keep both sides, so it fails, as do -s ours, one side of a block, a
# checkout of one side and a revert of a clean hunk next to a conflict. Only the merged parent's receipt is at stake: an
# independent receipt of the merge itself still covers it (a self receipt may not, see verify_with).
keeps_both_sides() { # <merge> <first parent> <merged parent>; exit 0 keeps both sides, 1 drops or changes a side, 2 could not run
  local status=0 path paths rc
  KEEP_BOTH_PATH=""
  isolated_merge_tree "$2" "$3" "$1" || status=$?
  [ "$status" -le 1 ] || return 2
  # A grep or sed that fails (exit 2 or more) is no verdict: it must not read as a line found or not found.
  path="$(LC_ALL=C sed -n 's/^N //p' <<<"$MERGE_TREE_OUT")" || { CLEAN_MERGE_ERROR="sed failed"; return 2; }
  [ -z "$path" ] || { KEEP_BOTH_PATH="${path%%$'\n'*}"; return 1; }
  paths="$(LC_ALL=C sed -n 's/^D //p' <<<"$MERGE_TREE_OUT")" || { CLEAN_MERGE_ERROR="sed failed"; return 2; }
  while IFS= read -r path; do
    [ -n "$path" ] || continue
    KEEP_BOTH_PATH="$path"
    case "$path" in '"'*) return 1 ;; esac
    LC_ALL=C grep -qxF -- "K $path" <<<"$MERGE_TREE_OUT" && continue
    rc=$?; [ "$rc" = 1 ] && return 1
    CLEAN_MERGE_ERROR="grep exit $rc"; return 2
  done <<<"$paths"
  KEEP_BOTH_PATH=""
}

clean_merge_message() { # <merge> [line]
  if [ -n "$CLEAN_MERGE_ERROR" ]; then
    printf "could not run git's merge to check the merge %s, so the check refuses it without a verdict on the merge: %s\nfree the temp dir or fix git, then run the check again" "$1" "$CLEAN_MERGE_ERROR"
    return
  fi
  if [ "${2:-}" = line ]; then
    printf "a merge on the integration line must keep both sides, but %s does not at %s: it differs from git's merge on a path git merges cleanly, or resolves a conflict block with other than all lines of both its sides, or has a conflict git left no conflict block in (modify/delete, rename, binary, mode) (-s ours, one side of a block, a checkout of one side, a reverted hunk)\nresolve the conflict on the lane before it lands, keeping every line of both sides of each conflict block, or get a receipt that covers the merge itself" "$1" "${KEEP_BOTH_PATH:-a path}"
    return
  fi
  printf "a pull of origin/dev/build must be git's clean merge of its two parents with no local merge config, but %s is not (it drops or changes a side, or resolves a conflict)\nredo the pull with git merge origin/dev/build, or rebase the local commits onto origin/dev/build" "$1"
}
