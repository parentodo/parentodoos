# Sourced by scripts/verify/run-checks.sh: run_check reads the globals of that script (scratch, skips, stamps,
# ran, hits, skipped, failed, passed_staged, passed_all, slot, mode, root, snapshot, stamp_tree) and has_stamp().

# One check with the given arguments, in the given slot (all or staged), in two stages so that checks can run at once
# and still report in name order. "start" runs it and leaves its output, exit code and seconds in $scratch/out;
# "report" prints and counts: a recorded pass skips both stages, a pass of a tree check is kept for recording, and a
# failure is recorded in $failed. A check that left no exit code (its run was killed) reports as broken.
run_check() {
  local stage="$1" slot="$2" check="$3" name="${3##*/}" status=0 output began=""
  shift 3
  if has_stamp "$slot hit ${name%.sh}"; then
    [ "$stage" = report ] || return 0
    echo "already passed on tree ${stamp_tree:0:12}: ${name%.sh}"
    hits=$((hits + 1))
    return 0
  fi
  if [ "$stage" = start ]; then
    [ "${PARENTODO_CHECKS_TIMING:-}" != 1 ] || began="$(now)"
    rm -f "$skips/${name%.sh}"
    # Descriptor 3 is the terminal: a check writes a progress line there before slow work. A check with nothing staged
    # records its skip file in $skips, named here. GIT_OPTIONAL_LOCKS=0: a "git status" of one check must not hold the
    # index lock of the tree while another check needs it.
    (cd "$root" && GIT_OPTIONAL_LOCKS=0 PARENTODO_CHECK_ROOT="$root" PARENTODO_CHECK_SKIP_DIR="$skips" PARENTODO_CHECK_NAME="${name%.sh}" "$check" "$@" >"$scratch/out/$name.out" 3>&2 2>&1 9>&-) || status=$?
    [ -z "$began" ] || perl -e 'printf "%.2f\n", $ARGV[0] - $ARGV[1]' "$(now)" "$began" >"$scratch/out/$name.seconds"
    echo "$status" >"$scratch/out/$name.exit"
    return 0
  fi
  ran=$((ran + 1))
  status="$(cat "$scratch/out/$name.exit" 2>/dev/null || echo 99)"  # green-ok: a check that left no exit file reports 99 and fails the run, so a read failure is louder, never quieter
  output="$(cat "$scratch/out/$name.out" 2>/dev/null || true)"  # green-ok: a missing output file leaves the report empty; the exit status still decides the check
  [ ! -f "$scratch/out/$name.seconds" ] || printf '%s %ss\n' "$name" "$(cat "$scratch/out/$name.seconds")" >&2
  rm -f "$scratch/out/$name".*
  if [ "$status" -eq 0 ]; then
    [ ! -f "$skips/${name%.sh}" ] || skipped+=("${name%%-*}")
    # A pass stays quiet, except for its POLICY lines: what a commit relaxed in a formal model's policy files
    # (review fsched-pins r7) must show in the hook output even when every check passes.
    local policy
    policy="$(printf '%s\n' "$output" | grep -E '^([A-Z_]+ )?POLICY: ' || true)"  # green-ok: no POLICY line is the normal case, and then grep exits 1 with an empty result that prints nothing
    [ -z "$policy" ] || printf '%s\n' "$policy" >&2
    if has_stamp "$slot tree ${name%.sh}"; then
      if [ "$slot" = staged ]; then passed_staged+=("${name%.sh}"); else passed_all+=("${name%.sh}"); fi
    fi
    return 0
  fi
  # Messages name files from the top of the repo, never the folder of the tree under check.
  # macOS prints /var for the folder /private/var, so strip both forms.
  local strip="$snapshot/" bare="${snapshot#/private}/"
  [ -z "$snapshot" ] || output="${output//$strip/}"
  [ -z "$snapshot" ] || output="${output//$bare/}"
  [ -z "$output" ] || printf '%s\n' "$output" >&2
  case "$status" in
    1) [ -n "$output" ] || printf 'RUN-CHECKS: %s failed and printed no reason, at scripts/verify/checks.d/%s:1. Fix: run scripts/verify/checks.d/%s %s and make the check print what is wrong and how to fix it.\n' "$name" "$name" "$name" "$1" >&2 ;;
    126|127) printf 'RUN-CHECKS: %s needs a command that is not installed on this machine (the line above names it), at scripts/verify/checks.d/%s:1. Fix: install that command (for example brew install node, or run: make setup INSTALL=1), then run the same git command again.\n' "$name" "$name" >&2 ;;
    *) printf 'RUN-CHECKS: %s ended with exit %s, which is a broken check and not a finding, at scripts/verify/checks.d/%s:1. Fix: run scripts/verify/checks.d/%s %s and repair the check.\n' "$name" "$status" "$name" "$name" "$1" >&2 ;;
  esac
  failed="$failed $name"
}

log_run() {
  local status="$1" common
  [ -n "$hook" ] || return 0
  [[ "$waited" =~ ^[0-9]+(\.[0-9]+)?$ ]] || waited=0
  common="${PARENTODO_HOOK_TIMING_LOG:-}"
  [ -n "$common" ] || common="$(git rev-parse --path-format=absolute --git-common-dir 2>/dev/null)/parentodo-hook-timing.log" || return 0  # green-ok: the hook timing log only measures; a git call that cannot name the common dir skips that log and judges nothing
  printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$hook" "$(printf '%s' "${tree:--}" | cut -c1-12)" "$asked" "$ran" \
    "$(perl -e 'printf "%.2f", $ARGV[0] - $ARGV[1]' "$(now)" "$began_at")" "$waited" "$status" >>"$common" || true
}

# The EXIT trap of run-checks.sh; it ends with cleanup() of that script. macOS /bin/bash 3.2 under set -e enters an EXIT
# trap with $? = 0 after a set -u death and exits with the trap's status (#139), so a run ends 0 only once it set
# checks_done=true after its verdict.
finish_run() {
  local status=$?
  if [ "$status" -eq 0 ] && [ "${checks_done:-}" != true ]; then
    echo "run-checks: stopped before its verdict (the shell's error is above), so the run fails." >&2
    status=1
  fi
  log_run "$status" 2>/dev/null || true  # green-ok: the hook timing log only measures; it judges nothing
  cleanup
  exit "$status"
}
