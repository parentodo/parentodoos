#!/bin/bash
# run-checks: outside
# run-checks: track B
# MERGE-GATE: what reaches dev/build needs a passing gate for its tree, sized by the tier tool as the base of the landing holds it (t0, t1, t2, design, full or calendar).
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
[ "$mode" = --all ] || exit 0  # green-ok: the --staged snapshot has no merge in progress; the merge hooks call merge-gate.js --staged on the real index
exec node scripts/verify/merge-gate.js --all
