#!/bin/bash
# Sourced by the emulator suites that listen on a fixed port offset. Two lanes on one Mac, or a lane's merge gate and
# release-verify, would otherwise bind the same ports, and firebase-tools fails the second run with "port taken".
# The lease is a kernel flock on one machine-wide file per offset, held on fd 196 of the calling shell. Bash children
# inherit that fd, but node closes it in the processes it spawns, so the Java emulators firebase-tools starts detached
# never hold it: a SIGKILL of firebase drops the flock while its emulators keep the ports. So a caller names its ports,
# and the lease is granted only when the flock is free and none of them is listening.
#
# The file sits in /tmp, not $TMPDIR: agent sessions get different TMPDIRs, and a lease they do not share serializes
# nothing. PARENTODO_EMULATOR_LEASE_DIR moves it for tests.

emulator_lease_path() { printf '%s/parentodo-emu-offset-%s.lock\n' "${PARENTODO_EMULATOR_LEASE_DIR:-/tmp}" "$1"; }
emulator_lease_record() { printf 'pid %s (%s, %s)\n' "$$" "$2" "$PWD" > "$(emulator_lease_path "$1")"; }

# emulator_lease_listener <port...>: prints "port <p> (pid <pid>, <command>)" for the first listening port, else nothing.
emulator_lease_listener() {
  local port pid
  for port in "$@"; do
    pid="$(lsof -nP -tiTCP:"$port" -sTCP:LISTEN 2>/dev/null | sed -n 1p)"
    if [ -n "$pid" ]; then
      printf 'port %s (pid %s, %s)\n' "$port" "$pid" "$(ps -o comm= -p "$pid" 2>/dev/null)"
      return
    fi
  done
}

# emulator_lease_take <offset> <label> [port...]: waits up to PARENTODO_EMULATOR_LEASE_WAIT_SECONDS (18000) for the
# offset's lease and then for the given ports to stop listening, printing who holds them every
# PARENTODO_EMULATOR_LEASE_POLL_SECONDS (15). Returns 2 when the wait runs out.
emulator_lease_take() {
  local offset="$1" label="$2" lock wait poll rc=0 began=$SECONDS next busy
  shift 2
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
  next=$((began + 1))
  while busy="$(emulator_lease_listener "$@")" && [ -n "$busy" ]; do
    if [ $((SECONDS - began)) -ge "$wait" ]; then
      exec 196>&-
      echo "[$label] gave up after ${wait}s waiting for the emulator lease $lock: an emulator a killed run left behind still listens on $busy. Stop it, or retry once it exits." >&2
      return 2
    fi
    if [ "$SECONDS" -ge "$next" ]; then
      echo "[$label] holding the emulator lease $lock, but $busy still listens; waited $((SECONDS - began))s of ${wait}s" >&2
      next=$((SECONDS + poll))
    fi
    sleep 1
  done
  emulator_lease_record "$offset" "$label"
}

# emulator_lease_try <offset> <label> [port...]: takes the offset's lease only if no run holds it and none of the ports
# listens, without waiting. Returns 1 otherwise. A caller that leases several offsets in turn (the rules suite) gives one back with emulator_lease_drop.
emulator_lease_try() {
  exec 196>>"$(emulator_lease_path "$1")" || return 1
  if ! perl -MFcntl=:flock -e 'open(my $f, ">&=", 196) or exit 2; flock($f, LOCK_EX | LOCK_NB) or exit 1' ||
    [ -n "$(emulator_lease_listener "${@:3}")" ]; then
    exec 196>&-
    return 1
  fi
  emulator_lease_record "$1" "$2"
}

emulator_lease_drop() { exec 196>&-; }
