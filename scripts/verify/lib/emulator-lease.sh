#!/bin/bash
# Sourced by the emulator suites that listen on a fixed port offset. Two lanes on one Mac, or a lane's merge gate and
# release-verify, would otherwise bind the same ports, and firebase-tools fails the second run with "port taken".
# The lease is a kernel flock on one machine-wide file per offset, held on fd 196 of the calling shell. firebase and its
# emulators inherit that fd, so the lease lasts while any process this run started can still hold the ports, and the
# kernel drops it when the last of them exits, after a normal exit, a failure or a SIGKILL alike.
#
# The file sits in /tmp, not $TMPDIR: agent sessions get different TMPDIRs, and a lease they do not share serializes
# nothing. PARENTODO_EMULATOR_LEASE_DIR moves it for tests.

emulator_lease_path() { printf '%s/parentodo-emu-offset-%s.lock\n' "${PARENTODO_EMULATOR_LEASE_DIR:-/tmp}" "$1"; }
emulator_lease_record() { printf 'pid %s (%s, %s)\n' "$$" "$2" "$PWD" > "$(emulator_lease_path "$1")"; }

# emulator_lease_take <offset> <label>: waits up to PARENTODO_EMULATOR_LEASE_WAIT_SECONDS (18000) for the offset's lease,
# printing who holds it every PARENTODO_EMULATOR_LEASE_POLL_SECONDS (15). Returns 2 when the wait runs out.
emulator_lease_take() {
  local offset="$1" label="$2" lock wait poll rc=0
  lock="$(emulator_lease_path "$offset")"
  wait="${PARENTODO_EMULATOR_LEASE_WAIT_SECONDS:-18000}"
  poll="${PARENTODO_EMULATOR_LEASE_POLL_SECONDS:-15}" # bound-ok: report interval while waiting, limits no work
  exec 196>>"$lock" || { echo "[$label] cannot open the emulator lease $lock" >&2; return 2; }
  perl -MFcntl=:flock -e '
    my ($lock, $label, $wait, $poll) = @ARGV;
    open(my $f, ">&=", 196) or exit 2;
    # The first report waits a second, past the moment a new holder takes the lock but has not yet written its record.
    my $began = time; my $next = $began + 1;
    until (flock($f, LOCK_EX | LOCK_NB)) {
      exit 1 if time - $began >= $wait;
      if (time >= $next) {
        my $holder = do { local @ARGV = ($lock); local $/; <> } // "";
        chomp $holder;
        my ($pid) = $holder =~ /^pid (\d+)/;
        $holder = "an unrecorded run" if $holder eq "";
        $holder .= ", which has exited; emulators it started still hold the lease" if $pid && !kill(0, $pid);
        printf STDERR "[%s] waiting for the emulator lease %s, held by %s; waited %ds of %ds\n",
          $label, $lock, $holder, time - $began, $wait;
        $next = time + $poll;
      }
      select(undef, undef, undef, 0.1);
    }' "$lock" "$label" "$wait" "$poll" || rc=$?
  if [ "$rc" -ne 0 ]; then
    exec 196>&-
    [ "$rc" -eq 1 ] && echo "[$label] gave up after ${wait}s waiting for the emulator lease $lock: another run on this Mac still uses port offset $offset ($(cat "$lock" 2>/dev/null || true)). Retry once it ends, or set PARENTODO_EMULATOR_LEASE_WAIT_SECONDS." >&2
    return 2
  fi
  emulator_lease_record "$offset" "$label"
}

# emulator_lease_try <offset> <label>: takes the offset's lease only if no run holds it, without waiting. Returns 1 when
# a run holds it. A caller that leases several offsets in turn (the rules suite) gives one back with emulator_lease_drop.
emulator_lease_try() {
  exec 196>>"$(emulator_lease_path "$1")" || return 1
  if ! perl -MFcntl=:flock -e 'open(my $f, ">&=", 196) or exit 2; flock($f, LOCK_EX | LOCK_NB) or exit 1'; then
    exec 196>&-
    return 1
  fi
  emulator_lease_record "$1" "$2"
}

emulator_lease_drop() { exec 196>&-; }
