#!/bin/bash
# run-checks: outside
# MERGE-GATE: merges reaching dev/build need a passing gate for their tree, sized by diff-risk (design or full).
# --staged: run when a staged path can change the result. --all: whole tree. Contract: scripts/verify/checks.d/README
set -euo pipefail
root="${PARENTODO_CHECK_ROOT:-$(cd "$(dirname "$0")/../../.." && pwd -P)}"
cd "$root"
mode="${1:---all}"
case "$mode" in --staged|--all) ;; *) echo "MERGE-GATE: unknown mode '$mode' at scripts/verify/checks.d/$(basename "$0"):1. Fix: pass --staged or --all." >&2; exit 1 ;; esac
# --staged has nothing to judge: the snapshot has no merge in progress. pre-merge-commit and the merge branch of
# pre-commit call merge-gate.js --staged on the real index. --all (pre-push, once per pushed ref) judges the commits a
# dev/build push adds: pre-push names the remote ref and remote sha in PARENTODO_PUSH_REF and PARENTODO_PUSH_BASE, so
# "git push origin HEAD:dev/build" from any worktree counts. By hand, HEAD on the local dev/build counts.
[ "$mode" = --all ] || exit 0
# The judge is the remote dev/build's copy (PARENTODO_PUSH_BASE, else origin/dev/build), not the pushed tree's, so a
# push that weakens diff-risk.js or merge-gate.js is judged by the code dev/build has (review r4 P2). A remote without
# the gate (its first landing) leaves the pushed copy, which judges only commits made on top of the gate.
trusted="${PARENTODO_PUSH_BASE:-refs/remotes/origin/dev/build}"
git cat-file -e "$trusted:scripts/verify/merge-gate.js" 2>/dev/null || exec node scripts/verify/merge-gate.js --all
gate="$(mktemp -d "${TMPDIR:-/tmp}/parentodo-gate.XXXXXX")"
trap 'rm -rf "$gate"' EXIT
code=(scripts/verify)
git cat-file -e "$trusted:scripts/review" 2>/dev/null && code+=(scripts/review)
git archive -o "$gate/code.tar" "$trusted" "${code[@]}"
tar -xf "$gate/code.tar" -C "$gate"
node "$gate/scripts/verify/merge-gate.js" --all
