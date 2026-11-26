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

# One install at a time per cache: a symlink named <lock> whose target is the holder's pid is made atomically. A
# holder that has died leaves it behind, so a dead pid's lock is removed. A live holder is waited for with no time
# limit: npm ci ends or fails by itself, and the wait ends with it. The caller removes the lock; EXIT removes it too.
functions_install_turn() {
  local lock="$1" holder said=""
  mkdir -p "$(dirname "$lock")"
  until ln -s "$$" "$lock" 2>/dev/null; do
    holder="$(readlink "$lock" 2>/dev/null)" || continue
    if ! kill -0 "$holder" 2>/dev/null; then
      [ "$(readlink "$lock" 2>/dev/null)" != "$holder" ] || rm -f "$lock"
      continue
    fi
    [ -n "$said" ] || echo "FUNCTIONS: waiting for pid $holder, which installs the functions dependencies for this package-lock.json." >&2
    said=1
    sleep 1
  done
  trap 'rm -f "'"$lock"'"' EXIT
}

FUNCTIONS_DEPS_MISSING="functions/node_modules missing or incomplete: no finished npm install with firebase-admin (node_modules/.package-lock.json and node_modules/firebase-admin), so the functions tests and the rules suite cannot run. Run: rm -rf functions/node_modules, then run scripts/verify/checks.d/50-functions-tests.sh --link (it links the copy installed once per package-lock.json on the build volume; a folder that npm ci made in functions/ goes stale at the next lock change)"
FUNCTIONS_DEPS_OK="functions/node_modules is installed (npm finished, firebase-admin resolves)"
