#!/bin/bash -p
# PreToolUse (Bash): refuses raw xcodebuild and high-risk deploys before an agent runs them.
# -p: bash reads no BASH_ENV, ENV, SHELLOPTS or exported function from the caller, each of which ran before line 1.
# The rules live in scripts/verify/agent-command-policy.js. Exit 2 blocks the call and shows
# the reason to the model. Any failure to run the check blocks too (fail closed).
set -uo pipefail

root="${CLAUDE_PROJECT_DIR:-$(cd "$(dirname "$0")/../.." && pwd)}"
policy="$root/scripts/verify/agent-command-policy.js"
# The policy requires the other files at load time, so all of them must be on disk.
parts=(agent-command-policy.js agent-command-rules.js agent-command-shell.js agent-command-lex.js agent-command-lock-rules.js)
if ! command -v node >/dev/null 2>&1; then
  echo "BASH-GUARD: Bash safety check could not run: node is not installed or not on PATH. Fix: install Node.js (brew install node), then retry the command." >&2
  exit 2
fi
for part in "${parts[@]}"; do
  if [ ! -f "$root/scripts/verify/$part" ]; then
    echo "BASH-GUARD: Bash safety check could not run: $root/scripts/verify/$part is missing. Fix: run 'git checkout -- scripts/verify/agent-command-policy.js scripts/verify/agent-command-rules.js scripts/verify/agent-command-shell.js scripts/verify/agent-command-lex.js scripts/verify/agent-command-lock-rules.js' in this checkout, then retry." >&2
    exit 2
  fi
done
payload=$(cat)
gate="$(dirname "$0")/poteto-playbook-gate.sh"
commit_refusal=$("$gate" --commit-verdict <<<"$payload" 2>&1 >/dev/null)
verdict=$?
case "$verdict" in
  0) commit_refusal="" ;;
  2) [ -n "$commit_refusal" ] || commit_refusal="POTETO PLAYBOOK GATE: Playbook check could not run: the gate refused and printed no reason. Fix: run 'bash $gate --commit-verdict </dev/null' to see the fault and repair it, then retry the commit." ;;
  *) commit_refusal="POTETO PLAYBOOK GATE: Playbook check could not run: $gate exited $verdict (missing or not executable?). Fix: run 'git checkout -- .claude/hooks/poteto-playbook-gate.sh' in this checkout, then retry the commit." ;;
esac
node "$policy" --commit-refusal "$commit_refusal" <<<"$payload"
status=$?
case "$status" in
  0|2) exit "$status" ;;
  *)
    echo "BASH-GUARD: Bash safety check could not run: the policy exited $status. Fix: run 'node --test scripts/verify/agent-command-policy.test.js' and repair the failure, then retry." >&2
    exit 2
    ;;
esac
