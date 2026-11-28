#!/bin/bash
# Is a merge gate running on this Mac? Exit 0 and print the pid of each gate process when one runs, exit 1 when none.
#   scripts/build/gate-running.sh
#   until scripts/build/gate-running.sh >/dev/null; [ $? -eq 1 ]; do sleep 120; done   # wait; only exit 1 ends it
# A gate process is one that executes the gate, not one whose arguments name it: run-merge-gate.sh run as a program or
# by a shell, or node running scripts/verify/gate-runner.js. run-merge-gate.sh execs gate-runner.js at once, so a gate
# started from a terminal soon has no process that names run-merge-gate.sh, and "ps ax | grep run-merge-gate.sh" misses
# it. A "sh -c" wrapper, an editor, a test runner whose arguments name these files, and this script are not gates. The
# fixture gates that run-merge-gate.test.js starts run the real files, so they count for the seconds they live.
# Exit 1 ("no gate") comes only from a complete answer. When the answer is unknown (ps or awk fails, or the listing is
# empty or lacks this script's own process) the script exits 0 like a running gate, with a "gate-running:" note on
# stderr and no pid, so the wait loop above keeps waiting and says why.
set -euo pipefail

unknown() {
  echo "gate-running: $1, so assume a gate runs, at scripts/build/gate-running.sh:${2}. Fix: check that ps and awk work here." >&2
  exit 0
}
trap 'unknown "a command failed" "$LINENO"' ERR

listing="$(ps -axww -o pid= -o args=)" || unknown "ps failed" "$LINENO"
grep -qE "^[[:space:]]*$$[[:space:]]" <<<"$listing" \
  || unknown "the ps listing lacks this script's own process $$" "$LINENO"

gates="$(awk '
  function base(p) { sub(/.*\//, "", p); return p }
  # The first operand after the options of the program in field 2. Options that take a value consume it; -c of a
  # shell and -e, -p and --test of node mean the program runs no file operand, so there is none. For bash, -p is
  # privileged mode, which run-merge-gate.sh runs in.
  function operand(node,   i, a) {
    for (i = 3; i <= NF; i++) {
      a = $i
      if (a == "-c" || (node && (a == "-e" || a == "--eval" || a == "-p" || a == "--print" || a == "--test"))) return ""
      if (a == "-o" || a == "+o" || a == "-O" || a == "+O" || a == "-r" || a == "--require") { i++; continue }
      if (a ~ /^[-+]/) continue
      return a
    }
    return ""
  }
  {
    program = base($2)
    if (program == "run-merge-gate.sh") { print $1; next }
    if (program ~ /^-?(ba|z|da|k)?sh$/ && base(operand(0)) == "run-merge-gate.sh") { print $1; next }
    if (program ~ /^node(js)?$/ && operand(1) ~ /(^|\/)scripts\/verify\/gate-runner\.js$/) print $1
  }
' <<<"$listing")"

trap - ERR
[ -n "$gates" ] || exit 1
printf '%s\n' "$gates"
