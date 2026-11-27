# Sourced by replay-pass.sh. A replay run whose inputs match a recorded pass is not run again. The key of a run is one
# digest (lib/input-digest.sh) over the module inputs below, the files of its row's in= columns, the replay harness
# scripts, the Xcode version, the simulator's runtime and device type, the suite, the run's env and the caller's TEST_RUNNER_ variables. The key
# is taken before the build, so a file edited while the build or the run goes on leaves no recorded pass. A pass is
# recorded per run and digest in one folder for every worktree of the checkout, because the key is content:
# <git common dir>/parentodo-replay-cache, beside the render stamps of lib/render-skip.sh.
# PARENTODO_REPLAY_CACHE_DIR names another folder, except in the merge gate (MERGE_GATE=true) and the nightly tier, which
# always use the checkout's own folder: a folder no guard knows would let a hand-written stamp skip a suite.
# PARENTODO_REPLAY_NO_CACHE=1 runs everything and still records.
# A stamp is "<digest> <date> <time> <seconds> <commit> <run> <log>": the commit is HEAD of the run that passed
# ("+changes" when its worktree differed from HEAD), the run names that build, and the log, always <stamp>.log, is a
# copy of its pass log ending in the record line. A hit needs all of them: a stamp that names no commit (in the merge
# gate and the nightly: no commit of this repository), no run, or a log without the record line for this key and a
# passing test run is no hit, and the hit line names the run, commit, key and log. GIT_DIR and GIT_COMMON_DIR never
# move the folder: every git call here reads $REPO_DIR itself.
# Threat model: an agent that takes a shortcut, not an attacker with the machine. A pass written by hand is refused by
# the Bash guard (CHECK-PASS-FORGED) in its plain forms, and any other forgery is visible in the hit line.
# Any failure to compute a key runs the suite. build/replay-inputs.js checks that the in= columns are complete.

source "$SCRIPT_DIR/lib/input-digest.sh"

# What decides how a replay run is built and started. local-build.sh and test-passes.sh are left out: they pick the
# order of the passes, not what a replay run does.
REPLAY_HARNESS_FILES="scripts/build/lib/replay-pass.sh scripts/build/lib/replay-table.sh scripts/build/lib/replay-cache.sh
scripts/build/lib/test-pass.sh scripts/build/lib/input-digest.sh scripts/build/replay-inputs.js"
# Swift links every file of ParentodoTests into the test binary, and the binary holds the whole app and the resources
# of both: every run's key covers these, whatever its row lists, so no row can leave out a file the binary is built
# from. Package.resolved and the Firebase plists, which a build phase copies into the app bundle, count when the
# checkout has them; the rest of the Xcode project is generated from project.yml.
# replay-inputs.js holds the same list (MODULE_INPUTS) and requires each row to list it.
REPLAY_MODULE_INPUTS="parentodo-ios/Parentodo parentodo-ios/ParentodoTests parentodo-ios/project.yml parentodo-ios/Parentodo.xctestplan"
REPLAY_MODULE_INPUTS_WHEN_PRESENT="parentodo-ios/Parentodo.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved
parentodo-ios/GoogleService-Info-dev.plist parentodo-ios/GoogleService-Info-prod.plist"
# Recorded passes kept per run; lanes on different commits alternate between a few digests.
REPLAY_CACHE_KEEP=8
REPLAY_CACHE_DIR=""
REPLAY_TOOLCHAIN=""

# replay_toolchain <simulator id>: the Xcode and xcodegen versions plus the simulator's runtime and device type. Its name and UDID
# are left out: the three simulators of the M4 pool are one device type under three names (iPhone Duo, iPhone Duo 2,
# iPhone Duo 3), and a build slot leases any of them.
replay_toolchain() {
  local xcode device
  xcode="$(xcodebuild -version 2>/dev/null)" && [ -n "$xcode" ] || return 1
  # xcodegen generates the project file the build reads; a Mac without it keeps a key (the build would fail anyway).
  xcode="$xcode
xcodegen $(xcodegen --version 2>/dev/null || echo none)"
  device="$(xcrun simctl list devices --json 2>/dev/null | python3 -c '
import json, sys
for runtime, devices in json.load(sys.stdin)["devices"].items():
    for device in devices:
        if device.get("udid", "").lower() == sys.argv[1].lower():
            print(runtime, device["deviceTypeIdentifier"])
            sys.exit(0)
sys.exit(1)
' "$1" 2>/dev/null)" || return 1
  printf '%s\n%s\n' "$xcode" "$device"
}

# replay_git <args>: git on this checkout. A GIT_DIR or GIT_COMMON_DIR from the caller would point the cache folder, the
# digest's file list and the recorded commit at another repository (review r2 B4).
replay_git() {
  env -u GIT_DIR -u GIT_COMMON_DIR -u GIT_WORK_TREE -u GIT_INDEX_FILE git -C "$REPO_DIR" "$@"
}

# True in the merge gate and the nightly, where a hit skips a suite for a landing.
replay_cache_strict() {
  [ "${MERGE_GATE:-false}" = true ] || [ "${PARENTODO_REPLAY_TIER:-gate}" = nightly ]
}

# Prints the cache folder, or nothing outside a git checkout.
replay_cache_dir() {
  local common
  if [ -n "${PARENTODO_REPLAY_CACHE_DIR:-}" ]; then
    if ! replay_cache_strict; then
      printf '%s\n' "$PARENTODO_REPLAY_CACHE_DIR"
      return 0
    fi
    log "replay cache: PARENTODO_REPLAY_CACHE_DIR=$PARENTODO_REPLAY_CACHE_DIR is ignored in the merge gate and the nightly; they use the checkout's own folder" >&2
  fi
  [ -z "${GIT_DIR:-}${GIT_COMMON_DIR:-}" ] ||
    log "replay cache: GIT_DIR/GIT_COMMON_DIR are ignored; the cache folder is the one of $REPO_DIR" >&2
  common="$(replay_git rev-parse --path-format=absolute --git-common-dir 2>/dev/null)" || return 0
  [ -z "$common" ] || printf '%s/parentodo-replay-cache\n' "$common"
}

# replay_run_files <row>: the tracked and untracked (not ignored) files of the module inputs, the row's in= columns and
# the harness.
# git ls-files prints nothing for a path that matches no file, so each path is listed on its own and must match.
replay_run_files() {
  local row="$1" spec listed specs=()
  while IFS= read -r spec; do specs+=("$spec"); done < <(replay_field "$row" in)
  (
    set -o pipefail
    cd "$REPO_DIR" || exit 1
    for spec in $REPLAY_MODULE_INPUTS_WHEN_PRESENT $REPLAY_MODULE_INPUTS ${specs[@]+"${specs[@]}"} $REPLAY_HARNESS_FILES; do
      listed="$(replay_git -c core.quotePath=false ls-files -co --exclude-standard -- "$spec")" || exit 1
      if [ -z "$listed" ] && ! grep -qxF -- "$spec" <<<"$(printf '%s\n' $REPLAY_MODULE_INPUTS_WHEN_PRESENT)"; then
        echo "$LOG_PREFIX replay cache: $spec matches no file" >&2
        exit 1
      fi
      printf '%s\n' "$listed"
    done | perl -ne 'chomp; print "$_\n" if -f $_' | LC_ALL=C sort -u
  )
}

# replay_digest <run index>: prints the run's key, or fails.
replay_digest() {
  local i="$1" files ambient
  [ -n "$REPLAY_TOOLCHAIN" ] || return 1
  files="$(replay_run_files "${REPLAY_RUN_ROWS[$i]}")" && [ -n "$files" ] || return 1
  ambient="$(env | grep '^TEST_RUNNER_' | LC_ALL=C sort || true)"
  printf '%s\n' "$files" | input_digest "$REPO_DIR" "$REPLAY_TOOLCHAIN
suite ${REPLAY_RUN_SUITES[$i]}
env ${REPLAY_RUN_ENVS[$i]}
caller env $ambient"
}

# Sets REPLAY_RUN_DIGESTS (empty: no key, so the run runs and records nothing) and REPLAY_RUN_HITS (for a run with a
# recorded pass, this build's copy of its coverage report; else empty: the run runs). A hit copies the report at
# once, because the pass of another lane may prune the stored one before the coverage gate reads it, and touches the
# recorded pass, so pruning drops the passes used least recently.
replay_cache_prepare() {
  local i digest stamp line copy fields why pass_line
  REPLAY_RUN_DIGESTS=()
  REPLAY_RUN_HITS=()
  for i in "${!REPLAY_RUN_NAMES[@]}"; do
    REPLAY_RUN_DIGESTS[i]=""
    REPLAY_RUN_HITS[i]=""
  done
  REPLAY_CACHE_DIR="$(replay_cache_dir)"
  # Set before the lanes fork, so every pass of this build records the same run.
  REPLAY_WRITER_RUN="$(if [ "${MERGE_GATE:-false}" = true ]; then echo merge-gate; elif [ "${PARENTODO_REPLAY_TIER:-gate}" = nightly ]; then echo nightly; else echo build; fi)-$(hostname -s 2>/dev/null || echo host)-$(date -u '+%Y%m%dT%H%M%SZ')-$$"
  if [ -z "$REPLAY_CACHE_DIR" ]; then
    log "replay cache off: $REPO_DIR is not a git checkout; every replay suite runs"
    return 0
  fi
  if ! node "$SCRIPT_DIR/replay-inputs.js" check "$REPO_DIR"; then
    log "ERROR: a replay suite reads a file its row in $REPLAY_SUITES_FILE does not list (lines above); the replay cache would miss a change to it" >&2
    exit 1
  fi
  REPLAY_TOOLCHAIN="$(replay_toolchain "$SIMULATOR_ID")" || REPLAY_TOOLCHAIN=""
  if [ -z "$REPLAY_TOOLCHAIN" ]; then
    log "replay cache off: could not read the Xcode version or simulator $SIMULATOR_ID; every replay suite runs"
    return 0
  fi
  [ "${PARENTODO_REPLAY_NO_CACHE:-0}" != 1 ] || log "replay cache not read: PARENTODO_REPLAY_NO_CACHE=1; every replay suite runs"
  for i in "${!REPLAY_RUN_NAMES[@]}"; do
    if ! digest="$(replay_digest "$i")" || [ -z "$digest" ]; then
      log "replay suite ${REPLAY_RUN_NAMES[$i]} runs: its input digest could not be computed"
      continue
    fi
    REPLAY_RUN_DIGESTS[i]="$digest"
    [ "${PARENTODO_REPLAY_NO_CACHE:-0}" != 1 ] || continue
    stamp="$REPLAY_CACHE_DIR/replay-${REPLAY_RUN_NAMES[$i]}.$digest"
    line="$(cat "$stamp" 2>/dev/null || true)"
    copy="$TEST_OUTPUT_DIR/Parentodo-replay-${REPLAY_RUN_NAMES[$i]}.coverage.json"
    read -r -a fields <<< "$line" || true
    [ "${fields[0]:-}" = "$digest" ] || continue
    why="" pass_line=""
    if [ -L "$stamp" ] || [ -L "$stamp.coverage.json" ] || [ -L "$stamp.log" ]; then
      why="a file of it is a symlink"
    elif ! [[ "${fields[4]:-}" =~ ^[0-9a-f]{40}(\+changes)?$ ]]; then
      why="it names no commit"
    elif replay_cache_strict && ! replay_git cat-file -e "${fields[4]%+changes}^{commit}" 2>/dev/null; then
      why="its commit ${fields[4]} is no commit of this repository"
    elif [ -z "${fields[5]:-}" ] || [ "${fields[6]:-}" != "$stamp.log" ]; then
      why="it names no writer run or not its own log $stamp.log"
    elif ! grep -qxF "replay cache: recorded the pass of ${REPLAY_RUN_NAMES[$i]} (digest $digest, commit ${fields[4]}, run ${fields[5]})" "$stamp.log" 2>/dev/null; then
      why="its log $stamp.log is missing or holds no record line for this key, commit and run"
    # xcodebuild ends a passing run with "** TEST EXECUTE SUCCEEDED **"; XCTest and Swift Testing print the counts.
    elif ! pass_line="$(grep -m1 -aE '\*\* TEST (EXECUTE )?SUCCEEDED \*\*|Executed [0-9]+ tests?, with 0 failures|Test run with [0-9]+ tests? .*passed' "$stamp.log")"; then
      why="its log $stamp.log holds no passing test run"
    # The coverage gate reads the recorded coverage in place of a result bundle, so a hit needs it too.
    elif ! cp "$stamp.coverage.json" "$copy" 2>/dev/null || [ ! -s "$copy" ]; then
      why="it has no coverage"
    fi
    if [ -n "$why" ]; then
      log "replay cache: the stamp of ${REPLAY_RUN_NAMES[$i]} is no hit, so it runs: $why"
      continue
    fi
    touch "$stamp" "$stamp.coverage.json" "$stamp.log" 2>/dev/null || true
    REPLAY_RUN_HITS[i]="$copy"
    log "replay cache hit: ${REPLAY_RUN_NAMES[$i]} (digest $digest, commit ${fields[4]}, run ${fields[5]}, passed ${fields[1]} ${fields[2]}, in $REPLAY_CACHE_DIR, log $stamp.log: ${pass_line//[$'\t\r']/ })"
  done
}

# The seconds the run took the last time it passed on this machine, else the table's estimate.
replay_estimate() {
  local i="$1" last
  last="$(cat "$REPLAY_CACHE_DIR/replay-${REPLAY_RUN_NAMES[$i]}.seconds" 2>/dev/null || true)"
  [[ "$last" =~ ^[1-9][0-9]*$ ]] || last="${REPLAY_RUN_SECONDS[$i]}"
  printf '%s\n' "$last"
}

# replay_cache_write <file>: stdin becomes the file in one step, so no reader sees half of it.
replay_cache_write() {
  local tmp
  tmp="$(mktemp "$REPLAY_CACHE_DIR/.tmp.XXXXXX")" || return 1
  if cat > "$tmp" && [ -s "$tmp" ] && mv -f "$tmp" "$1"; then return 0; fi
  rm -f "$tmp"
  return 1
}

# replay_cache_record <run index> <result bundle> <seconds>: called after the run passed. Records nothing when the
# inputs changed while it ran, so the next build covers the edit. The coverage report is stored with the checkout's
# path, which the coverage gate strips: a hit in another worktree joins it by path inside the repo.
replay_cache_record() {
  local i="$1" xcresult="$2" seconds="$3" name="${REPLAY_RUN_NAMES[$1]}" digest="${REPLAY_RUN_DIGESTS[$1]}" now stamp old n=0 commit record
  [ -n "$REPLAY_CACHE_DIR" ] && [ -n "$digest" ] || return 0
  now="$(replay_digest "$i" 2>/dev/null)" || now=""
  if [ "$now" != "$digest" ]; then
    log "replay cache: the inputs of $name changed during its run; no pass recorded"
    return 0
  fi
  stamp="$REPLAY_CACHE_DIR/replay-$name.$digest"
  commit="$(replay_git rev-parse --verify --quiet HEAD 2>/dev/null)" || commit=""
  if [ -z "$commit" ]; then
    log "replay cache: no HEAD commit in $REPO_DIR; no pass recorded for $name"
    return 0
  fi
  replay_git diff --quiet HEAD -- 2>/dev/null || commit="$commit+changes"
  record="replay cache: recorded the pass of $name (digest $digest, commit $commit, run $REPLAY_WRITER_RUN)"
  if ! mkdir -p "$REPLAY_CACHE_DIR" || ! (
    set -o pipefail
    xcrun xccov view --report --json "$xcresult" | python3 -c '
import json, os, sys
json.dump({"roots": sorted({sys.argv[1], os.path.realpath(sys.argv[1])}), "report": json.load(sys.stdin)}, sys.stdout)
' "$REPO_DIR" | replay_cache_write "$stamp.coverage.json"
  ) || ! { cat "$(pass_log "replay-$name")" 2>/dev/null; printf '%s\n' "$record"; } | replay_cache_write "$stamp.log" ||
    ! printf '%s %s %s %s %s %s\n' "$digest" "$(date '+%Y-%m-%d %H:%M:%S')" "$seconds" "$commit" "$REPLAY_WRITER_RUN" "$stamp.log" |
      replay_cache_write "$stamp"; then
    log "replay cache: could not store the pass of $name in $REPLAY_CACHE_DIR; no pass recorded"
    return 0
  fi
  printf '%s\n' "$seconds" | replay_cache_write "$REPLAY_CACHE_DIR/replay-$name.seconds" || true
  log "$record in ${seconds}s; stamp $stamp, log $stamp.log"
  for old in $(ls -t "$REPLAY_CACHE_DIR" 2>/dev/null); do
    case "$old" in
      "replay-$name".*.coverage.json|"replay-$name".*.log|"replay-$name.seconds") continue ;;
      "replay-$name".*) n=$((n + 1)) ;;
      *) continue ;;
    esac
    [ "$n" -le "$REPLAY_CACHE_KEEP" ] || rm -f "$REPLAY_CACHE_DIR/$old" "$REPLAY_CACHE_DIR/$old.coverage.json" "$REPLAY_CACHE_DIR/$old.log"
  done
}
