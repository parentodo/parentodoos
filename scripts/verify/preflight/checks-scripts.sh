#!/bin/bash
# Sourced by scripts/preflight-doctor.sh; these functions use the caller's
# helpers (ok, info, warn, err, record). Script-tree checks live here so
# checks.sh stays under the 500-line scripts-sh modularity budget.

# 22b. Simulator operating rules — a booted simulator with no app costs 219% CPU.
check_simulator_guard() {
  local root="${REPO_TOPLEVEL:-.}" out rc=0 booted offending unknown_age
  local guard="$root/scripts/build/sim-guard.sh"
  if [ ! -f "$guard" ]; then
    info "skipping simulator_guard (sim-guard.sh missing)"
    record simulator_guard info true false "skipped: no guard" none
    return
  fi
  if ! command -v xcrun >/dev/null 2>&1; then
    info "skipping simulator_guard (xcrun missing)"
    record simulator_guard info true false "skipped: no xcrun" none
    return
  fi
  out="$(cd "$root" && bash scripts/build/sim-guard.sh status 2>&1)" || rc=$?
  if [ "$rc" -ne 0 ]; then
    err "sim-guard status failed: $out"
    record simulator_guard refuse false false "sim-guard status failed" "bash scripts/build/sim-guard.sh status"
    return
  fi
  booted="$(printf '%s\n' "$out" | sed -n 's/^booted=//p')"
  if [ "${booted:-0}" -gt 2 ]; then
    err "$booted simulators booted (max 2); run: scripts/build/sim-guard.sh shutdown --stale"
    record simulator_guard refuse false false "$booted simulators booted" "scripts/build/sim-guard.sh shutdown --stale"
    return
  fi
  # A live slot lease or a live stamp owner is a session, not a leak. An
  # unreadable age says nothing about the 10 minutes, so it warns; an
  # unstamped device with a measured age over 10 minutes is a leak.
  offending="$(printf '%s\n' "$out" | awk '
    /^device=/ {
      age = ""; stamp = ""; held = ""
      for (i = 1; i <= NF; i++) {
        if ($i ~ /^age=/) age = substr($i, 5)
        if ($i ~ /^stamp=/) stamp = substr($i, 7)
        if ($i ~ /^held=/) held = substr($i, 6)
      }
      if (held != "-" && held != "") next
      if (stamp == "no" && age != "unknown" && age + 0 > 600) print
    }')"
  if [ -n "$offending" ]; then
    err "simulator booted over 10 minutes with no boot stamp: $(printf '%s' "$offending" | head -1)"
    record simulator_guard refuse false false "unstamped simulator over 10 minutes" "scripts/build/sim-guard.sh shutdown --stale"
    return
  fi
  unknown_age="$(printf '%s\n' "$out" | awk '
    /^device=/ {
      age = ""; stamp = ""; held = ""
      for (i = 1; i <= NF; i++) {
        if ($i ~ /^age=/) age = substr($i, 5)
        if ($i ~ /^stamp=/) stamp = substr($i, 7)
        if ($i ~ /^held=/) held = substr($i, 6)
      }
      if (held != "-" && held != "") next
      if (stamp == "no" && age == "unknown") print
    }')"
  if [ -n "$unknown_age" ]; then
    warn "simulator booted with no stamp and no readable boot age: $(printf '%s' "$unknown_age" | head -1)"
    record simulator_guard warn false false "unstamped simulator, no readable boot age" "scripts/build/sim-guard.sh status"
    return
  fi
  ok "simulator guard: ${booted:-0} booted"
  record simulator_guard refuse true false "${booted:-0} booted" none
}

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

# 6e. Script tests. Every scripts/**/*.test.js runs, not a hand-kept list that
# drifts, in one concurrent node --test call under one timeout. When that call
# fails, the files run again one at a time so the refusal names each failing
# file, including one that only fails next to the others.
# No suite is excluded today: the build and simulator suites stub
# xcrun/xcodebuild/simctl, so none boots a simulator, starts an emulator, or
# leases a real build slot. If one starts doing that, skip it here and say what
# it needs.
#
# A pass stamps a digest of the checkout, and the next run skips while the
# digest matches. The app source and test trees stay out of the digest because
# script tests build their own fixtures; the files below are the exceptions a
# test reads from the real checkout. preflight-doctor.test.js fails when a
# test names one that is missing here.
SCRIPT_TESTS_TIMEOUT_SECONDS=600
SCRIPT_TESTS_DIGEST_REINCLUDE=(
  parentodo-ios/Parentodo/Sources/Models/DailyHabitScheduler.swift
  parentodo-ios/Parentodo/Sources/App/RescheduleCoordinator+Reconciliation.swift
  parentodo-ios/Parentodo/Sources/Store/FamilyDataStore+TodoToggle.swift
  parentodo-ios/Parentodo/Sources/Models/NotificationDescriptor.swift
  parentodo-ios/Parentodo/Sources/Models/BriefingScheduler+Descriptors.swift
  parentodo-ios/Parentodo/Sources/DesignSystem/Tokens/
)

script_tests_digest_inputs() {
  local root="$1" listing
  listing="$(cd "$root" && git -c core.quotePath=false ls-files -co --exclude-standard)" || return 1
  printf '%s\n' "$listing" | (cd "$root" && REINCLUDE="$(printf '%s\n' "${SCRIPT_TESTS_DIGEST_REINCLUDE[@]}")" perl -ne '
    BEGIN { @keep = grep { length } split /\n/, $ENV{REINCLUDE} }
    chomp;
    next unless -f $_;
    if (m{^parentodo-ios/(?:Parentodo/Sources|ParentodoTests|ParentodoUITests)/}) {
      my $file = $_;
      next unless grep { $file eq $_ || (m{/$} && index($file, $_) == 0) } @keep;
    }
    print "$_\n";
  ' | LC_ALL=C sort -u)
}

# Prints nothing unless root is a git checkout's top level, so fixtures and
# subdirectories always run.
script_tests_digest() {
  local root="$1" toplevel inputs
  toplevel="$(cd "$root" && git rev-parse --show-toplevel 2>/dev/null)" || return 0
  [ -n "$toplevel" ] && [ "$(cd "$toplevel" && pwd -P)" = "$(cd "$root" && pwd -P)" ] || return 0
  inputs="$(script_tests_digest_inputs "$root")" || return 0
  [ -n "$inputs" ] || return 0
  {
    node --version &&
    printf '%s\n' "$inputs" | (cd "$root" && tr '\n' '\0' | xargs -0 shasum) &&
    printf '%s\n' "$inputs" | (cd "$root" && perl -ne 'chomp; print "executable $_\n" if -x $_')
  } | shasum | cut -d' ' -f1
}

script_tests_stamp_path() {
  local root="$1" git_dir
  if [ -n "${PARENTODO_SCRIPT_TESTS_STAMP:-}" ]; then
    printf '%s\n' "$PARENTODO_SCRIPT_TESTS_STAMP"
    return
  fi
  git_dir="$(cd "$root" && git rev-parse --absolute-git-dir 2>/dev/null)" || return 0
  [ -z "$git_dir" ] || printf '%s\n' "$git_dir/parentodo-script-tests.stamp"
}

check_script_tests() {
  local root="${REPO_TOPLEVEL:-.}"
  local f dir listing files="" rc digest="" stamp=""
  local list=() failed=()
  for dir in scripts parentodo-ios/scripts; do
    [ -d "$root/$dir" ] || continue
    if ! listing="$(cd "$root" && find "$dir" -name '*.test.js' -not -path '*/node_modules/*' 2>/dev/null)"; then
      warn "script test discovery failed under $dir"
      record script_tests refuse false false "script test discovery failed under $dir" manual
      return
    fi
    files+="$listing"$'\n'
  done
  while IFS= read -r f; do
    [ -n "$f" ] && list+=("$f")
  done < <(printf '%s\n' "$files" | sed '/^$/d' | sort)
  if [ ${#list[@]} -eq 0 ]; then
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

  digest="$(script_tests_digest "$root")" || digest=""
  [ -z "$digest" ] || stamp="$(script_tests_stamp_path "$root")"
  if [ -n "$stamp" ] && [ -f "$stamp" ] && [ "$(cat "$stamp")" = "$digest" ]; then
    ok "script tests skipped: inputs unchanged since the last pass (${#list[@]} files)"
    record script_tests info true false "skipped: inputs unchanged since the last pass" none
    return
  fi

  rc=0
  (cd "$root" && run_with_timeout "$SCRIPT_TESTS_TIMEOUT_SECONDS" node --test "${list[@]}" >/dev/null 2>&1) || rc=$?
  if [ "$rc" -eq 0 ]; then
    # A tree edited while the tests ran gets no stamp, so the next run covers the edit.
    if [ -n "$stamp" ] && [ "$(script_tests_digest "$root" || true)" = "$digest" ]; then
      printf '%s\n' "$digest" > "$stamp" || true
    fi
    ok "script tests pass (${#list[@]} files)"
    record script_tests warn true false "${#list[@]} script test files pass" none
    return
  fi

  for f in "${list[@]}"; do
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
  done
  [ ${#failed[@]} -gt 0 ] || failed=("only when run together; each file passes alone")
  warn "script tests failed: ${failed[*]}"
  record script_tests refuse false false "script tests failed: ${failed[*]}" manual
}

