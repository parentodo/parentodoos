# Sourced by replay-pass.sh. A replay run whose inputs match a recorded pass is not run again. The key of a run is one
# digest (lib/input-digest.sh) over the files of its row's in= columns, the replay harness scripts, the Xcode version,
# the simulator's runtime and model, the suite, the run's env and the caller's TEST_RUNNER_ variables. A pass is
# recorded per run and digest in one folder for every worktree of the checkout, because the key is content:
# <git common dir>/parentodo-replay-cache, beside the render stamps of lib/render-skip.sh.
# PARENTODO_REPLAY_CACHE_DIR names another folder. PARENTODO_REPLAY_NO_CACHE=1 runs everything and still records.
# Any failure to compute a key runs the suite. build/replay-inputs.js checks that the in= columns are complete.

source "$SCRIPT_DIR/lib/input-digest.sh"

# What decides how a replay run is built and started. local-build.sh and test-passes.sh are left out: they pick the
# order of the passes, not what a replay run does.
REPLAY_HARNESS_FILES="scripts/build/lib/replay-pass.sh scripts/build/lib/replay-table.sh scripts/build/lib/replay-cache.sh
scripts/build/lib/test-pass.sh scripts/build/lib/input-digest.sh scripts/build/lib/render-skip.sh scripts/build/replay-inputs.js"
# Recorded passes kept per run; lanes on different commits alternate between a few digests.
REPLAY_CACHE_KEEP=8
REPLAY_CACHE_DIR=""
REPLAY_TOOLCHAIN=""

# Prints the cache folder, or nothing outside a git checkout.
replay_cache_dir() {
  local common
  if [ -n "${PARENTODO_REPLAY_CACHE_DIR:-}" ]; then
    printf '%s\n' "$PARENTODO_REPLAY_CACHE_DIR"
    return 0
  fi
  common="$(cd "$REPO_DIR" && git rev-parse --path-format=absolute --git-common-dir 2>/dev/null)" || return 0
  [ -z "$common" ] || printf '%s/parentodo-replay-cache\n' "$common"
}

# replay_run_files <row>: the tracked and untracked (not ignored) files of the row's in= columns and the harness.
# git ls-files prints nothing for a path that matches no file, so each path is listed on its own and must match.
replay_run_files() {
  local row="$1" spec listed specs=()
  while IFS= read -r spec; do specs+=("$spec"); done < <(replay_field "$row" in)
  (
    set -o pipefail
    cd "$REPO_DIR" || exit 1
    for spec in ${specs[@]+"${specs[@]}"} $REPLAY_HARNESS_FILES; do
      listed="$(git -c core.quotePath=false ls-files -co --exclude-standard -- "$spec")" || exit 1
      if [ -z "$listed" ]; then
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

# Sets REPLAY_RUN_DIGESTS (empty: no key, so the run runs and records nothing) and REPLAY_RUN_HITS (the recorded line
# "<digest> <date> <time> <seconds>" of a pass with this key, or empty: the run runs).
replay_cache_prepare() {
  local i digest stamp line
  REPLAY_RUN_DIGESTS=()
  REPLAY_RUN_HITS=()
  for i in "${!REPLAY_RUN_NAMES[@]}"; do
    REPLAY_RUN_DIGESTS[i]=""
    REPLAY_RUN_HITS[i]=""
  done
  REPLAY_CACHE_DIR="$(replay_cache_dir)"
  if [ -z "$REPLAY_CACHE_DIR" ]; then
    log "replay cache off: $REPO_DIR is not a git checkout; every replay suite runs"
    return 0
  fi
  if ! node "$SCRIPT_DIR/replay-inputs.js" check "$REPO_DIR"; then
    log "ERROR: a replay suite reads a file its row in $REPLAY_SUITES_FILE does not list (lines above); the replay cache would miss a change to it" >&2
    exit 1
  fi
  REPLAY_TOOLCHAIN="$(render_toolchain "$SIMULATOR_ID")" || REPLAY_TOOLCHAIN=""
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
    # The coverage gate reads the recorded coverage in place of a result bundle, so a hit needs both files.
    if [ "${line%% *}" = "$digest" ] && [ -s "$stamp.coverage.json" ]; then
      REPLAY_RUN_HITS[i]="$line"
      line="${line#* }"
      log "replay cache hit: ${REPLAY_RUN_NAMES[$i]} (digest ${digest:0:12}, passed ${line% *})"
    fi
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
  local i="$1" xcresult="$2" seconds="$3" name="${REPLAY_RUN_NAMES[$1]}" digest="${REPLAY_RUN_DIGESTS[$1]}" now stamp old n=0
  [ -n "$REPLAY_CACHE_DIR" ] && [ -n "$digest" ] || return 0
  now="$(replay_digest "$i" 2>/dev/null)" || now=""
  if [ "$now" != "$digest" ]; then
    log "replay cache: the inputs of $name changed during its run; no pass recorded"
    return 0
  fi
  stamp="$REPLAY_CACHE_DIR/replay-$name.$digest"
  if ! mkdir -p "$REPLAY_CACHE_DIR" || ! (
    set -o pipefail
    xcrun xccov view --report --json "$xcresult" | python3 -c '
import json, os, sys
json.dump({"roots": sorted({sys.argv[1], os.path.realpath(sys.argv[1])}), "report": json.load(sys.stdin)}, sys.stdout)
' "$REPO_DIR" | replay_cache_write "$stamp.coverage.json"
  ) || ! printf '%s %s %s\n' "$digest" "$(date '+%Y-%m-%d %H:%M:%S')" "$seconds" | replay_cache_write "$stamp"; then
    log "replay cache: could not store the pass of $name in $REPLAY_CACHE_DIR; no pass recorded"
    return 0
  fi
  printf '%s\n' "$seconds" | replay_cache_write "$REPLAY_CACHE_DIR/replay-$name.seconds" || true
  log "replay cache: recorded the pass of $name (digest ${digest:0:12}, ${seconds}s)"
  for old in $(ls -t "$REPLAY_CACHE_DIR" 2>/dev/null); do
    case "$old" in
      "replay-$name".*.coverage.json|"replay-$name.seconds") continue ;;
      "replay-$name".*) n=$((n + 1)) ;;
      *) continue ;;
    esac
    [ "$n" -le "$REPLAY_CACHE_KEEP" ] || rm -f "$REPLAY_CACHE_DIR/$old" "$REPLAY_CACHE_DIR/$old.coverage.json"
  done
}
