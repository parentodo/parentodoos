#!/bin/bash
# The FUNCTIONS_DISCOVERY_TIMEOUT every emulator start gets. Sourced by emulator-lib.sh and
# scripts/verify/run-functions-emulator-suite.sh; not run directly.
# firebase-tools gives a new function worker FUNCTIONS_DISCOVERY_TIMEOUT seconds (30 when unset) to answer /__/health,
# then drops the request with no response, so the caller hangs to its own timeout (14.27.0:
# lib/emulator/functionsRuntimeWorker.js:186-191 and lib/emulator/functionsEmulator.js:1176-1183; 15.36.0: the same code
# at functionsRuntimeWorker.js:198-201). A cold worker on a loaded build Mac needs more than 30 s: 450 s, or the
# caller's value when it is a larger whole number. A smaller or non-numeric caller value (firebase reads "abc" as NaN and
# falls back to 30 s) gets 450. firebase passes value x 1000 to setTimeout, and Node fires a delay above 2^31-1 ms after
# 1 ms, so a value above 2147483 s (about 24.8 days) is clamped to 2147483.
emulator_functions_discovery_timeout() {
  local caller="${FUNCTIONS_DISCOVERY_TIMEOUT:-}" max=2147483
  case "$caller" in ''|*[!0-9]*) caller=0 ;; esac
  if [ "${#caller}" -gt 9 ]; then printf '%s\n' "$max"; return 0; fi
  caller=$((10#$caller))
  if [ "$caller" -gt "$max" ]; then printf '%s\n' "$max"
  elif [ "$caller" -gt 450 ]; then printf '%s\n' "$caller"
  else printf '450\n'; fi
}
