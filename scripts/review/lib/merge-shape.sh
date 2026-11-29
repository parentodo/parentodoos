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
  local integ; integ="$(git rev-parse --verify --quiet dev/build 2>/dev/null || true)"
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

# git merge-tree --write-tree of two commits into MERGE_TREE_OUT: the tree, then "C <path>" per conflicted path and, given
# a merge, "D <path>" per path where the merge differs from that tree, "N <path>" per conflicted path git left no
# conflict block in, and "K <path>" per differing conflicted path whose resolution keeps both sides (kept_conflict).
# Exit 0 clean, 1 conflicts, 2 could not run
# (CLEAN_MERGE_ERROR says why). It runs in a scratch repo over this one's objects and shallow boundary: a merge driver,
# merge.default, GIT_ATTR_SOURCE or .git/info/attributes (which no flag switches off in place) would make git's merge
# here agree with a merge that drops a side.
MERGE_TREE_OUT=""
KEEP_BOTH_PATH=""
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
    out="$(GIT_DIR="$scratch" git -c core.attributesFile=/dev/null -c core.quotePath=false merge-tree --write-tree --name-only --no-messages "$1" "$2" 2>"$scratch/stderr")" \
      || { status=$?; [ "$status" = 1 ] || { printf 'git merge-tree: %s' "$(cat <"$scratch/stderr")"; exit "$status"; }; }
    export GIT_DIR="$scratch"
    tree="${out%%$'\n'*}" diff="" kept=""
    if [ -n "${3:-}" ]; then
      diff="$(git -c core.quotePath=false diff-tree -r --no-renames --name-only "$tree" "$3^{tree}" 2>&1)" \
        || { printf 'git diff-tree: %s' "$diff"; exit 2; }
      while IFS= read -r path; do
        [ -n "$path" ] && [ "$out" != "$tree" ] || continue
        has_conflict_block "$tree" "$path" || { rc=$?; [ "$rc" = 1 ] || { printf 'grep exit %s on %s' "$rc" "$path"; exit 2; }; kept="${kept}N $path"$'\n'; continue; }
        grep -qxF -- "$path" <<<"$diff" || { rc=$?; [ "$rc" = 1 ] || { printf 'grep exit %s on %s' "$rc" "$path"; exit 2; }; continue; }
        kept_conflict "$tree" "$3" "$path" || { rc=$?; [ "$rc" = 1 ] || { printf 'awk exit %s on %s' "$rc" "$path"; exit 2; }; continue; }
        kept="${kept}K $path"$'\n'
      done <<<"${out#*$'\n'}"
    fi
    printf '%s\n' "$tree"
    [ "$out" = "$tree" ] || printf '%s\n' "${out#*$'\n'}" | sed 's/^/C /' || { printf 'sed failed'; exit 2; }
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

# R must read as git's conflicted file with each conflict block replaced by exactly the lines of its two sides (not the
# diff3 base section), each as often as the two sides hold it together, in any order. A block with an empty side (one
# side deleted the lines the other changed) cannot keep both sides.
KEPT_BLOCKS_AWK='
FNR == NR { t[++nt] = $0; next }
{ r[++nr] = $0 }
END {
  for (i = 1; i <= nt; i++) {
    l = t[i]
    if (state == 0 && l ~ /^<<<<<<< /) { state = 1; side = 1; kind[++nk] = "B"; size[nk] = 0; sides[1] = sides[2] = 0; blocks++; continue }
    if (state == 1 && l ~ /^[|]{7} /) { state = 2; continue }
    if (state > 0 && l == "=======") { state = 1; side = 2; continue }
    if (state > 0 && l ~ /^>>>>>>> /) { state = 0; if (!sides[1] || !sides[2]) exit 1; continue }
    if (state == 1) { want[nk, l]++; size[nk]++; sides[side]++; continue }
    if (state == 2) continue
    if (nk == 0 || kind[nk] != "F") { kind[++nk] = "F"; size[nk] = 0 }
    seg[nk, ++size[nk]] = l
  }
  if (state != 0 || blocks == 0) exit 1
  q = 0
  for (k = 1; k <= nk; k++) {
    if (q + size[k] > nr) exit 1
    delete seen
    for (j = 1; j <= size[k]; j++) {
      l = r[q + j]
      if (kind[k] == "F" ? l != seg[k, j] : ++seen[l] > want[k, l]) exit 1
    }
    q += size[k]
  }
  exit (q == nr ? 0 : 1)
}'

has_conflict_block() { # <git's tree> <path>: git's merged file for path is a blob with a conflict block
  local merged; merged="$(tree_entry "$1" "$2")"
  [ "${merged#* blob }" != "$merged" ] && grep -q '^<<<<<<< ' <<<"$(git cat-file blob "${merged##* }")"
}

# A conflicted path keeps both sides when the merge has git's lines outside the conflict blocks, both sides' lines of
# each block inside it, and git's mode. Runs with GIT_DIR on the scratch repo that holds git's tree.
kept_conflict() { # <git's tree> <merge> <path>
  local merged mine
  merged="$(tree_entry "$1" "$3")" mine="$(tree_entry "$2" "$3")"
  [ "${mine#* blob }" != "$mine" ] && [ "${mine%% *}" = "${merged%% *}" ] || return 1
  awk "$KEPT_BLOCKS_AWK" <(git cat-file blob "${merged##* }") <(git cat-file blob "${mine##* }")
}

# The range-mode rule for a line merge, whichever side the lane is on: every path git merges cleanly has git's result,
# and every conflicted path keeps both sides of each conflict block (kept_conflict). A conflict git left no block in
# (modify/delete, rename, binary, mode) cannot keep both sides, so it fails, as do -s ours, one side of a block, a
# checkout of one side and a revert of a clean hunk next to a conflict. Only the merged parent's receipt is at stake: a
# receipt of the merge itself still covers it.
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
