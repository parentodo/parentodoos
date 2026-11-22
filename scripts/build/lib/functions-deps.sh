# Sourced by verify/checks.d/50-functions-tests.sh, verify/preflight/checks-guards.sh, dev/emulator-lib.sh and
# .agents/skills/verify-onboarding/scripts/verify-onboarding.sh.
# A functions node_modules counts as installed only when firebase-admin resolves from it. An empty folder passed a
# directory test, and the rules suite then died with MODULE_NOT_FOUND firebase-admin (its harness requires
# ../../functions/node_modules/firebase-admin).
functions_deps_installed() {
  [ -f "$1/firebase-admin/package.json" ]
}
