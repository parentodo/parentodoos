#!/bin/bash
# The check slots of pre-push: at most N pushes on this machine run their checks at once, so that the test runs of
# several lanes do not starve each other. N is PARENTODO_HOOK_SLOTS, or a quarter of the logical cpus and at least 1.
# A commit takes no slot: its hook runs no test. Source this file, then call hook_slot_take "<worktree> <ref>".
# A slot is a kernel lock on ${PARENTODO_HOOK_SLOT_DIR:-/tmp/parentodo-hook-slots}/slot<i>.lock, held on descriptor 8
# of the calling shell until that shell ends, also when it is killed. Close 8 for what the shell starts ("8>&-"), or
# a process that outlives it keeps the slot. slot<i>.holder says who holds it; only the waiting line reads that file.

hook_slot_count() {
  local n="${PARENTODO_HOOK_SLOTS:-}"
  [[ "$n" =~ ^[1-9][0-9]*$ ]] || n=$(( $(sysctl -n hw.logicalcpu 2>/dev/null || getconf _NPROCESSORS_ONLN 2>/dev/null || echo 4) / 4 ))
  [ "$n" -ge 1 ] || n=1
  echo "$n"
}

# Returns once this shell holds a slot, and sets HOOK_SLOT_WAITED to the seconds that took. While every slot is busy it
# names the holders, once and then every 60 seconds. Without lockf or flock, or when a slot file cannot be locked, it
# says so in one line and returns without a slot: the push then runs its checks as it did before the slots.
hook_slot_take() {
  local who="$1" dir="${PARENTODO_HOOK_SLOT_DIR:-/tmp/parentodo-hook-slots}" tool="" n i status holders said="" began=$SECONDS
  HOOK_SLOT_WAITED=0
  if command -v lockf >/dev/null 2>&1; then tool=lockf; elif command -v flock >/dev/null 2>&1; then tool=flock; fi
  if [ -z "$tool" ]; then
    echo "pre-push: neither lockf nor flock is installed, so this push runs its checks without a check slot." >&2
    return 0
  fi
  n="$(hook_slot_count)"
  while :; do
    holders=""
    for ((i = 0; i < n; i++)); do
      status=1
      if mkdir -p "$dir" 2>/dev/null && { : >>"$dir/slot$i.lock"; } 2>/dev/null; then
        exec 8>>"$dir/slot$i.lock"
        status=0
        # 75: lockf could not take the lock at once.
        if [ "$tool" = lockf ]; then lockf -s -t 0 8 || status=$?; else flock -n 8 || status=75; fi
      fi
      if [ "$status" -eq 0 ]; then
        printf '%s %s since %s\n' "$$" "$who" "$(date '+%Y-%m-%d %H:%M:%S')" >"$dir/slot$i.holder" 2>/dev/null || true
        # Whole seconds: a slot that was free at once counts as no wait, whatever the clock tick.
        [ -z "$said" ] || HOOK_SLOT_WAITED=$((SECONDS - began))
        return 0
      fi
      exec 8>&-
      if [ "$status" -ne 75 ]; then
        echo "pre-push: the check slot $dir/slot$i.lock cannot be locked ($tool said $status), so this push runs its checks without a check slot." >&2
        return 0
      fi
      holders+="${holders:+; }slot $i held by $(cat "$dir/slot$i.holder" 2>/dev/null || echo "an unnamed push")"
    done
    if [ -z "$said" ] || [ $((SECONDS - said)) -ge 60 ]; then
      echo "pre-push: waiting for a check slot ($n of $n busy): $holders" >&2
      said=$SECONDS
    fi
    sleep 2
  done
}
