#!/bin/bash
# The check slots of this machine, in two classes, so that long work does not queue behind short work or starve it:
#   long   whole-tree work: a push that runs every check (run-checks.sh --commit), --all, TLC, a build. Slots:
#          PARENTODO_HOOK_SLOTS_LONG, or an eighth of the logical cpus and at least 1.
#   short  a push that checks a range, a small node run. Slots: PARENTODO_HOOK_SLOTS_SHORT, or a quarter of the
#          logical cpus and at least 1 (measured on the Intel i7: two --range runs at once take as long as one, four
#          take twice as long each).
# pre-push takes a slot for each run of the checks, and scripts/build/hook-slot.sh run takes one for a lane's own
# heavy job. A commit takes none: its hook runs no test.
# Source this file, then call hook_slot_take <class> "<worktree> <ref or job>" [<name for the messages>].
# A slot is a kernel lock on ${PARENTODO_HOOK_SLOT_DIR:-/tmp/parentodo-hook-slots}/<class>-slot<i>.lock, held on
# descriptor 8 of the calling shell until hook_slot_release or the end of that shell, also when it is killed. Close 8
# for what the shell starts ("8>&-"), or a process that outlives it keeps the slot. <class>-slot<i>.holder says who
# holds it; only the waiting line reads that file.

hook_slot_count() {
  local n share
  case "$1" in
    long) n="${PARENTODO_HOOK_SLOTS_LONG:-}"; share=8 ;;
    short) n="${PARENTODO_HOOK_SLOTS_SHORT:-}"; share=4 ;;
    *) echo "HOOK-SLOT: '$1' is not a slot class, so no slot can be taken, at scripts/build/lib/hook-slots.sh:1. Fix: name the class long (whole-tree work) or short (a range or a small run)." >&2; return 2 ;;
  esac
  [[ "$n" =~ ^[1-9][0-9]*$ ]] || n=$(( $(sysctl -n hw.logicalcpu 2>/dev/null || getconf _NPROCESSORS_ONLN 2>/dev/null || echo 8) / share ))
  [ "$n" -ge 1 ] || n=1
  echo "$n"
}

# Returns once this shell holds a slot of the class, and sets HOOK_SLOT_WAITED to the seconds that took. While every
# slot of the class is busy it names the holders, once and then every 60 seconds. Without lockf or flock, or when a
# slot file cannot be locked, it says so in one line and returns without a slot. A shell under hook-slot.sh run
# (PARENTODO_HOOK_SLOT_HELD) takes none: its parent holds one, and waiting for a second could never end.
hook_slot_take() {
  local class="$1" who="$2" name="${3:-pre-push}" dir="${PARENTODO_HOOK_SLOT_DIR:-/tmp/parentodo-hook-slots}" tool="" n i status holders said="" began=$SECONDS
  HOOK_SLOT_WAITED=0
  n="$(hook_slot_count "$class")" || return 2
  [ -z "${PARENTODO_HOOK_SLOT_HELD:-}" ] || return 0
  if command -v lockf >/dev/null 2>&1; then tool=lockf; elif command -v flock >/dev/null 2>&1; then tool=flock; fi
  if [ -z "$tool" ]; then
    echo "$name: neither lockf nor flock is installed, so this run takes no check slot." >&2
    return 0
  fi
  while :; do
    holders=""
    for ((i = 0; i < n; i++)); do
      status=1
      if mkdir -p "$dir" 2>/dev/null && { : >>"$dir/$class-slot$i.lock"; } 2>/dev/null; then
        exec 8>>"$dir/$class-slot$i.lock"
        status=0
        # 75: lockf could not take the lock at once.
        if [ "$tool" = lockf ]; then lockf -s -t 0 8 || status=$?; else flock -n 8 || status=75; fi
      fi
      if [ "$status" -eq 0 ]; then
        printf '%s %s since %s\n' "$$" "$who" "$(date '+%Y-%m-%d %H:%M:%S')" >"$dir/$class-slot$i.holder" 2>/dev/null || true
        # Whole seconds: a slot that was free at once counts as no wait, whatever the clock tick.
        [ -z "$said" ] || HOOK_SLOT_WAITED=$((SECONDS - began))
        return 0
      fi
      exec 8>&-
      if [ "$status" -ne 75 ]; then
        echo "$name: the check slot $dir/$class-slot$i.lock cannot be locked ($tool said $status), so this run takes no check slot." >&2
        return 0
      fi
      holders+="${holders:+; }slot $i held by $(cat "$dir/$class-slot$i.holder" 2>/dev/null || echo "an unnamed run")"
    done
    if [ -z "$said" ] || [ $((SECONDS - said)) -ge 60 ]; then
      echo "$name: waiting for a $class check slot ($n of $n busy): $holders" >&2
      said=$SECONDS
    fi
    sleep 2
  done
}

hook_slot_release() { exec 8>&-; }
