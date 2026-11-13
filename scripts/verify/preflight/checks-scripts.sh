#!/bin/bash
# Sourced by scripts/preflight-doctor.sh; these functions use the caller's
# helpers (ok, info, warn, err, record). Script-tree checks live here so
# checks.sh stays under the 500-line scripts-sh modularity budget.

check_script_references() {
  local out
  if out="$(cd "$REPO_TOPLEVEL" && node scripts/verify/check-script-references.js 2>&1)"; then
    ok "every script is referenced or allowlisted with a reason"
    record script_references refuse true false "script references ok" none
  else
    warn "a script has no caller: $(echo "$out" | grep -c '^  scripts/') file(s)"
    record script_references warn false false "$(echo "$out" | grep '^  scripts/' | tr '\n' ' ')" "scripts/verify/script-references-allowlist.json"
    echo "$out" | sed 's/^/    /' | head -8
  fi
}

# Wall-clock bound for one test file: GNU timeout, gtimeout, else perl's alarm
# (macOS ships perl). rc 124 (GNU) and 142 (SIGALRM) mean the deadline hit.
run_with_timeout() {
  local secs="$1"; shift
  if command -v timeout >/dev/null 2>&1; then timeout "$secs" "$@"; return $?; fi
  if command -v gtimeout >/dev/null 2>&1; then gtimeout "$secs" "$@"; return $?; fi
  perl -e 'alarm shift; exec @ARGV' "$secs" "$@"
}

# 6e. Script tests — every scripts/**/*.test.js runs, not a hand-kept list that
# drifts. Each file has its own timeout so one hang cannot stall preflight.
# No suite is excluded today: the build and simulator suites stub
# xcrun/xcodebuild/simctl, so none boots a simulator, starts an emulator, or
# leases a real build slot. If one starts doing that, skip it here and say what
# it needs.
check_script_tests() {
  local root="${REPO_TOPLEVEL:-.}"
  local f rc count=0
  local failed=()
  while IFS= read -r f; do
    [ -n "$f" ] || continue
    case "$f" in
      # The lane launcher moved to ~/.agents/skills/orca-omo-dispatch/scripts/
      # because it depends on Orca; this leftover test waits on that deletion.
      scripts/check-lane-ready.test.js) continue ;;
    esac
    count=$((count + 1))
    (cd "$root" && run_with_timeout 120 node --test "$f" >/dev/null 2>&1); rc=$?
    [ "$rc" -eq 0 ] && continue
    if [ "$rc" -eq 124 ] || [ "$rc" -eq 142 ]; then
      failed+=("$f (timeout 120s)")
    else
      failed+=("$f")
    fi
  done < <(cd "$root" && find scripts parentodo-ios/scripts -name '*.test.js' -not -path '*/node_modules/*' 2>/dev/null | sort)
  if [ "$count" -eq 0 ]; then
    info "skipping script tests (no test files found)"
    record script_tests info true false "skipped: no test files" none
    return
  fi
  if [ ${#failed[@]} -eq 0 ]; then
    ok "script tests pass ($count files)"
    record script_tests warn true false "$count script test files pass" none
    return
  fi
  warn "script tests failed: ${failed[*]}"
  record script_tests refuse false false "script tests failed: ${failed[*]}" manual
}

