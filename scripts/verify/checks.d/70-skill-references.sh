#!/bin/bash
# SKILL-REFS: every test id, path, script and simulator a project skill names must exist.
# --staged: run when a staged path can change the result. --all: whole tree.
set -euo pipefail
root="$(git rev-parse --show-toplevel)"
cd "$root"
mode="${1:---all}"
case "$mode" in --staged|--all) ;; *) echo "SKILL-REFS: unknown mode '$mode' at scripts/verify/checks.d/$(basename "$0"):1. Fix: pass --staged or --all." >&2; exit 1 ;; esac
staged_matches() { git diff --cached --name-only -z | tr '\0' '\n' | grep -Eq "$1"; }
if [ "$mode" = --staged ] && ! staged_matches '^(\.agents/skills/|parentodo-ios/Parentodo(UI)?Tests/|scripts/|parentodo-ios/[^/]+\.swift$)'; then exit 0; fi
exec node scripts/verify/check-skill-references.js
