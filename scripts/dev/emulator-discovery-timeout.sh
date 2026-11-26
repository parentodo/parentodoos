#!/bin/bash
# The FUNCTIONS_DISCOVERY_TIMEOUT every emulator start gets. Sourced by emulator-lib.sh and
# scripts/verify/run-functions-emulator-suite.sh; not run directly.
# firebase-tools 14.27.0 lib/emulator/functionsRuntimeWorker.js:186-191 gives a new function worker
# FUNCTIONS_DISCOVERY_TIMEOUT seconds (30 when unset) to answer /__/health, and lib/emulator/functionsEmulator.js:1176-1183
# then drops the request with no response, so the caller hangs to its own timeout. A cold worker on a loaded build Mac
# needs more than 30 s: 450 s, or the caller's value when it is a larger whole number. A smaller or non-numeric caller
# value (firebase reads "abc" as NaN and falls back to 30 s) gets 450.
emulator_functions_discovery_timeout() {
  local caller="${FUNCTIONS_DISCOVERY_TIMEOUT:-}"
  case "$caller" in ''|*[!0-9]*) caller=0 ;; esac
  if [ "${#caller}" -lt 10 ] && [ "$caller" -gt 450 ] 2>/dev/null; then printf '%s\n' "$((10#$caller))"; else printf '450\n'; fi
}
