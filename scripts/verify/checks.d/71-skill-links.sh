#!/bin/bash
# run-checks: tree
# SKILLS-LINKED: every .agents/skills/<name> has a tracked .claude/skills/<name> link.
# --staged: run when a staged path can change the result. --all: whole tree. Contract: scripts/verify/checks.d/README
set -euo pipefail
root="${PARENTODO_CHECK_ROOT:-$(cd "$(dirname "$0")/../../.." && pwd -P)}"
cd "$root"
mode="${1:---all}"
case "$mode" in --staged|--all) ;; *) echo "SKILLS-LINKED: unknown mode '$mode' at scripts/verify/checks.d/$(basename "$0"):1. Fix: pass --staged or --all." >&2; exit 1 ;; esac
if [ "$mode" = --staged ]; then
  # Deletions count: removing a file a skill, a link or a hook needs is a finding.
  staged="$(node scripts/verify/lib/changed-paths.js --staged)"
  grep -E '^(\.agents/skills/|\.claude/skills/)' <<<"$staged" >/dev/null || exit 0
fi
exec node scripts/verify/check-skill-links.js --root "$root"
