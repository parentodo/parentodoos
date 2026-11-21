#!/bin/bash
# PreToolUse (Bash): refuses raw xcodebuild and high-risk deploys before an agent runs them.
# The rules live in scripts/verify/agent-command-policy.js. Exit 2 blocks the call and shows
# the reason to the model. Any failure to run the check blocks too (fail closed).
set -uo pipefail

root="${CLAUDE_PROJECT_DIR:-$(cd "$(dirname "$0")/../.." && pwd)}"
policy="$root/scripts/verify/agent-command-policy.js"
if ! command -v node >/dev/null 2>&1; then
  echo "BASH-GUARD: Bash safety check could not run: node is not installed or not on PATH. Fix: install Node.js (brew install node), then retry the command." >&2
  exit 2
fi
if [ ! -f "$policy" ]; then
  echo "BASH-GUARD: Bash safety check could not run: $policy is missing. Fix: run 'git checkout -- scripts/verify/agent-command-policy.js' in this checkout, then retry." >&2
  exit 2
fi
node "$policy"
status=$?
case "$status" in
  0|2) exit "$status" ;;
  *)
    echo "BASH-GUARD: Bash safety check could not run: the policy exited $status. Fix: run 'node --test scripts/verify/agent-command-policy.test.js' and repair the failure, then retry." >&2
    exit 2
    ;;
esac
