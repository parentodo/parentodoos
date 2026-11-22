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

FUNCTIONS_DEPS_MISSING="functions/node_modules missing or incomplete: no finished npm install with firebase-admin (node_modules/.package-lock.json and node_modules/firebase-admin), so the functions tests and the rules suite cannot run. Run: (cd functions && npm ci)"
FUNCTIONS_DEPS_OK="functions/node_modules is installed (npm finished, firebase-admin resolves)"
