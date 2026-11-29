# Sourced by replay-pass.sh. Reads build/replay-suites.txt, the table of replay suites, into runs: a run is one
# test-without-building call. The gate tier gives one run per row. The nightly tier (PARENTODO_REPLAY_TIER=nightly, set
# by verify/nightly-replays.sh) gives each row's full tier: its nightly-env in place of its env, and one run per
# nightly-part.
# build/replay-inputs.js reads the same grammar and checks what each row must list.

REPLAY_SUITES_FILE="$SCRIPT_DIR/replay-suites.txt"
REPLAY_ROW_KEYS=" suite unit merge-gate tier seconds timeout env in nightly-env nightly-part nightly-seconds nightly-timeout "
REPLAY_ROW_SINGLE_KEYS="suite unit merge-gate tier seconds timeout nightly-seconds nightly-timeout"
REPLAY_ENV_PATTERN='^TEST_RUNNER_[A-Za-z0-9_]+=[A-Za-z0-9_./:@%+-]*$'

# Prints the rows, one per line: comments and blank lines dropped, a line ending in "\" joined to the next (read
# without -r does the joining).
replay_rows() {
  local row
  sed 's/#.*//' "$REPLAY_SUITES_FILE" | while IFS= read row || [ -n "$row" ]; do
    case "$row" in *[![:space:]]*) printf '%s\n' "$row" ;; esac
  done
}

# replay_field <row> <key>: prints each value of the row's key=value columns, one per line.
replay_field() {
  local key="$2" token tokens=()
  read -r -a tokens <<< "$1"
  for token in ${tokens[@]+"${tokens[@]}"}; do
    case "$token" in "$key="*) printf '%s\n' "${token#"$key="}" ;; esac
  done
}

# Prints one line per fault in a row; nothing for a good row.
replay_row_faults() {
  local row="$1" id token tokens=() value
  read -r -a tokens <<< "$row"
  id="${tokens[0]}"
  [[ "$id" =~ ^[A-Za-z_][A-Za-z0-9_-]*$ ]] || echo "$id: a row starts with its id (letters, digits, _ and -)"
  for token in "${tokens[@]:1}"; do
    case "$token" in
      *=*) case "$REPLAY_ROW_KEYS" in *" ${token%%=*} "*) ;; *) echo "$id: unknown column $token" ;; esac ;;
      *) echo "$id: unknown column $token" ;;
    esac
  done
  for token in $REPLAY_ROW_SINGLE_KEYS; do
    [ "$(replay_field "$row" "$token" | wc -l)" -le 1 ] || echo "$id: more than one $token= column"
  done
  [[ "$(replay_field "$row" seconds | sed -n 1p)" =~ ^[1-9][0-9]*$ ]] || echo "$id: seconds=<estimate> is required"
  [ -n "$(replay_field "$row" in)" ] || echo "$id: no in=<path> column"
  case "$(replay_field "$row" merge-gate | sed -n 1p)" in
    ""|only) ;;
    *) echo "$id: merge-gate=$(replay_field "$row" merge-gate | sed -n 1p) is not merge-gate=only" ;;
  esac
  for value in $(replay_field "$row" env) $(replay_field "$row" nightly-env) $(replay_field "$row" nightly-part | tr ',' ' '); do
    [[ "$value" =~ $REPLAY_ENV_PATTERN ]] ||
      echo "$id: $value is not TEST_RUNNER_<NAME>=<value>, the only form xcodebuild hands to the tests"
  done
}

# A row's limit column is "<Apple silicon seconds>[/<Intel seconds>]".
replay_limit_for_host() {
  local limit="$1"
  case "$(host_cpu_arch)" in
    x86_64|i386) printf '%s\n' "${limit#*/}" ;;
    *) printf '%s\n' "${limit%%/*}" ;;
  esac
}

# Sets the run arrays, index-aligned, and REPLAY_SKIP_FLAGS for the unit pass. A table that cannot be read as written
# fails the build: a dropped row would be a suite that no pass runs.
#   REPLAY_RUN_NAMES     the row id, with "-part<n>" for a nightly part; "replay-<name>" is the run's pass label
#   REPLAY_RUN_ROWS      the row's line
#   REPLAY_RUN_SUITES    ParentodoTests type name
#   REPLAY_RUN_ENVS      space-separated TEST_RUNNER_ assignments for this run alone
#   REPLAY_RUN_SECONDS   estimate from the table
#   REPLAY_RUN_LIMITS    time limit in seconds, or empty for the unit pass limit
replay_load_runs() {
  local tier="$1" row faults id suite seconds limit env part parts n skipped=" "
  REPLAY_RUN_NAMES=(); REPLAY_RUN_ROWS=(); REPLAY_RUN_SUITES=(); REPLAY_RUN_ENVS=(); REPLAY_RUN_SECONDS=(); REPLAY_RUN_LIMITS=()
  REPLAY_SKIP_FLAGS=()
  if [ ! -f "$REPLAY_SUITES_FILE" ]; then
    log "ERROR: missing $REPLAY_SUITES_FILE; it lists the suites the replay pass runs" >&2
    exit 1
  fi
  while IFS= read -r row; do
    faults="$(replay_row_faults "$row")"
    id="${row%%[[:space:]]*}"
    case " ${REPLAY_RUN_NAMES[*]-} " in *" $id "*|*" $id-part1 "*) faults="$id: two rows have this id" ;; esac
    if [ -n "$faults" ]; then
      log "ERROR: $REPLAY_SUITES_FILE: $faults" >&2
      exit 1
    fi
    # merge-gate=only: the gate tier runs the row only in the merge gate (local-build.sh --gate sets MERGE_GATE=true),
    # and only while local-build.sh's GATE_ANCHOR_REPLAY_PASS is on (owner order 2026-11-26: off); the nightly tier runs
    # it always.
    if [ "$tier" != nightly ] && [ "$(replay_field "$row" merge-gate | sed -n 1p)" = only ]; then
      [ "${MERGE_GATE:-false}" = true ] || continue
      if [ "${GATE_ANCHOR_REPLAY_PASS:-on}" != on ]; then
        log "ANCHOR REPLAY PASS OFF (owner 2026-11-26, v1 without Guides): turn on with GATE_ANCHOR_REPLAY_PASS=on in scripts/build/local-build.sh"
        continue
      fi
    fi
    suite="$(replay_field "$row" suite | sed -n 1p)"
    suite="${suite:-$id}"
    # unit=keep: the unit pass runs the suite too (its own, shorter selection of the same type).
    if [ "$(replay_field "$row" unit | sed -n 1p)" != keep ] && [ "${skipped#* $suite }" = "$skipped" ]; then
      REPLAY_SKIP_FLAGS+=("-skip-testing:ParentodoTests/$suite")
      skipped="$skipped$suite "
    fi
    env="$(replay_field "$row" env | tr '\n' ' ')"
    seconds="$(replay_field "$row" seconds | sed -n 1p)"
    limit="$(replay_field "$row" timeout | sed -n 1p)"
    parts=""
    if [ "$tier" = nightly ]; then
      [ -z "$(replay_field "$row" nightly-env)" ] || env="$(replay_field "$row" nightly-env | tr '\n' ' ')"
      parts="$(replay_field "$row" nightly-part)"
      n="$(replay_field "$row" nightly-seconds | sed -n 1p)"; seconds="${n:-$seconds}"
      n="$(replay_field "$row" nightly-timeout | sed -n 1p)"; limit="${n:-$limit}"
    fi
    [ -z "$limit" ] || limit="$(replay_limit_for_host "$limit")"
    n=0
    for part in ${parts:-whole}; do
      n=$((n + 1))
      if [ -z "$parts" ]; then
        REPLAY_RUN_NAMES+=("$id")
        REPLAY_RUN_ENVS+=("$env")
      else
        REPLAY_RUN_NAMES+=("$id-part$n")
        REPLAY_RUN_ENVS+=("$env$(printf '%s' "$part" | tr ',' ' ')")
      fi
      REPLAY_RUN_ROWS+=("$row")
      REPLAY_RUN_SUITES+=("$suite")
      REPLAY_RUN_SECONDS+=("$seconds")
      REPLAY_RUN_LIMITS+=("$limit")
    done
  done < <(replay_rows)
}
