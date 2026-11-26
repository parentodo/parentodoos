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

# One install at a time per cache: a symlink named <lock> whose target is "<pid> <start>" of the holder is made
# atomically. A holder that died (SIGKILL skips its EXIT trap) leaves it behind; so does a holder whose pid a new
# process took, which the start time tells apart. Such a lock is renamed away, which only one waiter can do, and a
# live lock a rename took by mistake goes back. A live holder is waited for with no time limit: npm ci ends or fails
# by itself, and the wait ends with it. The caller removes the lock; EXIT removes it too, only while this run holds it.
functions_holder_alive() {
  local pid="${1%% *}" start="" now
  [ "$pid" = "$1" ] || start="${1#* }"
  kill -0 "$pid" 2>/dev/null || return 1
  [ -n "$start" ] || return 0
  now="$(LC_ALL=C TZ=UTC0 ps -o lstart= -p "$pid" 2>/dev/null | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')"
  [ -z "$now" ] || [ "$now" = "$start" ]
}

functions_install_turn() {
  local lock="$1" me holder said="" moved="$1.dead.$$"
  me="$$ $(LC_ALL=C TZ=UTC0 ps -o lstart= -p $$ 2>/dev/null | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')"
  mkdir -p "$(dirname "$lock")"
  until ln -s "$me" "$lock" 2>/dev/null; do
    holder="$(readlink "$lock" 2>/dev/null)" || continue
    if ! functions_holder_alive "$holder"; then
      if mv "$lock" "$moved" 2>/dev/null; then
        [ "$(readlink "$moved" 2>/dev/null)" = "$holder" ] || mv -n "$moved" "$lock" 2>/dev/null || true
        rm -f "$moved"
      fi
      continue
    fi
    [ -n "$said" ] || echo "FUNCTIONS: waiting for pid ${holder%% *}, which installs the functions dependencies for this package-lock.json." >&2
    said=1
    sleep 1
  done
  FUNCTIONS_INSTALL_TURN="$me"
  trap '[ "$(readlink "'"$lock"'" 2>/dev/null)" != "$FUNCTIONS_INSTALL_TURN" ] || rm -f "'"$lock"'"' EXIT
}

# Removes the lock only while this run holds it.
functions_install_turn_end() {
  [ "$(readlink "$1" 2>/dev/null)" != "${FUNCTIONS_INSTALL_TURN:-}" ] || rm -f "$1"
}

FUNCTIONS_DEPS_FIX="rm -rf functions/node_modules, then run scripts/verify/checks.d/50-functions-tests.sh --link (it links the copy installed once per package-lock.json on the build volume; a folder that npm ci made in functions/ goes stale at the next lock change)"
FUNCTIONS_DEPS_STALE="functions/node_modules was installed for another package-lock.json (its node_modules/.package-lock.json lists other package versions than functions/package-lock.json), so the functions tests and the rules suite would run on old dependencies. Run: $FUNCTIONS_DEPS_FIX"
FUNCTIONS_DEPS_MISSING="functions/node_modules missing or incomplete: no finished npm install with firebase-admin (node_modules/.package-lock.json and node_modules/firebase-admin), so the functions tests and the rules suite cannot run. Run: $FUNCTIONS_DEPS_FIX"
FUNCTIONS_DEPS_OK="functions/node_modules is installed (npm finished, firebase-admin resolves)"
