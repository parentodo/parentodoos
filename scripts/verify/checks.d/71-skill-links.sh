#!/bin/bash
# SKILLS-LINKED: every .agents/skills/<name> has a tracked .claude/skills/<name> link.
# --staged: run when a staged path can change the result. --all: whole tree.
set -euo pipefail
root="$(git rev-parse --show-toplevel)"
cd "$root"
mode="${1:---all}"
case "$mode" in --staged|--all) ;; *) echo "SKILLS-LINKED: unknown mode '$mode' at scripts/verify/checks.d/$(basename "$0"):1. Fix: pass --staged or --all." >&2; exit 1 ;; esac
staged_matches() { git diff --cached --name-only -z | tr '\0' '\n' | grep -Eq "$1"; }
if [ "$mode" = --staged ] && ! staged_matches '^(\.agents/skills/|\.claude/skills/)'; then exit 0; fi
exec node scripts/verify/check-skill-links.js
