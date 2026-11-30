#!/usr/bin/perl
# The holder of a gate session: scripts/build/gate-hold.sh start becomes this process, which holds the dev/build lock on
# the fd 195 it inherited until it exits. It is a file of its own so that ps shows one short command line
#   perl <worktree>/scripts/build/lib/gate-hold-holder.pl <label>
# which the agent command guard matches kill patterns against (checkHolderKill in scripts/verify/agent-command-lock-rules.js).
#   USR1, USR2        gate-hold.sh done, abandon: release
#   TERM, HUP, INT    a stop from outside (a stopped background task, an ended session): release only when no gate run
#                     or push of the session runs. Released under a running one, the lock would be free for every push
#                     while that run still goes. SIGKILL cannot be caught: it frees the lock at once.
use strict;
use warnings;
use Fcntl qw(:flock);

$| = 1;
my $label = shift // die "gate-hold-holder: started without a label; run scripts/build/gate-hold.sh start <label>\n";
my $member = $ENV{GATE_HOLD_MEMBER_LOCK} // die "gate-hold-holder: started without GATE_HOLD_MEMBER_LOCK; run scripts/build/gate-hold.sh start <label>\n";

# The reader of this output can be gone (the session that started the holder ended); a print must not end the holder.
$SIG{PIPE} = "IGNORE";
# Closed here, so that perl does not turn a failed flush at exit into exit 1.
sub release { print "gate-hold: session '$label' released: $_[0]\n"; close(STDOUT); exit 0 }
$SIG{USR1} = sub { release("done") };
$SIG{USR2} = sub { release("abandoned") };
for my $name (qw(TERM HUP INT)) {
  $SIG{$name} = sub {
    # Taken, not only looked at, and kept until the exit: a member that starts now waits, then finds the session ended.
    my $run;
    release("stopped by SIG$name") if open($run, ">>", $member) and flock($run, LOCK_EX | LOCK_NB);
    print "gate-hold: session '$label' got SIG$name: member running, not releasing. A gate run or a push of the session still runs; stop it or wait for it, then end the session with scripts/build/gate-hold.sh done $label (or abandon $label).\n";
  };
}
sleep while 1;
