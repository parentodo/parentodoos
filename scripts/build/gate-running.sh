#!/bin/bash
# Is a merge gate running on this Mac? Exit 0 and print the pid of each gate process when one runs, exit 1 when none.
#   scripts/build/gate-running.sh
#   while scripts/build/gate-running.sh >/dev/null; do sleep 120; done     # wait for the gate to end
# A gate process is one that executes the gate, not one whose arguments name it: run-merge-gate.sh run as a program or
# by a shell, or node running scripts/verify/gate-runner.js. run-merge-gate.sh execs gate-runner.js at once, so a gate
# started from a terminal soon has no process that names run-merge-gate.sh, and "ps ax | grep run-merge-gate.sh" misses
# it. A "sh -c" wrapper, an editor, a test runner whose arguments name these files, and this script are not gates. The
# fixture gates that run-merge-gate.test.js starts run the real files, so they count for the seconds they live.
# When ps fails the answer is unknown, and an unknown answer must not read as "no gate": exit 0 with a note on stderr.
set -euo pipefail

if ! listing="$(ps -axww -o pid= -o args=)"; then
  echo "gate-running: ps failed, so assume a gate runs, at scripts/build/gate-running.sh:13. Fix: check that ps works here." >&2
  exit 0
fi

gates="$(awk '
  function base(p) { sub(/.*\//, "", p); return p }
  # The first operand after the options of the program in field 2. Options that take a value consume it; -c, -e and
  # --test mean the program runs no file operand, so there is none.
  function operand(   i, a) {
    for (i = 3; i <= NF; i++) {
      a = $i
      if (a == "-c" || a == "-e" || a == "--eval" || a == "-p" || a == "--print" || a == "--test") return ""
      if (a == "-o" || a == "+o" || a == "-O" || a == "+O" || a == "-r" || a == "--require") { i++; continue }
      if (a ~ /^[-+]/) continue
      return a
    }
    return ""
  }
  {
    program = base($2)
    if (program == "run-merge-gate.sh") { print $1; next }
    if (program ~ /^-?(ba|z|da|k)?sh$/ && base(operand()) == "run-merge-gate.sh") { print $1; next }
    if (program ~ /^node(js)?$/ && operand() ~ /(^|\/)scripts\/verify\/gate-runner\.js$/) print $1
  }
' <<<"$listing")"

[ -n "$gates" ] || exit 1
printf '%s\n' "$gates"
