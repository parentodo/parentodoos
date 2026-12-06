#!/bin/bash -p
# Sourced by the hooks that judge review receipts. judge_tools <commit> sets JUDGE_SCRIPTS to a scripts folder taken
# from <commit>'s tree, so a landing is judged by the receipt tools of the commit it lands on: during a merge, or a push
# of dev/build, the checkout is the merged tree, and a lane that edits review-receipt.sh or check-review-receipts.sh
# must not change what judges it (issue #129). A commit whose tree holds no review-receipt.sh (history before the
# tool, a scratch repository) gets the checkout's scripts folder. git runs the hook files themselves from
# core.hooksPath in the checkout, so they and this file stay the trust root that only an independent review protects.
judge_tools() {
  local held
  held="$(git ls-tree --full-tree --name-only "$1" -- scripts/review/review-receipt.sh)" || {
    printf 'JUDGE-TOOL: git cannot read the tree of %s (its error is above), so the receipt tool that judges this landing cannot be chosen, at %s. Fix: git fsck --connectivity-only names the missing objects; fetch them (git fetch origin) and run the same git command again.\n' "$1" "$1" >&2
    exit 1
  }
  if [ -z "$held" ]; then
    JUDGE_SCRIPTS="$hooks_dir/../.."
    return 0
  fi
  if [ -z "${judge_root:-}" ]; then
    judge_root="$(mktemp -d)"
    trap 'judge_status=$?; [ -z "${judge_root:-}" ] || rm -rf "$judge_root"; [ "$judge_status" -ne 0 ] || [ "${judge_hook_done:-}" = true ] || judge_status=1; exit "$judge_status"' EXIT  # #139: bash 3.2 enters this trap with $? = 0 after a set -u death, so only a hook that ran judge_done ends 0
  fi
  judge_hook_done=false
  JUDGE_SCRIPTS="$(mktemp -d "$judge_root/scripts.XXXXXX")"
  { git archive --format=tar -o "$JUDGE_SCRIPTS.tar" "$1:scripts" && tar -x -f "$JUDGE_SCRIPTS.tar" -C "$JUDGE_SCRIPTS"; } || {
    printf 'JUDGE-TOOL: the scripts folder of %s cannot be read from git history (git archive or tar failed, its error is above), so nothing can judge this landing, at %s. Fix: run the same git command again; if it fails again, git fsck --connectivity-only names the missing objects.\n' "$1" "$1" >&2
    exit 1
  }
}

# Removes the judge copy once its verdict is in; a hook that sourced judge_tools reaches exit 0 only after this.
judge_release() {
  [ -z "${judge_root:-}" ] || rm -rf "$judge_root"
  judge_root=""
  judge_hook_done=true
}

# The last step of a hook that sourced this file: until it runs, the EXIT trap turns a 0 status into 1, so a death
# anywhere before it (a later ref, the checks after the verdicts) refuses.
judge_done() {
  judge_hook_done=true
}
