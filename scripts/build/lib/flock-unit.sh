#!/bin/bash
# Sourced. The one lock of dev/build on this Mac. A merge gate (kind gate) and every git push (kind push) hold it, so no
# push runs beside a gate, and one push runs at a time. A landing command takes the same lock with kind land.
# It is a kernel flock on one machine-wide file, held on fd 195 of the taker. The processes the taker starts inherit
# that fd, so the lock lasts while any of them lives (a git push that outlives the tool call that started it), and the
# kernel drops it when the last one exits, after a normal exit, a failure or a SIGKILL alike.
# The text of the file is the holder record: pid, kind, label and cwd of the taker. The record outlives its holder, so
# only the flock says whether the lock is held; lock_holder asks the flock first.
#
# The file sits in /tmp, not $TMPDIR: agent sessions get different TMPDIRs, and a lock they do not share serializes
# nothing. PARENTODO_DEV_LOCK_PATH moves it for tests; every test that starts a taker sets a path of its own, because a
# merge gate holds the real lock while it runs the script tests.

lock_path() { printf '%s\n' "${PARENTODO_DEV_LOCK_PATH:-/tmp/parentodo-dev-build.lock}"; }

# lock_take <kind> <label>: waits up to PARENTODO_DEV_LOCK_WAIT_SECONDS (28800: several train gates in a row)
# for the lock, printing who holds it every PARENTODO_DEV_LOCK_POLL_SECONDS (15). Returns 2 when the wait runs out.
lock_take() {
  local kind="$1" label="$2" lock wait poll rc=0
  lock="$(lock_path)"
  wait="${PARENTODO_DEV_LOCK_WAIT_SECONDS:-28800}"
  poll="${PARENTODO_DEV_LOCK_POLL_SECONDS:-15}" # bound-ok: report interval while waiting, limits no work
  exec 195>>"$lock" || { echo "dev-build-lock: '$label' cannot open $lock" >&2; return 2; }
  perl -MFcntl=:flock -e '
    my ($lock, $label, $wait, $poll) = @ARGV;
    open(my $f, ">&=", 195) or exit 2;
    sub holder {
      my $text = do { local @ARGV = ($lock); local $/; <> } // "";
      my %r = $text =~ /^(\w+)=(.*)$/mg;
      return "an unrecorded holder" unless $r{pid};
      my $who = "pid $r{pid} (kind $r{kind}, label $r{label}, cwd $r{cwd})";
      $who .= ", which has exited; a process it started still holds the lock" unless kill(0, $r{pid});
      return $who;
    }
    # The first report waits a second, past the moment a new holder has the lock but has not yet written its record.
    my $began = time; my $next = $began + 1;
    until (flock($f, LOCK_EX | LOCK_NB)) {
      if (time - $began >= $wait) {
        printf STDERR "dev-build-lock: \x27%s\x27 gave up after %ds: %s is still held by %s. Retry once it ends, or set PARENTODO_DEV_LOCK_WAIT_SECONDS.\n", $label, $wait, $lock, holder();
        exit 1;
      }
      if (time >= $next) {
        printf STDERR "dev-build-lock: \x27%s\x27 waits for %s, held by %s; waited %ds of %ds\n", $label, $lock, holder(), time - $began, $wait;
        $next = time + $poll;
      }
      select(undef, undef, undef, 0.1);
    }' "$lock" "$label" "$wait" "$poll" || rc=$?
  if [ "$rc" -ne 0 ]; then
    exec 195>&-
    return 2
  fi
  printf 'pid=%s\nkind=%s\nlabel=%s\ncwd=%s\n' "$$" "$kind" "$label" "$PWD" > "$lock"
}

# lock_mine: true when this process inherited the held lock, which is how pre-push knows push-std.sh or a gate started
# the push. The order matters. A fresh open must fail to take the lock first: flock on the inherited fd alone also
# succeeds when nobody holds the lock (it then takes it), and that would pass a bare "exec 195>>file; git push".
# Then the inherited fd must take it without waiting (it shares the holder's open file, so this changes nothing), and
# it must be the lock file itself, not a lock on some other file.
lock_mine() {
  perl -MFcntl=:flock -e '
    open(my $mine, ">>&=", 195) or exit 1;
    my @fd = stat($mine); my @file = stat($ARGV[0]);
    exit 1 unless @fd && @file && $fd[0] == $file[0] && $fd[1] == $file[1];
    open(my $fresh, "<", $ARGV[0]) or exit 1;
    exit 1 if flock($fresh, LOCK_SH | LOCK_NB);
    close($fresh);
    exit(flock($mine, LOCK_EX | LOCK_NB) ? 0 : 1);' "$(lock_path)" 2>/dev/null
}

# lock_holder: prints the holder record and returns 0 while the lock is held, returns 1 when it is free, 2 when the
# answer is unknown. The probe is a shared lock, so two probes at once never read each other as a holder.
lock_holder() {
  local lock
  lock="$(lock_path)"
  [ -e "$lock" ] || return 1
  perl -MFcntl=:flock -e '
    open(my $f, "<", $ARGV[0]) or exit 2;
    exit 1 if flock($f, LOCK_SH | LOCK_NB);
    local $/; print scalar <$f>;' "$lock"
}

# lock_drop: this process stops holding the lock. Its parent and the other processes that inherited it keep it.
lock_drop() { exec 195>&-; }
