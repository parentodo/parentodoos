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

# Bound a child by wall clock in one process: fork the command into its own
# process group, SIGKILL that group at the deadline, and return 137. A test
# that ignores SIGTERM cannot extend the bound, and there is no watchdog left
# to reap or to hold the caller's pipe.
run_with_timeout() {
  local secs="$1"; shift
  perl -e '
    my $secs = shift;
    my $pid = fork();
    if (!defined $pid) { exit 127; }
    if ($pid == 0) { setpgrp(0, 0); exec @ARGV; exit 127; }
    $SIG{ALRM} = sub { kill "KILL", -$pid; waitpid($pid, 0); exit 137; };
    alarm $secs;
    waitpid($pid, 0);
    my $st = $?;
    exit($st & 127 ? 128 + ($st & 127) : $st >> 8);
  ' "$secs" "$@"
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
    # The preflight-doctor fixture declares itself; a real checkout that finds
    # no tests fails instead of greening an accidental deletion.
    if [ -n "${PREFLIGHT_TEST_TOPLEVEL:-}" ]; then
      info "skipping script tests (fixture has no test files)"
      record script_tests info true false "skipped: fixture has no test files" none
      return
    fi
    warn "script test discovery found 0 files in a real checkout"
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

