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

# Bound a child by wall clock. SIGKILL at the deadline means a test that
# ignores SIGTERM (or SIGALRM) cannot extend the bound. The watchdog writes
# nowhere, so an orphan cannot hold a spawnSync caller's pipe open.
run_with_timeout() {
  local secs="$1"; shift
  local pid watchdog rc=0
  "$@" &
  pid=$!
  ( /bin/sleep "$secs" >/dev/null 2>&1; kill -KILL "$pid" 2>/dev/null ) &
  watchdog=$!
  wait "$pid" || rc=$?
  kill "$watchdog" 2>/dev/null || true
  wait "$watchdog" 2>/dev/null || true
  return "$rc"
}

# 6e. Script tests — every scripts/**/*.test.js runs, not a hand-kept list that
# drifts. Each file has its own timeout so one hang cannot stall preflight.
# No suite is excluded today: the build and simulator suites stub
# xcrun/xcodebuild/simctl, so none boots a simulator, starts an emulator, or
# leases a real build slot. If one starts doing that, skip it here and say what
# it needs.
check_script_tests() {
  local root="${REPO_TOPLEVEL:-.}"
  local f dir listing files="" rc count=0
  local failed=()
  if [ ! -f "$root/scripts/build/local-build.test.js" ]; then
    info "skipping script tests (checkout has no script test fixtures)"
    record script_tests info true false "skipped: no script test fixtures" none
    return
  fi
  for dir in scripts parentodo-ios/scripts; do
    [ -d "$root/$dir" ] || continue
    if ! listing="$(cd "$root" && find "$dir" -name '*.test.js' -not -path '*/node_modules/*' 2>/dev/null)"; then
      warn "script test discovery failed under $dir"
      record script_tests refuse false false "script test discovery failed under $dir" manual
      return
    fi
    files+="$listing"$'\n'
  done
  files="$(printf '%s\n' "$files" | sed '/^$/d' | sort)"
  while IFS= read -r f; do
    [ -n "$f" ] || continue
    count=$((count + 1))
    rc=0
    (cd "$root" && run_with_timeout 120 node --test "$f" >/dev/null 2>&1) || rc=$?
    if [ "$rc" -eq 0 ]; then
      continue
    fi
    if [ "$rc" -eq 124 ] || [ "$rc" -eq 137 ] || [ "$rc" -eq 142 ]; then
      failed+=("$f (timeout 120s)")
    else
      failed+=("$f")
    fi
  done <<EOF
$files
EOF
  if [ "$count" -eq 0 ]; then
    warn "script test discovery found 0 files although fixtures exist"
    record script_tests refuse false false "script test discovery found 0 files" manual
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

