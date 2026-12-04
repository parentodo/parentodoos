#!/bin/bash
# Sourced by the emulator suites that listen on a fixed port offset. Two lanes on one Mac, or a lane's merge gate and
# release-verify, would otherwise bind the same ports, and firebase-tools fails the second run with "port taken".
# The lease is a kernel flock on one machine-wide file per offset, held on fd 196 of the calling shell. Bash children
# inherit that fd, but node closes it in the processes it spawns, so the Java emulators firebase-tools starts detached
# never hold it: a SIGKILL of firebase drops the flock while its emulators keep the ports. Callers may pass their ports,
# so a listener left by such an emulator also blocks the lease.
#
# The file sits in /tmp, not $TMPDIR: agent sessions get different TMPDIRs, and a lease they do not share serializes
# nothing. PARENTODO_EMULATOR_LEASE_DIR moves it for tests.

emulator_lease_path() { printf '%s/parentodo-emu-offset-%s.lock\n' "${PARENTODO_EMULATOR_LEASE_DIR:-/tmp}" "$1"; }
emulator_lease_record() { printf 'pid %s (%s, %s)\n' "$$" "$2" "$PWD" > "$(emulator_lease_path "$1")"; }

# emulator_lease_listener [port...]: prints the first of the ports that listens and its process, or nothing. Without
# lsof no port can be checked, so it reports the first one as busy rather than free.
emulator_lease_listener() {
  local port pid
  [ "$#" -gt 0 ] || return 0
  if ! command -v lsof >/dev/null; then
    printf 'port %s (unchecked: lsof is not on PATH)\n' "$1"
    return
  fi
  for port in "$@"; do
    pid="$(lsof -nP -tiTCP:"$port" -sTCP:LISTEN 2>/dev/null | sed -n 1p)"
    if [ -n "$pid" ]; then
      printf 'port %s (pid %s, %s)\n' "$port" "$pid" "$(ps -o comm= -p "$pid" 2>/dev/null)"
      return
    fi
  done
}

# emulator_lease_take <offset> <label> [port...]: waits for the offset's lease and then for the given ports to stop
# listening, printing who holds them every PARENTODO_EMULATOR_LEASE_POLL_SECONDS (15). The two waits share one
# PARENTODO_EMULATOR_LEASE_WAIT_SECONDS (18000) budget. Returns 2 when it runs out, and at once when ports are given
# but lsof is not on PATH.
emulator_lease_take() {
  local offset="$1" label="$2" lock wait poll rc=0 began=$SECONDS next busy
  shift 2
  lock="$(emulator_lease_path "$offset")"
  if [ "$#" -gt 0 ] && ! command -v lsof >/dev/null; then
    echo "[$label] cannot take the emulator lease $lock: lsof is not on PATH, so its ports cannot be checked." >&2
    return 2
  fi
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
  next=$((began + 1))
  while busy="$(emulator_lease_listener "$@")" && [ -n "$busy" ]; do
    if [ $((SECONDS - began)) -ge "$wait" ]; then
      exec 196>&-
      echo "[$label] gave up after ${wait}s waiting for the emulator lease $lock: a process still listens on $busy. Stop it, or retry once it exits." >&2
      return 2
    fi
    if [ "$SECONDS" -ge "$next" ]; then
      echo "[$label] holding the emulator lease $lock, but $busy is still listening; waited $((SECONDS - began))s of ${wait}s" >&2
      next=$((SECONDS + poll))
    fi
    sleep 1
  done
}

# emulator_lease_try <offset> <label> [port...]: takes the offset's lease only if no run holds it and none of the ports
# listens, without waiting. Returns 1 otherwise. A caller that leases several offsets in turn (the rules suite) gives
# one back with emulator_lease_drop.
emulator_lease_try() {
  local offset="$1" label="$2"
  shift 2
  exec 196>>"$(emulator_lease_path "$offset")" || return 1
  if ! perl -MFcntl=:flock -e 'open(my $f, ">&=", 196) or exit 2; flock($f, LOCK_EX | LOCK_NB) or exit 1' ||
    [ -n "$(emulator_lease_listener "$@")" ]; then
    exec 196>&-
    return 1
  fi
  emulator_lease_record "$offset" "$label"
}

emulator_lease_drop() { exec 196>&-; }
