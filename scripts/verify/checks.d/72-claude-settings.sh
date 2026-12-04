#!/bin/bash
# run-checks: tree
# run-checks: track B
# CLAUDE-SETTINGS: the committed Claude Code settings allow nothing dangerous and keep fail-closed hooks wired.
# --staged: run when a staged path can change the result. --all: whole tree. Contract: scripts/verify/checks.d/README
set -euo pipefail
root="${PARENTODO_CHECK_ROOT:-$(cd "$(dirname "$0")/../../.." && pwd -P)}"
cd "$root"
mode="${1:---all}"
case "$mode" in --staged|--all) ;; *) echo "CLAUDE-SETTINGS: unknown mode '$mode' at scripts/verify/checks.d/$(basename "$0"):1. Fix: pass --staged or --all." >&2; exit 1 ;; esac
if [ "$mode" = --staged ]; then
  # Deletions count: removing a file a skill, a link or a hook needs is a finding.
  source scripts/verify/lib/select.sh
  select_staged CLAUDE-SETTINGS -- .claude/ .agents/playbooks/ scripts/verify/agent-command-policy.js scripts/verify/agent-command-shell.js scripts/verify/agent-command-rules.js scripts/verify/agent-command-lex.js
fi
exec node scripts/verify/check-claude-settings.js --root "$root"
