#!/bin/bash
# The harness-suite closure stamp: a record a full script-test pass writes for
# the landing range it ran on, kept beside the whole-tree digest stamp
# (parentodo-script-tests.stamp). Sourced by verify/preflight/checks-scripts.sh;
# no strict-mode assumptions.
#
# The record names the landing base and its tree (the base full-suite pass
# tree), the head tree, the executed test list and the input digest of that
# pass. A later run may skip the suite on the record alone when the landing
# base, the test list and the input digest still match; a missing record, a
# different base or a changed list or digest runs the suite. The head tree is
# evidence of the pass, not a match key: a lane commits the edits it passed on
# and the tree moves with the same content.

# The landing base: the commit this range started from, read the same way the
# merge gate reads it (dev/build, then origin/dev/build). A checkout with no
# such commit falls back to its own HEAD, and one with no commit prints nothing.
harness_suite_landing_base() {
  local root="$1" base=""
  base="$(cd "$root" && git merge-base HEAD dev/build 2>/dev/null)" || base=""
  if [ -z "$base" ]; then
    base="$(cd "$root" && git merge-base HEAD origin/dev/build 2>/dev/null)" || base=""
  fi
  if [ -z "$base" ]; then
    base="$(cd "$root" && git rev-parse --verify --quiet 'HEAD^{commit}' 2>/dev/null)" || base=""
  fi
  [ -z "$base" ] || printf '%s\n' "$base"
}

# The tree of a commit, or nothing when the ref is not a commit here.
harness_suite_tree_of() {
  local root="$1" ref="$2" tree=""
  [ -n "$ref" ] || return 0
  tree="$(cd "$root" && git rev-parse --verify --quiet "$ref^{tree}" 2>/dev/null)" || tree=""
  [ -z "$tree" ] || printf '%s\n' "$tree"
}

# Reads repo-relative test paths on stdin and prints a digest over their names,
# contents and executable bits. A missing file fails the call, so the caller
# runs the suite instead of trusting a stale list.
harness_suite_tests_digest() {
  local root="$1"
  input_digest "$root" harness-suite-tests || return 1
}

harness_suite_closure_path() {
  local root="$1"
  # The merge gate never reads or writes the closure record: it is a lane-run
  # skip, and a record its own user can write must not stand in for gate work.
  [ "${MERGE_GATE:-}" != true ] || return 1
  if [ -n "${PARENTODO_SCRIPT_TESTS_CLOSURE:-}" ]; then
    printf '%s\n' "$PARENTODO_SCRIPT_TESTS_CLOSURE"
    return
  fi
  input_stamp_path "$root" parentodo-script-tests.closure
}

harness_suite_closure_write() {
  local root="$1" base="$2" base_tree="$3" head_tree="$4" tests="$5" digest="$6" count="$7"
  local file tmp
  file="$(harness_suite_closure_path "$root")" || return 1
  [ -n "$file" ] || return 1
  tmp="$file.$$"
  {
    printf 'base=%s\n' "$base"
    printf 'base_tree=%s\n' "$base_tree"
    printf 'head_tree=%s\n' "$head_tree"
    printf 'tests=%s\n' "$tests"
    printf 'count=%s\n' "$count"
    printf 'input=%s\n' "$digest"
  } >"$tmp" || { rm -f "$tmp"; return 1; }
  mv -f "$tmp" "$file" || { rm -f "$tmp"; return 1; }
}

# Succeeds only when the record names this landing base, this test list and this
# input digest. An unreadable or incomplete record never matches.
harness_suite_closure_matches() {
  local root="$1" base="$2" tests="$3" digest="$4" file record_base record_tests record_input
  file="$(harness_suite_closure_path "$root")" || return 1
  [ -n "$file" ] && [ -f "$file" ] || return 1
  record_base="$(sed -n 's/^base=//p' "$file")" || return 1
  record_tests="$(sed -n 's/^tests=//p' "$file")" || return 1
  record_input="$(sed -n 's/^input=//p' "$file")" || return 1
  [ -n "$record_tests" ] && [ -n "$record_input" ] || return 1
  [ "$record_base" = "$base" ] && [ "$record_tests" = "$tests" ] && [ "$record_input" = "$digest" ]
}
