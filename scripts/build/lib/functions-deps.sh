# Sourced by verify/checks.d/50-functions-tests.sh, verify/preflight/checks-guards.sh, dev/emulator-lib.sh and
# .agents/skills/verify-onboarding/scripts/verify-onboarding.sh.
# A functions node_modules counts as installed only when npm finished an install into it and firebase-admin resolves
# from it. An empty folder passed a directory test, and the rules suite then died with MODULE_NOT_FOUND firebase-admin
# (its harness requires ../../functions/node_modules/firebase-admin). npm writes node_modules/.package-lock.json only
# after it has placed every package, and npm ci empties node_modules before it starts, so an interrupted npm ci leaves
# none (npm 11 arborist reify.js and commands/ci.js).
functions_deps_installed() {
  [ -f "$1/.package-lock.json" ] && [ -f "$1/firebase-admin/package.json" ]
}

# True when the install's node_modules/.package-lock.json lists every package of the package-lock.json at the same
# version, and no other (an optional package npm skipped on this platform may be missing).
functions_deps_match_lock() {
  node -e '
    const fs = require("fs");
    const read = (f) => JSON.parse(fs.readFileSync(f, "utf8")).packages || {};
    const [have, want] = [read(process.argv[1]), read(process.argv[2])];
    const wrong = Object.entries(want).some(([k, v]) => k !== "" && (have[k] ? have[k].version !== v.version : !v.optional))
      || Object.keys(have).some((k) => k !== "" && !(k in want));
    process.exit(wrong ? 1 : 0);' "$1/.package-lock.json" "$2" 2>/dev/null
}

# True when an installed node_modules was installed for another package-lock.json: npm's record of it lists other
# versions. Without a package-lock.json nothing is compared.
functions_deps_stale() {
  functions_deps_installed "$1" && [ -f "$2" ] && ! functions_deps_match_lock "$1" "$2"
}

# One install at a time per cache. The lock is a directory <lock> whose file "owner" holds "<pid> <start>" (proc_start).
# It is made whole in a temp directory and renamed into place, which fails while a lock exists, so no one sees a lock
# without its owner. The caller ends the turn with functions_install_turn_end, also from its own EXIT trap; this file
# sets no EXIT trap, because a trap set here replaced the caller's (#189). functions_install_turn_end does nothing when
# this run does not hold the turn. A holder that died (SIGKILL skips every EXIT trap), or whose pid a new process took,
# is taken over: the first waiter to make <lock>.reap.<owner> checks that the lock still names that owner, which no one
# else can change while the holder is dead, renames it to a unique grave and deletes it. Nothing is ever moved back. A
# live holder is waited for with no time limit: npm ci ends or fails by itself, and the wait ends with it.
# A lock that cannot be made (the cache folder is not writable, a read-only volume, a full disk) is an error at once,
# not a wait, and every retry sleeps (a retry with no sleep spun for 3 h 20 min once). Only the pass right after a
# finished takeover retries at once.
# Known limit: a waiter killed with SIGKILL inside a takeover (between its reap mkdir and rmdir, about 100 ms) leaves
# <lock>.reap.<owner>, and the dead lock then stays; the wait message names both paths to delete. INT, TERM and HUP
# there remove the reap folder first.
functions_holder_alive() {
  local pid="${1%% *}" start=""
  [ "$pid" = "$1" ] || start="${1#* }"
  kill -0 "$pid" 2>/dev/null && proc_same_start "$pid" "$start"
}

# The owner of <lock>: its owner file, or for a lock from 2e8c8d06..95c8d351 (a symlink to "<pid>[ <start>]") the link.
_functions_lock_owner() { cat "$1/owner" 2>/dev/null || readlink "$1" 2>/dev/null; }

# rename(2) of $1 to $2. Exit 0 when done, 3 when $2 exists (a lock is held), 4 when a path is gone, 1 otherwise.
_functions_rename() {
  node -e '
    try { require("fs").renameSync(process.argv[1], process.argv[2]); }
    catch (e) {
      process.exit(["EEXIST", "ENOTEMPTY", "ENOTDIR"].includes(e.code) ? 3 : e.code === "ENOENT" ? 4 : (console.error(e.message), 1));
    }' "$1" "$2"
}

_functions_lock_error() {
  echo "FUNCTIONS: cannot $1, so no install lock can be taken. Fix: let this user write to $(dirname "$2") (ls -ld $(dirname "$2"); a read-only or full build volume fails the same way), then run again." >&2
  return 1
}

functions_install_turn() {
  local lock="$1" me owner reap said="" pause rc tmp="$1.new.$$"
  command -v proc_start >/dev/null 2>&1 || source "${BASH_SOURCE[0]%/*}/proc-start.sh"
  me="$$ $(proc_start $$)"
  while :; do
    # Every pass, not once: the cache folder can be deleted while a run waits (a test's cleanup did).
    mkdir -p "$(dirname "$lock")" || { _functions_lock_error "create $(dirname "$lock")" "$lock"; return 1; }
    rm -rf "$tmp"
    { mkdir "$tmp" && printf '%s\n' "$me" >"$tmp/owner"; } || { _functions_lock_error "create $tmp" "$lock"; return 1; }
    rc=0; _functions_rename "$tmp" "$lock" || rc=$?
    [ "$rc" -ne 0 ] || break
    rm -rf "$tmp"
    case "$rc" in
      3) ;;
      4) sleep 0.1; continue ;;
      *) _functions_lock_error "rename $tmp to $lock" "$lock"; return 1 ;;
    esac
    pause=1
    if ! owner="$(_functions_lock_owner "$lock")"; then
      # The lock went away since the rename (its holder ended), or its owner cannot be read.
      if [ -e "$lock" ] || [ -L "$lock" ]; then
        [ -n "$said" ] || echo "FUNCTIONS: cannot read the owner of $lock. If this wait does not end, delete $lock." >&2
        said=1
      else
        pause=0.1
      fi
    elif ! functions_holder_alive "$owner"; then
      # Test-only: a waiter that has read a dead owner marks <gate>.at.<pid> and waits while <gate> exists, so a test
      # can let other waiters take over (and take a new lock) before this one goes on. Production can reach it through
      # an exported variable, so it says so and fails after FUNCTIONS_LOCK_TEST_GATE_SECONDS (600 by default, at most 600)
      # instead of waiting forever.
      if [ -n "${FUNCTIONS_LOCK_TEST_GATE:-}" ]; then
        # Read once; only a whole number of seconds from 0 to 600. A value test(1) cannot compare (abc, 1.5, 1e9, an
        # overflow) never tripped the limit, and a huge one waited for decades.
        local gate_limit="${FUNCTIONS_LOCK_TEST_GATE_SECONDS:-600}" gate_start="$SECONDS" gate_note
        case "$gate_limit" in
          *[!0-9]* | ????*) gate_limit="" ;;
          *) gate_limit=$((10#$gate_limit)); [ "$gate_limit" -le 600 ] || gate_limit="" ;;
        esac
        if [ -z "$gate_limit" ]; then
          echo "FUNCTIONS: FUNCTIONS_LOCK_TEST_GATE_SECONDS='${FUNCTIONS_LOCK_TEST_GATE_SECONDS}' is not a whole number of seconds from 0 to 600, so the test-only gate cannot be bounded. Fix: unset FUNCTIONS_LOCK_TEST_GATE and FUNCTIONS_LOCK_TEST_GATE_SECONDS (they are only for scripts/build/lib/functions-deps.test.js), then run again." >&2
          return 1
        fi
        # fd 3 reaches the terminal under run-checks.sh, which holds stderr until the check ends.
        gate_note="FUNCTIONS: FUNCTIONS_LOCK_TEST_GATE=$FUNCTIONS_LOCK_TEST_GATE is set (a test-only hook): waiting up to $gate_limit s while that path exists."
        { printf '%s\n' "$gate_note" >&3; } 2>/dev/null || printf '%s\n' "$gate_note" >&2
        : >"$FUNCTIONS_LOCK_TEST_GATE.at.$$"
        while [ -e "$FUNCTIONS_LOCK_TEST_GATE" ]; do
          if [ $((SECONDS - gate_start)) -ge "$gate_limit" ]; then
            echo "FUNCTIONS: FUNCTIONS_LOCK_TEST_GATE=$FUNCTIONS_LOCK_TEST_GATE still exists after $gate_limit s, and nothing released it. Fix: unset FUNCTIONS_LOCK_TEST_GATE (it is only for scripts/build/lib/functions-deps.test.js), then run again." >&2
            return 1
          fi
          sleep 0.05
        done
      fi
      reap="$lock.reap.$(printf '%s' "$owner" | tr -c 'A-Za-z0-9' _)"
      if mkdir "$reap" 2>/dev/null; then
        trap 'rmdir "'"$reap"'" 2>/dev/null; exit 130' INT TERM HUP
        pause=0
        if [ "$(_functions_lock_owner "$lock")" = "$owner" ]; then
          # A grave left by an earlier run with this pid (killed before its rm -rf) would make the rename fail forever.
          rm -rf "$lock.grave.$$"
          if _functions_rename "$lock" "$lock.grave.$$" 2>/dev/null; then rm -rf "$lock.grave.$$"; else pause=0.1; fi
        fi
        rmdir "$reap"
        trap - INT TERM HUP
        [ "$pause" != 0 ] || continue
      elif [ -d "$reap" ]; then
        [ -n "$said" ] || echo "FUNCTIONS: another run takes over $lock from '${owner}', which is dead. If this wait does not end, a run was killed during the takeover: delete $lock and $lock.reap.*." >&2
        said=1
      else
        pause=0.1
      fi
    else
      [ -n "$said" ] || echo "FUNCTIONS: waiting for '${owner}', which holds $lock to install the functions dependencies for this package-lock.json." >&2
      said=1
    fi
    sleep "$pause"
  done
  FUNCTIONS_INSTALL_TURN="$me"
}

# Removes the lock only while this run holds it.
functions_install_turn_end() {
  [ -n "${FUNCTIONS_INSTALL_TURN:-}" ] && [ "$(cat "$1/owner" 2>/dev/null)" = "$FUNCTIONS_INSTALL_TURN" ] || return 0
  rm -rf "$1.grave.$$"
  _functions_rename "$1" "$1.grave.$$" 2>/dev/null && rm -rf "$1.grave.$$"
}

FUNCTIONS_DEPS_FIX="rm -rf functions/node_modules, then run scripts/verify/checks.d/50-functions-tests.sh --link (it links the copy installed once per package-lock.json on the build volume; a folder that npm ci made in functions/ goes stale at the next lock change)"
FUNCTIONS_DEPS_STALE="functions/node_modules was installed for another package-lock.json (its node_modules/.package-lock.json lists other package versions than functions/package-lock.json), so the functions tests and the rules suite would run on old dependencies. Run: $FUNCTIONS_DEPS_FIX"
FUNCTIONS_DEPS_MISSING="functions/node_modules missing or incomplete: no finished npm install with firebase-admin (node_modules/.package-lock.json and node_modules/firebase-admin), so the functions tests and the rules suite cannot run. Run: $FUNCTIONS_DEPS_FIX"
FUNCTIONS_DEPS_OK="functions/node_modules is installed (npm finished, firebase-admin resolves)"
