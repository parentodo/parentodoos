#!/usr/bin/env bash
# Sourced by review-receipt.sh: is_ancestor, and the answers for it that cost no git call each. Uses RFI_SHAS from
# receipt_index.
#
# Q is the set of commits a run asks about: the commits among the receipts' baseSha and headSha values, and whatever
# the caller adds. A pivot p holds two answers for every Q commit x: x is an ancestor of p (ANA_<p>_<x>) and x descends
# from p (AND_<p>_<x>). Both come from a walk that has to succeed in full, so a history git cannot walk gets no pivot,
# and the direct merge-base call answers it, with its own refusal. A commit becomes a pivot on its second question that
# pairs it with a Q commit; one question takes the direct call, which costs less than a pivot.
ANC_Q_BUILT=""
ANC_Q_LIST=""
ANC_RC=""
ANC_LAZY=""
ANC_Q_READ=""

anc_is_sha() { [ "${#1}" = 40 ] && case "$1" in *[!0123456789abcdef]*) return 1 ;; esac; }

# anc_q_build [<commit>...]: Q from the receipt index and the given commits, once per process.
anc_q_build() {
  local list c
  [ -z "$ANC_Q_BUILT" ] || return 0
  ANC_Q_BUILT=1
  if [ -n "$RFI_SHAS" ]; then
    list="$(printf '%s\n' "$RFI_SHAS" | tr ' ' '\n' | LC_ALL=C grep -xE '[0-9a-f]{40}' | sort -u \
      | git cat-file --batch-check='%(objectname) %(objecttype)')" || list=""
  fi
  # A receipt sha this clone lacks, or one that names a tree or a blob, is no ancestor and has none: merge-base fails
  # on it and the cat-file check of the direct call answers no. A tag is left to git, which peels it.
  while read -r c type; do
    case "$type" in missing | tree | blob) ! anc_is_sha "$c" || printf -v "ANX_$c" 1 ;; esac
  done <<<"$list"
  for c in $(printf '%s\n' "$list" | awk '$2 == "commit" { print $1 }') "$@"; do
    anc_is_sha "$c" || continue
    printf -v "ANQ_$c" 1
    ANC_Q_LIST="$ANC_Q_LIST$c"$'\n'
  done
}

# anc_pivot <commit>: ANP_<commit> is 1 when its answers are in, 0 when git could not walk its history.
anc_pivot() {
  local p="$1" ancestors descendants code
  printf -v "ANP_$p" 0
  ancestors="$(git rev-list "$p^{commit}" 2>/dev/null)" || return 0
  descendants="$(printf '^%s^{commit}\n%s' "$p" "$ANC_Q_LIST" | git rev-list --ancestry-path --stdin 2>/dev/null)" || return 0
  # Each input starts with a label line, so an empty one still counts as a part.
  code="$(LC_ALL=C awk -v p="$p" '
    FNR == 1 { part++; next }
    part == 1 { q[$0] = 1; next }
    ($0 in q) { print (part == 2 ? "ANA_" : "AND_") p "_" $0 "=1" }' \
    <(echo q; printf '%s' "$ANC_Q_LIST") <(echo ancestors; printf '%s\n' "$ancestors") \
    <(echo descendants; printf '%s\n' "$descendants"))" || return 0
  eval "$code"
  printf -v "ANP_$p" 1
  ANC_Q_READ=1
}

# anc_from_pivot <a> <b>: when a pivot, Q or a sha git lacks answers whether a is an ancestor of b, sets ANC_RC to 0 or 1.
anc_from_pivot() {
  local a="$1" b="$2" v="ANX_$1" w="ANX_$2"
  if [ -n "${!v-}${!w-}" ]; then ANC_RC=1; return 0; fi
  v="ANQ_$1" w="ANQ_$2"
  if [ -n "${!v-}" ]; then
    # Both walks of a pivot read the whole history of every Q commit, and that is all git needs to answer (x, x).
    if [ "$a" = "$b" ] && [ -n "$ANC_Q_READ" ]; then ANC_RC=0; return 0; fi
    v="ANP_$b"
    if [ "${!v-}" = 1 ]; then v="ANA_${b}_$a"; ANC_RC=1; [ -z "${!v-}" ] || ANC_RC=0; return 0; fi
  fi
  if [ -n "${!w-}" ]; then
    v="ANP_$a"
    if [ "${!v-}" = 1 ]; then v="AND_${a}_$b"; ANC_RC=1; [ -z "${!v-}" ] || ANC_RC=0; return 0; fi
  fi
  return 1
}

# anc_count <a> <b>: counts a question about a and b, and makes a pivot of either one asked for the second time. Only
# a scan of the whole store sets ANC_LAZY: a check that asks a few questions pays less with the direct call.
anc_count() {
  local a="$1" b="$2" v n pair
  [ -n "$ANC_LAZY" ] && [ "$a" != "$b" ] || return 0
  for v in "ANN_$a" "ANN_$b"; do n="${!v-0}"; printf -v "$v" %s "$((n + 1))"; done
  for pair in "$a $b" "$b $a"; do
    v="ANN_${pair% *}"
    [ "${!v}" -ge 2 ] || continue
    anc_q_build
    v="ANX_$a" n="ANX_$b"
    [ -z "${!v-}${!n-}" ] || return 0
    v="ANP_${pair% *}" n="ANQ_${pair#* }"
    [ -n "${!v-}" ] || [ -z "${!n-}" ] || anc_pivot "${pair% *}"
  done
}

# git merge-base --is-ancestor exits 1 for "no"; any other non-zero exit is an error (git-merge-base(1)). A pivot
# or an earlier answer (ANM_<a>_<b>) answers first when both are full SHAs. Uses fail from the caller.
is_ancestor() {
  local rc=0 err memo=""
  if anc_is_sha "$1" && anc_is_sha "$2"; then
    ! anc_from_pivot "$1" "$2" || return "$ANC_RC"
    memo="ANM_$1_$2"
    [ -z "${!memo-}" ] || return "${!memo}"
    anc_count "$1" "$2"
    ! anc_from_pivot "$1" "$2" || return "$ANC_RC"
  fi
  err="$(git merge-base --is-ancestor "$1" "$2" 2>&1)" || rc=$?
  if [ "$rc" -le 1 ]; then
    [ -z "$memo" ] || printf -v "$memo" %s "$rc"
    return "$rc"
  fi
  git cat-file -e "$1^{commit}" 2>/dev/null && git cat-file -e "$2^{commit}" 2>/dev/null || { [ -z "$memo" ] || printf -v "$memo" 1; return 1; }
  printf '%s\n' "$err" >&2
  fail "ANCESTRY: git cannot tell whether ${1:0:12} is an ancestor of ${2:0:12} (git exit $rc, its error is above), so no receipt check that rests on it can be trusted, at $1. Fix: git fsck --connectivity-only names the missing objects; fetch them (git fetch origin) and check again."
}
