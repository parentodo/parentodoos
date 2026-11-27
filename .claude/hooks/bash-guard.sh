#!/bin/bash
# PreToolUse (Bash): refuses raw xcodebuild and high-risk deploys before an agent runs them.
# The rules live in scripts/verify/agent-command-policy.js. Exit 2 blocks the call and shows
# the reason to the model. Any failure to run the check blocks too (fail closed).
# For git commit it also asks poteto-playbook-gate.sh, which owns the playbook rule, and hands the policy the answer.
set -uo pipefail

root="${CLAUDE_PROJECT_DIR:-$(cd "$(dirname "$0")/../.." && pwd)}"
policy="$root/scripts/verify/agent-command-policy.js"
# The policy requires the other two files at load time, so all three must be on disk.
parts=(agent-command-policy.js agent-command-rules.js agent-command-shell.js)
if ! command -v node >/dev/null 2>&1; then
  echo "BASH-GUARD: Bash safety check could not run: node is not installed or not on PATH. Fix: install Node.js (brew install node), then retry the command." >&2
  exit 2
fi
for part in "${parts[@]}"; do
  if [ ! -f "$root/scripts/verify/$part" ]; then
    echo "BASH-GUARD: Bash safety check could not run: $root/scripts/verify/$part is missing. Fix: run 'git checkout -- scripts/verify/agent-command-policy.js scripts/verify/agent-command-rules.js scripts/verify/agent-command-shell.js' in this checkout, then retry." >&2
    exit 2
  fi
done
payload=$(cat)
# The sibling file, not one under $root: a root override names only the policy files.
gate="$(dirname "$0")/poteto-playbook-gate.sh"
commit_refusal=$("$gate" --commit-verdict <<<"$payload" 2>&1 >/dev/null)
verdict=$?
case "$verdict" in
  0) commit_refusal="" ;;
  2) [ -n "$commit_refusal" ] || commit_refusal="POTETO PLAYBOOK GATE: Playbook check could not run: the gate refused and printed no reason. Fix: run 'bash $gate --commit-verdict </dev/null' to see the fault and repair it, then retry the commit." ;;
  *) commit_refusal="POTETO PLAYBOOK GATE: Playbook check could not run: $gate exited $verdict (missing or not executable?). Fix: run 'git checkout -- .claude/hooks/poteto-playbook-gate.sh' in this checkout, then retry the commit." ;;
esac
# A gate that cannot run blocks only what the rule is about: the policy uses the text for git commit alone.
node "$policy" --commit-refusal "$commit_refusal" <<<"$payload"
status=$?
case "$status" in
  0|2) exit "$status" ;;
  *)
    echo "BASH-GUARD: Bash safety check could not run: the policy exited $status. Fix: run 'node --test scripts/verify/agent-command-policy.test.js' and repair the failure, then retry." >&2
    exit 2
    ;;
esac
