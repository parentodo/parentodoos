#!/bin/bash -p
# The prime-agent adapter of scripts/agent/guard.js. prime-agent has no hook that can refuse a tool call, but it runs
# its shell command prefix (the shellCommandPrefix setting, PRIME_AGENT_BASH_COMMAND_PREFIX) in the same bash -c as
# every bash() command, before the command. The prefix calls this file with that script:
#   [ ! -x <clone>/scripts/agent/prime-agent.sh ] || <clone>/scripts/agent/prime-agent.sh "$BASH_EXECUTION_STRING" || exit 2 # parentodo-guard
# Outside a checkout of the clone that holds this file it allows everything. Inside, scripts/agent/prime-agent.js cuts
# the agent's command out of the script and judges it. Exit 0 allows; exit 2 refuses with the reason on stderr, and the
# prefix's "exit 2" then ends the script before the command runs. Any failure to run the check refuses (fail closed).
set -uo pipefail

here=$(cd "$(dirname "$0")" && pwd)
mine=$(cd "$here" && git rev-parse --path-format=absolute --git-common-dir 2>/dev/null) || exit 0
theirs=$(git rev-parse --path-format=absolute --git-common-dir 2>/dev/null) || exit 0
[ "$mine" = "$theirs" ] || exit 0

if ! command -v node >/dev/null 2>&1; then
  echo "BASH-GUARD: Bash safety check could not run: node is not installed or not on PATH. Fix: install Node.js (brew install node), then retry the command." >&2
  exit 2
fi
node "$here/prime-agent.js" "${1-}"
status=$?
case "$status" in
  0|2) exit "$status" ;;
  *)
    echo "BASH-GUARD: Bash safety check could not run: the prime-agent adapter exited $status. Fix: run 'node --test scripts/agent/adapters.test.js' and repair the failure, then retry." >&2
    exit 2 ;;
esac
