# Sourced by every script that records a process as the owner of a lease, lock, queue ticket or boot stamp (bash or zsh).
# ps lstart follows the reader's LC_ALL/LC_TIME/LANG and TZ: one process prints "Mon Nov 23 02:15:50 2026" in an en_US
# shell, "Mon Nov 23 10:15:50 2026" under TZ=UTC and "2026년 11월 23일 월요일 02시 15분 50초" under ko_KR.UTF-8. So a start
# time recorded by a Korean terminal never matched the one an agent shell read, and the live owner was reaped.

_proc_trim() { sed 's/^[[:space:]]*//;s/[[:space:]]*$//'; }

# proc_start <pid>: pid's start time in the one form every shell records and compares (C locale, UTC); empty when ps
# cannot read it.
proc_start() { LC_ALL=C TZ=UTC0 ps -o lstart= -p "$1" 2>/dev/null | _proc_trim; }

# proc_start_local <pid>: the start time as this shell's own locale and zone print it. Records written before proc_start
# hold this form, and older copies of these scripts still write and read it.
proc_start_local() { ps -o lstart= -p "$1" 2>/dev/null | _proc_trim; }

# proc_same_start <pid> <start> [local start]: false only when ps reads pid's start time and it differs from the record,
# that is, the pid now names another process. <start> is a proc_start record; without one, <local start> is compared in
# this shell's own form. A start ps cannot read (a fork failure under load, or a pid that exited a moment ago) counts as
# the same: reaping a live owner lets two runs share a simulator, while a dead one is caught by kill -0 on the next poll.
proc_same_start() {
  local now
  if [ -n "${2:-}" ]; then
    now="$(proc_start "$1")"
    [ -z "$now" ] || [ "$now" = "$2" ]
  elif [ -n "${3:-}" ]; then
    now="$(proc_start_local "$1")"
    [ -z "$now" ] || [ "$now" = "$3" ]
  fi
}
