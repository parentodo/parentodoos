#!/bin/bash
# Sourced by scripts/preflight-doctor.sh; these functions use the caller's
# helpers (ok, info, warn, err, record). Script-tree checks live here so
# checks.sh stays under the 500-line scripts-sh modularity budget.

# shellcheck source=scripts/build/lib/input-digest.sh
source "$(dirname "${BASH_SOURCE[0]}")/../../build/lib/input-digest.sh"
# shellcheck source=scripts/verify/lib/harness-suite.sh
source "$(dirname "${BASH_SOURCE[0]}")/../lib/harness-suite.sh"
# shellcheck source=scripts/build/lib/unit-timeout.sh
source "$(dirname "${BASH_SOURCE[0]}")/../../build/lib/unit-timeout.sh"
# shellcheck source=scripts/verify/preflight/script-test-files.sh
source "$(dirname "${BASH_SOURCE[0]}")/script-test-files.sh"

# 22b. Simulator operating rules — a booted simulator with no app costs 219% CPU.
check_simulator_guard() {
  local root="${REPO_TOPLEVEL:-.}" out rc=0 booted max_booted offending unknown_age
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
  max="$(printf '%s\n' "$out" | sed -n 's/^max_booted=\([0-9][0-9]*\)$/\1/p')"
  if [ -z "$max" ]; then
    err "sim-guard status printed no max_booted"
    record simulator_guard refuse false false "sim-guard status printed no max_booted" "bash scripts/build/sim-guard.sh status"
    return
  fi
  if [ "${booted:-0}" -gt "$max" ]; then
    err "$booted simulators booted (max $max); run: scripts/build/sim-guard.sh shutdown --stale"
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
    err "simulator booted over 10 minutes with no boot stamp: $(printf '%s' "$offending" | sed -n 1p)"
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
    warn "simulator booted with no stamp and no readable boot age: $(printf '%s' "$unknown_age" | sed -n 1p)"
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
    echo "$out" | sed 's/^/    /' | sed -n '1,8p'
  fi
}

# Bound a child by wall clock in one process: fork the command into its own
# process group, SIGKILL that group at the deadline, and return 137. A test
# that ignores SIGTERM cannot extend the bound, and there is no watchdog left
# to reap or to hold the caller's pipe.
run_with_timeout() {
  local secs="$1"; shift
  run_bounded "$secs" "" "$@"
}

# run_with_timeout with a sweep: <secs> <needle> <command...>. When the command ends, by its own exit or at the deadline,
# one ps snapshot is taken before anything is killed. The command's group, every process whose command line contains the
# needle (when not empty), and every descendant of those by ppid are marked; then each marked process and each process
# group of one is killed. A process that names nothing (the unit-pass watchdog's /bin/sleep 3600, review r2 of
# timeouts-followups) is reached through its group or its parent, and the snapshot comes first, so a kill cannot
# reparent it to pid 1 out of reach. The caller's own group is never killed.
run_bounded() {
  local secs="$1" needle="$2"; shift 2
  perl -e '
    my ($secs, $needle) = (shift, shift);
    my $pid = fork();
    if (!defined $pid) { exit 127; }
    if ($pid == 0) { setpgrp(0, 0); exec @ARGV; exit 127; }
    sub sweep {
      my $own = getpgrp();
      my @rows = map { s/^\s+//; [split(/\s+/, $_, 4)] } grep { /\S/ } `ps -axo pid=,pgid=,ppid=,command=`;
      my %hit;
      for my $r (@rows) {
        my ($p, $g, $pp, $c) = @$r;
        next if $g == $own;
        $hit{$p} = 1 if $g == $pid || ($needle ne "" && index($c // "", $needle) >= 0);
      }
      my $grew;
      do {
        $grew = 0;
        for my $r (@rows) {
          my ($p, $g, $pp) = @$r;
          next if $hit{$p} || $g == $own || !$hit{$pp};
          $hit{$p} = 1; $grew = 1;
        }
      } while ($grew);
      my %groups = map { $_->[1] => 1 } grep { $hit{$_->[0]} && $_->[1] != $own } @rows;
      kill "KILL", -$_ for keys %groups;
      kill "KILL", $_ for keys %hit;
      kill "KILL", -$pid;
    }
    $SIG{ALRM} = sub { sweep(); waitpid($pid, 0); exit 137; };
    alarm $secs;
    waitpid($pid, 0);
    my $st = $?;
    alarm 0;
    sweep();
    exit($st & 127 ? 128 + ($st & 127) : $st >> 8);
  ' "$secs" "$needle" "$@"
}

# One script-test run: run_bounded with a fresh TMPDIR of its own as the needle. A fixture that leaves the process group
# (the local-build fixtures start local-build.sh in a new session) is out of reach of the group kill, but its files, and so
# its command lines, sit under os.tmpdir(): those processes, their groups and their descendants are killed when the run
# ends, by its own exit or by the limit, so cleanup never depends on the test's own t.after (ledger 129: a hang.test.js
# fixture lived 2 h after its file was killed at the per-file limit). The TMPDIR is the resolved /private/tmp path, short
# enough for socket paths.
run_script_test_run() {
  local secs="$1"; shift
  local scratch rc=0
  scratch="$(mktemp -d /tmp/parentodo-st.XXXXXX)" && scratch="$(cd "$scratch" && pwd -P)" || { (unset MERGE_GATE; run_with_timeout "$secs" "$@"); return; }
  (unset MERGE_GATE; TMPDIR="$scratch" run_bounded "$secs" "$scratch/" "$@") || rc=$?
  pkill -KILL -f "$scratch/" 2>/dev/null || true
  rm -rf "$scratch" 2>/dev/null || true
  return "$rc"
}


# Both limits follow the CPU architecture, the same rule as the unit pass limit (unit-timeout.sh): the loaded Intel
# gate Macs run the same file slower than Apple silicon (setup.test.js after 24839cd5: 24-30 s on the imac, 14 s on the
# M4) and refused files at 120 s. PARENTODO_CPU_ARCH overrides.
# The limit for the one concurrent run of every file: 3000 s on Apple silicon, 6000 s on Intel (owner order 2026-11-26:
# 5 times the old 600/1200 s, slow is normal on the shared build Macs).
script_tests_timeout_seconds() {
  case "$(host_cpu_arch)" in
    x86_64|i386) printf '6000\n' ;;
    *) printf '3000\n' ;;
  esac
}

# The limit for one file when the files run again one at a time: 600 s on Apple silicon, 1200 s on Intel.
script_test_file_timeout_seconds() {
  case "$(host_cpu_arch)" in
    x86_64|i386) printf '1200\n' ;;
    *) printf '600\n' ;;
  esac
}

# The files a combined node --test log names as failing, one per line, read only from the reporter's final
# "failing tests" section so a test's own output cannot invent one. The spec reporter writes
# "test at <path>:<line>:<col>" for each failing test. A run killed at its limit, or one whose reporter
# writes no such line, yields nothing, and the caller then runs every file alone.
script_test_log_failed_files() {
  local log="$1" start
  [ -f "$log" ] || return 0
  start="$(sed -n '/^✖ failing tests:$/=' "$log" | tail -n 1)"
  [ -n "$start" ] || return 0
  tail -n +"$start" "$log" | sed -n 's/^test at \(.*\):[0-9][0-9]*:[0-9][0-9]*$/\1/p'
}

script_test_list_contains() {
  local needle="$1" item
  shift
  for item in "$@"; do
    if [ "$item" = "$needle" ]; then
      return 0
    fi
  done
  return 1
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
# A pass also writes a closure stamp (verify/lib/harness-suite.sh): the landing
# base and its tree, the head tree, the executed test list and the same digest,
# so the pass is bound to its landing range. The next run skips on the bare
# digest stamp or on a closure record whose base, list and digest all match; a
# record from another range never excuses the suite. The app test trees stay out
# of the digest because most script tests build their own fixtures; the entries
# below are the paths a test reads from the real checkout.
# preflight-doctor-digest-inputs.test.js fails when a
# test names one that is missing here, but it reads only literal paths and
# path.join calls on a root bound from __dirname. All of Sources is in, because verify-skill-ids.test.js
# and swiftlint-rules.test.js scan every Sources file. check-test-hygiene.test.js
# and check-test-no-skip.test.js read ParentodoTests through their checker's
# --all; checks.d 61 and 60 run the same checkers on staged ParentodoTests
# files at commit and on the whole tree (--all) at push.
SCRIPT_TESTS_DIGEST_REINCLUDE=(
  parentodo-ios/Parentodo/Sources/
  parentodo-ios/Parentodo/Sources/Models/DailyHabitScheduler.swift
  parentodo-ios/Parentodo/Sources/App/RescheduleCoordinator+Reconciliation.swift
  parentodo-ios/Parentodo/Sources/Store/FamilyDataStore+TodoToggle.swift
  parentodo-ios/Parentodo/Sources/Models/NotificationDescriptor.swift
  parentodo-ios/Parentodo/Sources/Models/BriefingScheduler+Descriptors.swift
  parentodo-ios/Parentodo/Sources/DesignSystem/Tokens/
  parentodo-ios/Parentodo/Sources/DesignSystem/Components/BottomSheet.swift
  parentodo-ios/Parentodo/Sources/DesignSystem/Components/FeltPrewarm.swift
  parentodo-ios/Parentodo/Sources/Store/FamilyDataStore.swift
  parentodo-ios/Parentodo/Sources/Views/Main/MainTabView.swift
  parentodo-ios/Parentodo/Sources/Views/Main/TodoItemRowFigma.swift
  parentodo-ios/ParentodoTests/Lint/LintFixExamples.swift
  parentodo-ios/ParentodoTests/Fixtures/ShiftParity/vectors.json
  parentodo-ios/ParentodoTests/Fixtures/CalendarOracle/
  parentodo-ios/ParentodoTests/Fixtures/CivilMonth/vectors.json
  parentodo-ios/ParentodoTests/FormalReconciler/FormalReconcilerGraphCatalog.swift
  parentodo-ios/ParentodoTests/Fixtures/FormalAnchorGraph/shift/graph.json
  parentodo-ios/ParentodoTests/FormalAnchorGraphReplayTests.swift
  parentodo-ios/ParentodoTests/DSMetricTests.swift
  parentodo-ios/ParentodoTests/RenderTests/HomeRenderTests.swift
)

# These tests write a path whose name is not UTF-8, which needs a filesystem that keeps git's bytes. APFS refuses such a
# name with EILSEQ, so on a Mac they are left out of the run below and the run says so; on ext4 or tmpfs they run.
SCRIPT_TESTS_NEED_BYTE_NAME_FILESYSTEM=(
  scripts/review/review-receipt-chain-landing-bytes.test.js
)

script_tests_filesystem_keeps_byte_names() {
  local dir file rc
  dir="$(mktemp -d "${TMPDIR:-/tmp}/parentodo-byte-name.XXXXXX")" || return 1
  file="$dir/a$(printf '\303')"
  { : >"$file"; } 2>/dev/null
  rc=$?
  rm -rf "$dir"
  return "$rc"
}

red_fixture_broken_paths() {
  local root="$1"
  [ -f "$root/scripts/verify/red-fixtures.js" ] || return 0
  (cd "$root" && node scripts/verify/red-fixtures.js --broken-paths)
}

script_tests_digest_inputs() {
  local root="$1" listing broken
  listing="$(cd "$root" && git -c core.quotePath=false ls-files -co --exclude-standard)" || return 1
  broken="$(red_fixture_broken_paths "$root")" || return 1
  printf '%s\n' "$listing" | (cd "$root" && REINCLUDE="$(printf '%s\n' "${SCRIPT_TESTS_DIGEST_REINCLUDE[@]}" "$broken")" perl -ne '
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
# The flaky quarantine (scripts/verify/lib/flaky-quarantine.js): an active entry is skipped, and its id and expiry join
# the digest key so an entry that expires invalidates the stamp and the suite runs again. A malformed registry fails
# closed. The registry is read from the tree under check; absent means empty.
quarantine_command() {
  local root="$1" mode="$2"
  if [ ! -f "$root/scripts/verify/lib/flaky-quarantine.js" ]; then
    [ ! -f "$root/scripts/verify/flaky-quarantine.txt" ] || {
      printf 'FLAKY-QUARANTINE: the tree has scripts/verify/flaky-quarantine.txt but no scripts/verify/lib/flaky-quarantine.js, so no entry can be read, at scripts/verify/flaky-quarantine.txt:1. Fix: restore the module with git checkout dev/build -- scripts/verify/lib/flaky-quarantine.js, or delete the registry.\n' >&2
      return 1
    }
    return 0
  fi
  (cd "$root" && node scripts/verify/lib/flaky-quarantine.js "$mode" "$root")
}
quarantine_key() {
  local root="$1" out
  [ -f "$root/scripts/verify/flaky-quarantine.txt" ] || return 0
  out="$(quarantine_command "$root" key 2>/dev/null)" || return 1
  [ -z "$out" ] || printf '%s\n' "$out"
}

script_tests_digest() {
  local root="$1" toplevel inputs key qkey
  toplevel="$(cd "$root" && git rev-parse --show-toplevel 2>/dev/null)" || return 0
  [ -n "$toplevel" ] && [ "$(cd "$toplevel" && pwd -P)" = "$(cd "$root" && pwd -P)" ] || return 0
  inputs="$(script_tests_digest_inputs "$root")" || return 0
  [ -n "$inputs" ] || return 0
  key="$(node --version)" || return 0
  qkey="$(quarantine_key "$root")" || return 0
  [ -z "$qkey" ] || key+=$'\n'"$qkey"
  printf '%s\n' "$inputs" | input_digest "$root" "$key" || return 0
}

script_tests_stamp_path() {
  local root="$1"
  if [ -n "${PARENTODO_SCRIPT_TESTS_STAMP:-}" ]; then
    printf '%s\n' "$PARENTODO_SCRIPT_TESTS_STAMP"
    return
  fi
  input_stamp_path "$root" parentodo-script-tests.stamp
}

# 프리플라이트의 스크립트 테스트 검사(`check_script_tests`)는 `scripts/**/*.test.js`와
# `parentodo-ios/scripts/**/*.test.js`를 전부 한 번의 병렬 `node --test` 호출로 돌린다. 호출 전체에 Apple silicon 3000초, Intel 6000초 제한(`script_tests_timeout_seconds`)이 있다. 호출이
# 실패하면 그 로그가 지목한 파일만 하나씩(파일마다 Apple silicon 600초, Intel 1200초 제한: `script_test_file_timeout_seconds`) 다시 돌려 실패한 파일 이름과 함께 refuse한다. 로그에서 파일을 하나도 읽지 못하면(크래시, 제한 시간 초과, 요약 없음) 예전처럼 모든 파일을 하나씩 돌린다. 각 파일은 혼자 통과하는데 함께 돌릴 때만 실패하면 `(only when run together)`로 적고
# refuse한다. 통과하면 체크아웃 digest(`build/lib/input-digest.sh` 의 `input_digest`, 렌더 suite 건너뛰기와 공용)를
# worktree의 git 디렉터리(`parentodo-script-tests.stamp`, `PARENTODO_SCRIPT_TESTS_STAMP`로 바꿀 수 있음)에 남기고,
# closure 스탬프(`verify/lib/harness-suite.sh`: landing base와 그 tree, head tree, 실행한 테스트 목록, 같은 digest)도
# 남긴다(`parentodo-script-tests.closure`). 다음 실행은 digest가 같은
# bare stamp나 base·목록·digest가 모두 같은 closure 기록이면 건너뛴다. 머지 게이트(`MERGE_GATE=true`)도 같은 stamp를 믿는다(오너 2026-12-02:
# 오버킬을 줄인다). closure의 tree는 증거이고 판정에는 쓰지 않는다(레인이 통과시킨 편집을 커밋하면 tree가 움직인다). digest는 node 버전과, iOS 앱 테스트
# 트리(`parentodo-ios/ParentodoTests/`,
# `parentodo-ios/ParentodoUITests/`)를 뺀 모든 추적·미추적 파일의 이름과 내용을 덮는다. 스크립트 테스트나 그 테스트가 부르는 스크립트가 실제
# 체크아웃에서 읽는 이 트리의 파일은 `checks-scripts.sh`의 `SCRIPT_TESTS_DIGEST_REINCLUDE`에 적는다. 테스트가 그런 파일을 이름으로
# 읽는데 목록에 없으면 `preflight-doctor-digest-inputs.test.js`가 실패한다. 새 테스트는 목록 등록 없이 자동으로 돈다. 실제 인프라(빌드 슬롯 임대, 시뮬레이터
# 부팅, 에뮬레이터 기동)가 필요한 suite만 `scripts/verify/preflight/checks-scripts.sh`에서 이유와 함께 제외한다.
check_script_tests() {
  local root="${REPO_TOPLEVEL:-.}"
  local f files rc digest="" stamp="" closure="" per_file combined_log
  local base="" base_tree="" head_tree="" tests=""
  local list=() failed=() named=() together=() rerun=() unplaced=0
  if ! files="$(script_test_files "$root")"; then
    warn "script test discovery failed under $files"
    record script_tests refuse false false "script test discovery failed under $files" manual
    return
  fi
  while IFS= read -r f; do
    [ -n "$f" ] && list+=("$f")
  done <<<"$files"
  if [ ${#SCRIPT_TESTS_NEED_BYTE_NAME_FILESYSTEM[@]} -gt 0 ] && ! script_tests_filesystem_keeps_byte_names; then
    local kept=()
    # ${arr[@]} on an empty array is unbound under set -u in bash 3.2, so both loops spell the expansion out.
    for f in ${list[@]+"${list[@]}"}; do
      case " ${SCRIPT_TESTS_NEED_BYTE_NAME_FILESYSTEM[*]} " in
        *" $f "*) ;;
        *) kept+=("$f") ;;
      esac
    done
    info "script tests: leaving out ${SCRIPT_TESTS_NEED_BYTE_NAME_FILESYSTEM[*]} (this filesystem refuses a name that is not UTF-8; they run on ext4 or tmpfs)"
    list=(${kept[@]+"${kept[@]}"})
  fi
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

  # Active quarantine entries are skipped, every skip is printed, and an expired one runs normally. A malformed
  # registry refuses the run before a test starts. A quarantined id never reaches the run list, so nothing retries it.
  local quarantine_out quarantine_rc=0 quarantined=() qid qexpiry qowner qreason kept note
  quarantine_out="$(quarantine_command "$root" active 2>&1)" || quarantine_rc=$?
  if [ "$quarantine_rc" -ne 0 ]; then
    err "$quarantine_out"
    record script_tests refuse false false "FLAKY-QUARANTINE: malformed registry" manual
    return
  fi
  if [ -n "$quarantine_out" ]; then
    while IFS=$'\t' read -r qid qexpiry qowner qreason; do
      [ -n "$qid" ] || continue
      printf 'FLAKY-QUARANTINE: %s skipped until %s, owner %s: %s\n' "$qid" "$qexpiry" "$qowner" "$qreason" >&2
      quarantined+=("$qid")
      kept=()
      for f in ${list[@]+"${list[@]}"}; do
        [ "$f" = "$qid" ] || kept+=("$f")
      done
      list=(${kept[@]+"${kept[@]}"})
    done <<<"$quarantine_out"
  fi
  quarantine_out="$(quarantine_command "$root" expired 2>/dev/null)" || quarantine_out=""
  if [ -n "$quarantine_out" ]; then
    while IFS=$'\t' read -r qid qexpiry; do
      [ -n "$qid" ] || continue
      printf 'FLAKY-QUARANTINE: %s expired on %s, so it runs normally.\n' "$qid" "$qexpiry" >&2
    done <<<"$quarantine_out"
  fi
  if [ ${#list[@]} -eq 0 ]; then
    # A registry that hides every test is not a green suite; the owner has to shrink it.
    warn "script tests: every discovered test is quarantined (${#quarantined[@]})"
    record script_tests refuse false false "FLAKY-QUARANTINE: every discovered test is quarantined (${#quarantined[@]})" manual
    return
  fi

  digest="$(script_tests_digest "$root")" || digest=""
  if [ -n "$digest" ]; then
    stamp="$(script_tests_stamp_path "$root")" || stamp=""
    closure="$(harness_suite_closure_path "$root")" || closure=""
    base="$(harness_suite_landing_base "$root")"
    base_tree="$(harness_suite_tree_of "$root" "$base")"
    head_tree="$(harness_suite_tree_of "$root" HEAD)"
    tests="$(printf '%s\n' "${list[@]}" | harness_suite_tests_digest "$root")" || tests=""
  fi

  if [ -n "$digest" ] && [ -n "$stamp" ] && [ -f "$stamp" ] && [ "$(sed -n 1p "$stamp")" = "$digest" ]; then
    ok "script tests skipped: inputs unchanged since the last pass (${#list[@]} files)"
    record script_tests info true false "skipped: inputs unchanged since the last pass" none
    return
  fi
  # The closure record is range-bound evidence: the landing base, the executed
  # test list and the input digest of the pass it came from. A missing or
  # unreadable record never matches.
  if [ -n "$digest" ] && [ -n "$tests" ] && harness_suite_closure_matches "$root" "$base" "$tests" "$digest"; then
    ok "script tests skipped: inputs unchanged since the last pass (${#list[@]} files)"
    record script_tests info true false "skipped: inputs unchanged since the last pass" none
    return
  fi

  # The combined run's output is kept when it fails, so a failure that only shows with every file at once names its test.
  combined_log="$(mktemp "${TMPDIR:-/tmp}/parentodo-script-tests.XXXXXX")" || combined_log=/dev/null
  rc=0
  (cd "$root" && run_script_test_run "$(script_tests_timeout_seconds)" node --test "${list[@]}" >"$combined_log" 2>&1) || rc=$?
  if [ "$rc" -eq 0 ]; then
    # A tree edited while the tests ran gets no stamp or closure record, so the next run covers the edit.
    if [ -n "$stamp" ] && [ "$(script_tests_digest "$root" || true)" = "$digest" ]; then
      printf '%s\n' "$digest" > "$stamp" || true
      if [ -n "$closure" ] && [ -n "$tests" ]; then
        harness_suite_closure_write "$root" "$base" "$base_tree" "$head_tree" "$tests" "$digest" "${#list[@]}" || true
      fi
    fi
    [ "$combined_log" = /dev/null ] || rm -f "$combined_log"
    note=""
    [ ${#quarantined[@]} -eq 0 ] || note=", quarantined $(IFS=,; printf '%s' "${quarantined[*]}")"
    ok "script tests pass (${#list[@]} files)$note"
    record script_tests warn true false "${#list[@]} script test files pass$note" none
    return
  fi

  # A name outside the discovered files means node attributed a test to the module that registered it; the parse
  # cannot say which files to rerun, so every file runs alone.
  while IFS= read -r f; do
    [ -n "$f" ] || continue
    if ! script_test_list_contains "$f" ${list[@]+"${list[@]}"}; then
      unplaced=1
      continue
    fi
    if ! script_test_list_contains "$f" ${named[@]+"${named[@]}"}; then
      named+=("$f")
    fi
  done <<<"$(script_test_log_failed_files "$combined_log")"
  if [ "$unplaced" -eq 0 ]; then
    for f in ${list[@]+"${list[@]}"}; do
      if script_test_list_contains "$f" ${named[@]+"${named[@]}"}; then
        rerun+=("$f")
      fi
    done
  fi
  [ ${#rerun[@]} -gt 0 ] || rerun=(${list[@]+"${list[@]}"})

  # The per-file pass only names which file failed the combined run; the run still refuses, so it never turns a
  # combined failure green and is not a retry of a quarantined test.
  per_file="$(script_test_file_timeout_seconds)"
  for f in ${rerun[@]+"${rerun[@]}"}; do
    rc=0
    (cd "$root" && run_script_test_run "$per_file" node --test "$f" >/dev/null 2>&1) || rc=$?
    if [ "$rc" -eq 0 ]; then
      if script_test_list_contains "$f" ${named[@]+"${named[@]}"}; then
        together+=("$f (only when run together)")
      fi
      continue
    fi
    if [ "$rc" -eq 124 ] || [ "$rc" -eq 137 ] || [ "$rc" -eq 142 ]; then
      failed+=("$f (timeout ${per_file}s)")
    else
      failed+=("$f")
    fi
  done
  failed=(${failed[@]+"${failed[@]}"} ${together[@]+"${together[@]}"})
  [ ${#failed[@]} -gt 0 ] || failed=("only when run together; each file passes alone")
  warn "script tests failed: ${failed[*]} (combined run log: $combined_log)"
  record script_tests refuse false false "script tests failed: ${failed[*]}" manual
}

