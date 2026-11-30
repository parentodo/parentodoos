#!/bin/bash
# Sourced. The one lock of dev/build on this Mac. A merge gate (kind gate) and every git push (kind push) hold it, so no
# push runs beside a gate, and one push runs at a time. A landing command takes the same lock with kind land.
# It is a kernel flock on one machine-wide file, held on fd 195 of the taker. The processes the taker starts inherit
# that fd, so the lock lasts while any of them lives (a git push that outlives the tool call that started it), and the
# kernel drops it when the last one exits, after a normal exit, a failure or a SIGKILL alike.
# The text of the file is the holder record: pid, kind, label, cwd and start time (since) of the taker. The record
# outlives its holder, so only the flock says whether the lock is held; lock_holder asks the flock first.
#
# The file sits in /tmp, not $TMPDIR: agent sessions get different TMPDIRs, and a lock they do not share serializes
# nothing. PARENTODO_DEV_LOCK_PATH names the lock a test takes; every test that starts a taker sets a path of its own,
# because a merge gate holds the lock of this Mac while it runs the script tests.

# A gate session (scripts/build/gate-hold.sh) holds this lock from the first gate run of a landing until the landing is
# done, across a failed run and its rerun. The runs and the landing push of that session are not children of the session
# holder, so they cannot inherit its lock. They take the member lock instead, a second file beside the first, and
# pre-push accepts a held member lock only while the session holds the main one. Everything outside the session waits
# for the main lock as before. _lock_member (the session label, set by lock_join_session or lock_adopt_member) makes
# the functions below work on the member lock.
unset _lock_member
DEV_LOCK_OF_THIS_MAC="/tmp/parentodo-dev-build.lock"
lock_path() { printf '%s%s\n' "${PARENTODO_DEV_LOCK_PATH:-$DEV_LOCK_OF_THIS_MAC}" "${_lock_member:+.session}"; }
# lock_checked: one line per lock a check asks. A check refuses when the holder of any of them refuses.
lock_checked() {
  printf '%s\n' "$DEV_LOCK_OF_THIS_MAC"
  [ -z "${PARENTODO_DEV_LOCK_PATH:-}" ] || [ "$PARENTODO_DEV_LOCK_PATH" = "$DEV_LOCK_OF_THIS_MAC" ] || printf '%s\n' "$PARENTODO_DEV_LOCK_PATH"
}

# lock_session <label>: true while a gate session with this label holds the main lock and its holder process lives.
# The record alone is no proof: it outlives a holder that crashed.
lock_session() {
  local record pid
  record="$(_lock_member='' lock_holder)" || return 1
  pid="$(sed -n 's/^pid=//p' <<<"$record")"
  grep -qx 'kind=gate-session' <<<"$record" && grep -qxF "label=$1" <<<"$record" && kill -0 "$pid" 2>/dev/null
}

# lock_worktree: the top folder of the git worktree this command runs in, with symlinks resolved; fails outside one.
# It is the worktree of the folder the command stands in: GIT_DIR and GIT_WORK_TREE would name any worktree from anywhere.
lock_worktree() {
  local top
  top="$(env -u GIT_DIR -u GIT_WORK_TREE -u GIT_COMMON_DIR git rev-parse --show-toplevel 2>/dev/null)" && [ -n "$top" ] && (cd "$top" && pwd -P)
}

# lock_session_here <label> <fix>: true when this command runs in the worktree that started the session which holds the
# lock (the cwd of its record). The label is no secret: the record and every waiter print it. So without this a lane
# that reuses the label from its own worktree pushes and runs a gate inside the landing's session. It stops that
# mistake, not a lane that changes into the land worktree.
lock_session_here() {
  local home here
  home="$(_lock_member='' lock_holder | sed -n 's/^cwd=//p')" || home=""
  here="$(lock_worktree)" || here=""
  [ -n "$here" ] && [ "$here" = "$home" ] && return 0
  echo "dev-build-lock: the gate session '$1' belongs to the worktree $home, and this command runs in ${here:-no git worktree}. Only the landing in that worktree is part of the session. Fix: $2" >&2
  return 1
}

# lock_join_session <label>: the caller becomes a member of that gate session (push-std.sh --session and
# run-merge-gate.sh --session pass the label), or gets 2 when no such session holds the lock or the caller runs in
# another worktree than the session's. Without a label it does nothing.
lock_join_session() {
  local label="${1:-}"
  [ -n "$label" ] || return 0
  if ! lock_session "$label"; then
    echo "dev-build-lock: no gate session '$label' holds $(lock_path). Fix: run it without --session, or start the session first: scripts/build/gate-hold.sh start $label (scripts/build/gate-hold.sh status shows who holds the lock)." >&2
    return 2
  fi
  lock_session_here "$label" "run it without --session; it then waits for the lock like any other push or gate." || return 2
  _lock_member="$label"
}

# lock_take <kind> <label>: waits up to PARENTODO_DEV_LOCK_WAIT_SECONDS (28800: several train gates in a row)
# for the lock, printing who holds it every PARENTODO_DEV_LOCK_POLL_SECONDS (15). Returns 2 when the wait runs out.
# It refuses a kind, a label or a folder that holds a line break before it opens the lock: the record has one field a
# line, and the readers of lead= and kind= trust that the taker wrote each line as one field.
# A flock is on a file, not on its path. When the path was removed or replaced while this taker waited, the flock it
# then gets is on a file that the next taker never opens, so it lets go and takes the file the path names now.
# That covers a taker that already waits. It cannot cover a new taker after the file of a live holder was removed: the
# new file is free, and nothing in it tells of the old one. So nobody removes the file (the Bash guard refuses it).
lock_take() {
  local kind="$1" label="$2" lock wait poll rc began
  case "$kind$label$PWD" in *$'\n'*)
    echo "dev-build-lock: the kind, the label or the folder of this taker holds a line break, and the holder record has one field a line, so what follows the break would read as a field of its own (lead=, kind=). Fix: run it from a folder and with arguments that hold no line break." >&2
    return 2 ;;
  esac
  lock="$(lock_path)"
  wait="${PARENTODO_DEV_LOCK_WAIT_SECONDS:-28800}"
  poll="${PARENTODO_DEV_LOCK_POLL_SECONDS:-15}" # bound-ok: report interval while waiting, limits no work
  began="$(date +%s)"
  while :; do
    exec 195>>"$lock" || { echo "dev-build-lock: '$label' cannot open $lock" >&2; return 2; }
    rc=0
    _lock_wait "$lock" "$label" "$wait" "$poll" "$began" || rc=$?
    [ "$rc" -eq 3 ] || break
    exec 195>&-
  done
  if [ "$rc" -ne 0 ]; then
    exec 195>&-
    return 2
  fi
  # A member that waited for its turn while the session ended must not run: the main lock is free for everybody now.
  if [ -n "${_lock_member:-}" ] && ! lock_session "$_lock_member"; then
    exec 195>&-
    echo "dev-build-lock: '$label' got its turn in the gate session '$_lock_member', but that session has ended. Fix: run it again without --session; it then waits for the lock like any other push or gate." >&2
    return 2
  fi
  printf 'pid=%s\nkind=%s\nlabel=%s\ncwd=%s\nsince=%s\n' "$$" "$kind" "$label" "$PWD" "$(date +%s)" > "$lock"
}

# Waits for the flock on fd 195. Exit 0: held, and the path still names that file. 1: the wait ran out. 3: held, but the
# path names another file or none; the caller closes fd 195, which frees it, and opens the path again.
_lock_wait() {
  perl -MFcntl=:flock -e '
    my ($lock, $label, $wait, $poll, $began) = @ARGV;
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
    my $next = time + 1;
    until (flock($f, LOCK_EX | LOCK_NB)) {
      if (time - $began >= $wait) {
        printf STDERR "dev-build-lock: \x27%s\x27 gave up after %ds: %s is still held by %s. Fix: run it again once that holder has ended.\n", $label, $wait, $lock, holder();
        exit 1;
      }
      if (time >= $next) {
        printf STDERR "dev-build-lock: \x27%s\x27 waits for %s, held by %s; waited %ds of %ds\n", $label, $lock, holder(), time - $began, $wait;
        $next = time + $poll;
      }
      select(undef, undef, undef, 0.1);
    }
    my @fd = stat($f); my @file = stat($lock);
    exit 3 unless @fd && @file && $fd[0] == $file[0] && $fd[1] == $file[1];' "$@"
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

# lock_adopt_member: true when this process holds the main lock, or holds, by an inherited fd, the member lock of the
# gate session that holds the main lock now; the functions then work on that member lock.
lock_adopt_member() {
  local record label
  ! lock_mine || return 0
  record="$(_lock_member='' lock_holder)" || return 1
  grep -qx 'kind=gate-session' <<<"$record" || return 1
  label="$(sed -n 's/^label=//p' <<<"$record")"
  _lock_member="$label" lock_mine && lock_session "$label" || return 1
  lock_session_here "$label" "run it in that worktree." || return 1
  _lock_member="$label"
}

# lock_holder: prints the holder record and returns 0 while the lock is held, returns 1 when it is free, 2 when the
# answer is unknown. The probe is a shared lock, so two probes at once never read each other as a holder.
# lock_holder_at <lock file>: the same for the lock file it names.
lock_holder() { lock_holder_at "$(lock_path)"; }
lock_holder_at() {
  local lock="$1"
  [ -e "$lock" ] || return 1
  perl -MFcntl=:flock -e '
    open(my $f, "<", $ARGV[0]) or exit 2;
    exit 1 if flock($f, LOCK_SH | LOCK_NB);
    local $/; print scalar <$f>;' "$lock"
}

# git_programs_moved: true when GIT_EXEC_PATH names another folder than the one git keeps its own programs in, and
# prints that folder. git takes git-receive-pack from the named folder and puts the folder first in the PATH of what it
# starts, a hook too, so git is asked without it.
git_programs_moved() {
  local own
  [ -n "${GIT_EXEC_PATH:-}" ] || return 1
  own="$(PATH="${PATH#"$GIT_EXEC_PATH":}"; unset GIT_EXEC_PATH; git --exec-path 2>/dev/null)" || own=""
  printf '%s\n' "${own:-a folder git does not name}"
  ! { [ -n "$own" ] && [ "$(cd "$GIT_EXEC_PATH" 2>/dev/null && pwd -P)" = "$(cd "$own" 2>/dev/null && pwd -P)" ]; }
}

# lock_drop: this process stops holding the lock. Its parent and the other processes that inherited it keep it.
lock_drop() { exec 195>&-; }
