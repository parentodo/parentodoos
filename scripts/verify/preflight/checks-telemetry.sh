#!/bin/bash
check_functions_telemetry() {
  local root="${REPO_TOPLEVEL:-.}" out rc
  [ -f "$root/scripts/verify/check-functions-telemetry.js" ] || { info "skipping functions_telemetry (checker missing)"; record functions_telemetry info true false "skipped: no checker" none; return; }
  out="$(cd "$root" && node scripts/verify/check-functions-telemetry.js 2>&1)"; rc=$?
  if [ "$rc" -eq 0 ]; then
    ok "$out"
    record functions_telemetry refuse true false "every exported function is instrumented" none
    return
  fi
  printf '%s\n' "$out" | grep -E '^\[functions-telemetry\]' | sed -n '1,3p' | sed 's/^\[functions-telemetry\]/[preflight]/'
  warn "a Cloud Function bypasses the instrumented entry point; run node scripts/verify/check-functions-telemetry.js"
  record functions_telemetry refuse false false "function bypasses the instrumented entry point" manual
}

