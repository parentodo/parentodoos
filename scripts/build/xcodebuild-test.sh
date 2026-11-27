#!/bin/bash
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
source "$SCRIPT_DIR/lib/ui-test-lock.sh"
source "$SCRIPT_DIR/lib/m4-simulator.sh"
REPO_TOPLEVEL="$(git -C "$SCRIPT_DIR" rev-parse --show-toplevel 2>/dev/null)"
if [ -z "$REPO_TOPLEVEL" ]; then REPO_TOPLEVEL="$(cd "$SCRIPT_DIR/../.." && pwd)"; fi
TESTS_DIR="$REPO_TOPLEVEL/parentodo-ios/ParentodoTests"
UITESTS_DIR="$REPO_TOPLEVEL/parentodo-ios/ParentodoUITests"

usage() {
  cat <<'EOF'
usage:
  xcodebuild-test.sh build -derivedDataPath <path> -destination <dest> [-scheme Parentodo|ParentodoUITests] [-- extra xcodebuild args]
  xcodebuild-test.sh test  -derivedDataPath <path> -destination <dest> -only-testing:Target/Suite [...] [-- extra xcodebuild args]
  xcodebuild-test.sh check -only-testing:Target/Suite [...]
  xcodebuild-test.sh -destination <dest> -derivedDataPath <path> -only-testing:Target/Suite [...] -- [extra xcodebuild args]

build runs build-for-testing once and records worktree, HEAD, a source digest and a build-argument digest in
<path>/build-once/<Scheme>.record. A second build of the same source and arguments prints BUILD=reused and does not call
xcodebuild; a destination counts only by platform. A build that calls xcodebuild drops every scheme's record in <path>,
because both schemes write the same app. test runs test-without-building against that build and
exits 6 when no build is recorded or the source changed since. Several test runs may share one build; each gets its own RUN_DIR,
result bundle and xctestrun copy (PARENTODO_EMULATOR_PORT_OFFSET is written into the copy). Build settings (KEY=VALUE) belong to
build. PARENTODO_TEST_PASS_DERIVED_DATA_PATH=1 also passes -derivedDataPath to test-without-building. check only validates
the selectors (no build, destination or simulator); run it before a wrapper that waits for a simulator. A suite list passed
as one word (whitespace inside a selector) exits 4 with an array example.

The legacy form (no mode word) builds and tests in one xcodebuild test call. Every mode validates -only-testing suites against the
real test type names, and fails the run when the log reports zero executed tests. Exit 2 usage, 3 DerivedData in use by a build or a merge gate holds this Mac (GATE-HOLD),
4 selector matched no type, 5 zero tests ran, 6 no usable build (missing, stale, or changed during the run).
EOF
}

mode=legacy
case "${1:-}" in build|test|check) mode="$1"; shift ;; esac

selectors=()
xcode_args=()
prev=""
while [ $# -gt 0 ]; do
  if [[ "$1" =~ [[:space:]] ]] && [[ "$1" =~ (-only-testing:|ParentodoTests/|ParentodoUITests/) ]]; then
    {
      echo "xcodebuild-test: '$1' is a suite list passed as one word; nothing was run."
      echo "  Pass one -only-testing per suite as separate arguments. In zsh, \$sel does not split; use an array:"
      echo "    sel=(-only-testing:ParentodoTests/ASuite -only-testing:ParentodoTests/BSuite)"
      echo "    xcodebuild-test.sh test ... \"\${sel[@]}\""
      echo "  Check a list before taking a simulator: xcodebuild-test.sh check \"\${sel[@]}\""
    } >&2
    exit 4
  fi
  case "$1" in
    -only-testing:*) selectors+=("${1#-only-testing:}"); xcode_args+=("$1") ;;
    --) shift; continue ;;
    -h|--help) usage; exit 0 ;;
    *)
      if [ "$mode" = test ] && [ "$prev" != "-destination" ] && [[ "$1" =~ ^[A-Za-z_][A-Za-z0-9_]*= ]]; then
        echo "xcodebuild-test: '$1' is a build setting; it does nothing at test time. Set it when you run: xcodebuild-test.sh build" >&2
        exit 2
      fi
      xcode_args+=("$1") ;;
  esac
  prev="$1"
  shift
done

types_in() { grep -rhoE '^(@[^ ].* )?(struct|final class|class) [A-Za-z_][A-Za-z0-9_]*' "$1" 2>/dev/null | awk '{print $NF}' | sort -u; }

# Sets ui_run. Exits 2 or 4 on a bad selector list.
validate_selectors() {
  if [ ${#selectors[@]} -eq 0 ]; then
    echo "xcodebuild-test: pass at least one -only-testing:Target/Suite; a full-suite run belongs to local-build.sh" >&2
    exit 2
  fi
  unit_types="$(types_in "$TESTS_DIR")"
  [ -n "$unit_types" ] || { echo "xcodebuild-test: no test types found under $TESTS_DIR" >&2; exit 2; }
  ui_types="$(types_in "$UITESTS_DIR")"
  missing=0
  ui_run=false
  for selector in "${selectors[@]}"; do
    case "$selector" in
      */*) target="${selector%%/*}"; suite="${selector#*/}"; suite="${suite%%/*}" ;;
      *) target=ParentodoTests; suite="$selector" ;;
    esac
    case "$target" in
      ParentodoTests) type_names="$unit_types" ;;
      ParentodoUITests) type_names="$ui_types"; ui_run=true ;;
      *)
        echo "xcodebuild-test: '$target' is not a test target; expected ParentodoTests or ParentodoUITests." >&2
        missing=1
        continue
        ;;
    esac
    if [ -z "$suite" ]; then
      echo "xcodebuild-test: '$target/' names no suite; a selector needs a struct/class name after the target." >&2
      missing=1
      continue
    fi
    if ! grep -qx "$suite" <<<"$type_names"; then
      echo "xcodebuild-test: '$suite' matches no test type under $target." >&2
      echo "  Selectors take a struct/class name, not a file name." >&2
      case_insensitive="$(grep -ix "$suite" <<<"$type_names" || true)"
      [ -n "$case_insensitive" ] && echo "  Did you mean: $case_insensitive" >&2
      close="$(grep -i "$(sed 's/Tests$//' <<<"$suite" | cut -c1-6)" <<<"$type_names" | sed -n '1,5p' | tr '\n' ' ')"
      [ -n "$close" ] && echo "  Near misses: $close" >&2
      missing=1
    fi
  done
  [ "$missing" -eq 0 ] || exit 4
}

if [ "$mode" = build ]; then
  if [ ${#selectors[@]} -gt 0 ]; then
    echo "xcodebuild-test: build takes no -only-testing; selectors belong to test" >&2
    exit 2
  fi
  ui_run=false
else
  validate_selectors
fi
if [ "$mode" = check ]; then
  echo "SELECTORS=ok COUNT=${#selectors[@]}"
  exit 0
fi
[ ! -f "$SCRIPT_DIR/lib"/gate-hold-check.sh ] || { PARENTODO_DEV_LOCK_HOLD_PASSED="$(bash "$SCRIPT_DIR/lib"/gate-hold-check.sh --pass $$)" || exit $?; export PARENTODO_DEV_LOCK_HOLD_PASSED; }
dd_path=""
has_project=0
has_scheme=0
scheme_arg=""
destination=""
destination_count=0
destinations=()
for ((i = 0; i < ${#xcode_args[@]}; i++)); do
  [ "${xcode_args[$i]}" = "-derivedDataPath" ] && dd_path="${xcode_args[$((i + 1))]:-}"
  [ "${xcode_args[$i]}" = "-project" ] && has_project=1
  if [ "${xcode_args[$i]}" = "-scheme" ]; then has_scheme=1; scheme_arg="${xcode_args[$((i + 1))]:-}"; fi
  if [ "${xcode_args[$i]}" = "-destination" ]; then
    destination="${xcode_args[$((i + 1))]:-}"
    destination_count=$((destination_count + 1))
    destinations+=("$destination")
  fi
done
for d in ${destinations[@]+"${destinations[@]}"}; do
  m4_destination xcodebuild-test "$d" || exit 2
done
scheme="$scheme_arg"
[ -n "$scheme" ] || scheme="$([ "$ui_run" = true ] && echo ParentodoUITests || echo Parentodo)"

if [ "$mode" != legacy ]; then
  [ -n "$dd_path" ] || { echo "xcodebuild-test: $mode needs -derivedDataPath" >&2; exit 2; }
  [ -n "$destination" ] || { echo "xcodebuild-test: $mode needs -destination" >&2; exit 2; }
fi

# True when a live xcodebuild runs on $1. $2=1 ignores test-without-building runs, which only read the products.
dd_is_busy() {
  local busy
  busy="$(ps -axww -o command= | dd="$1" skip="$2" awk 'BEGIN { dd = ENVIRON["dd"]; skip = ENVIRON["skip"] }
    $1 !~ /(^|\/)xcodebuild$/ { next }
    skip == "1" && / test-without-building( |$)/ { next }
    { for (i = 2; i < NF; i++) if ($i == "-derivedDataPath" && $(i + 1) == dd) found = 1 }
    END { print found + 0 }')"
  [ "$busy" = 1 ]
}

cleanup_files=()
simulator=""
ui_locked=false
cleanup() {
  [ "$ui_locked" = true ] && ui_test_lock_release "$simulator"
  [ ${#cleanup_files[@]} -gt 0 ] && rm -f "${cleanup_files[@]}"
  return 0
}
trap cleanup EXIT

# UI runs take the per-simulator lock and a fixed non-parallel shape. Unit runs against id= destinations get a sim-guard prepare.
prepare_destination() {
  if [ "$ui_run" = true ]; then
    [ "$destination_count" -eq 1 ] || { echo "xcodebuild-test: UI tests need exactly one iPhone 12-type or iPhone Duo simulator destination (platform=iOS Simulator,id=<udid>)" >&2; exit 2; }
    simulator="$(node "$SCRIPT_DIR/ui-test-simulator.js" destination "$destination")" || exit 2
    ui_test_lock_acquire "$simulator" "xcodebuild-test" || exit 2
    ui_locked=true
    node "$SCRIPT_DIR/ui-test-simulator.js" prepare "$simulator" || exit 2
    xcode_args+=(-parallel-testing-enabled NO -maximum-concurrent-test-simulator-destinations 1)
  elif [[ "$destination" == *"platform=iOS Simulator"* ]]; then
    simulator=""
    IFS=',' read -r -a destination_fields <<< "$destination"
    for field in "${destination_fields[@]}"; do
      [[ "$field" == id=* ]] && simulator="${field#id=}"
    done
    if [ -n "$simulator" ]; then
      bash "$SCRIPT_DIR/sim-guard.sh" prepare "$simulator" || exit 1
    fi
  fi
}

# A mixed target prints two summaries in one log: the Swift Testing one ('Test run with N tests') before the
# XCTest one ('Executed N tests'). Taking the last match read a passing @Suite as zero executed and exited 5.
count_of() { local pattern="$1" n; n="$(grep -aoE "$pattern" "$log" | tail -1 | grep -oE '[0-9]+')"; printf '%s' "${n:-0}"; }
# $1 = xcodebuild exit status. Reads $log, exits.
finish_run() {
  local status="$1" executed
  executed=$(( $(count_of 'Executed [0-9]+ tests?') + $(count_of 'Test run with [0-9]+ tests?') ))
  if [ "$executed" -eq 0 ]; then
    if ! grep -aE 'Executed [0-9]+ tests?|Test run with [0-9]+ tests?' "$log" >/dev/null; then
      echo "xcodebuild-test: the log reports no executed-test count, so this run proves nothing (xcodebuild exit $status)" >&2
    else
      echo "xcodebuild-test: 0 tests executed; the selector matched nothing. xcodebuild exit $status" >&2
    fi
    [ "$mode" = legacy ] && rm -f "$log"
    exit 5
  fi
  echo "EXECUTED=$executed RESULT=$([ "$status" -eq 0 ] && echo pass || echo fail)"
  [ "$mode" = legacy ] && rm -f "$log"
  exit "$status"
}

# Digest of the source state: tracked changes vs HEAD plus untracked files under parentodo-ios. Read-only, no index writes.
snapshot_tree() {
  (
    cd "$REPO_TOPLEVEL" || exit 1
    git diff HEAD --binary --no-ext-diff --no-color || exit 1
    git ls-files --others --exclude-standard -- parentodo-ios | while IFS= read -r f; do
      printf '%s ' "$f"
      shasum -a 256 -- "$f"
    done
  ) | shasum -a 256 | awk '{print $1}'
}

# Digest of the build arguments. A destination counts only by platform: products are per SDK, not per device.
build_args_digest() {
  local arg prev=""
  for arg in "${xcode_args[@]}"; do
    if [ "$prev" = "-destination" ]; then
      arg="$(tr ',' '\n' <<<"$arg" | grep '^platform=' || true)"
    fi
    printf '%s\0' "$arg"
    prev="$arg"
  done | shasum -a 256 | awk '{print $1}'
}

record_dir="$dd_path/build-once"
record="$record_dir/$scheme.record"
rec() { sed -n "s/^$1=//p" "$record" 2>/dev/null | sed -n 1p; }

if [ "$mode" = legacy ]; then
  [ "$has_project" -eq 1 ] || xcode_args=(-project "$REPO_TOPLEVEL/parentodo-ios/Parentodo.xcodeproj" "${xcode_args[@]}")
  [ "$has_scheme" -eq 1 ] || xcode_args=(-scheme "$scheme" "${xcode_args[@]}")
  if [ -n "$dd_path" ] && [ -d "$dd_path/Build/Intermediates.noindex/XCBuildData" ]; then
    holder="$(pgrep -f -- "derivedDataPath $dd_path" | sed -n 1p)"
    if [ -n "$holder" ]; then
      echo "xcodebuild-test: $dd_path is in use by pid $holder; a second build on one DerivedData locks build.db" >&2
      exit 3
    fi
  fi
  prepare_destination
  # This build overwrites the products a build-once record describes.
  [ -n "$dd_path" ] && rm -f "${dd_path:?}/build-once/"*.record
  log="$(mktemp -t xcodebuild-test)"
  xcodebuild test "${xcode_args[@]}" 2>&1 | tee "$log"
  finish_run "${PIPESTATUS[0]}"
fi

worktree="$(cd "$REPO_TOPLEVEL" && pwd -P)"
head="$(git -C "$REPO_TOPLEVEL" rev-parse HEAD)" || exit 6
products="$dd_path/Build/Products"

if [ "$mode" = build ]; then
  [ "$has_project" -eq 1 ] || xcode_args=(-project "$REPO_TOPLEVEL/parentodo-ios/Parentodo.xcodeproj" "${xcode_args[@]}")
  [ "$has_scheme" -eq 1 ] || xcode_args=(-scheme "$scheme" "${xcode_args[@]}")
  tree="$(snapshot_tree)" || exit 6
  args="$(build_args_digest)"
  if [ -f "$record" ] && [ "$(rec worktree)" = "$worktree" ] && [ "$(rec head)" = "$head" ] && [ "$(rec tree)" = "$tree" ] \
    && [ "$(rec args)" = "$args" ] && [ -f "$products/$(rec xctestrun)" ]; then
    echo "BUILD=reused XCTESTRUN=$products/$(rec xctestrun)"
    exit 0
  fi
  if dd_is_busy "$dd_path" 0; then
    echo "xcodebuild-test: $dd_path is in use by a live xcodebuild; a second build on one DerivedData locks build.db" >&2
    exit 3
  fi
  # Both schemes build the same Debug-iphonesimulator/Parentodo.app, so this build invalidates every scheme's record.
  rm -f "$record_dir/"*.record
  run_dir="$(mktemp -d "${TMPDIR:-/tmp}/xcodebuild-test.XXXXXX")"
  log="$run_dir/xcodebuild.log"
  echo "RUN_DIR=$run_dir LOG=$log"
  mkdir -p "$products"
  touch "$run_dir/marker"
  xcodebuild build-for-testing "${xcode_args[@]}" 2>&1 | tee "$log"
  status=${PIPESTATUS[0]}
  [ "$status" -eq 0 ] || exit "$status"
  xctestrun="$(find "$products" -maxdepth 1 -name "${scheme}_*.xctestrun" -newer "$run_dir/marker" -exec ls -t {} + 2>/dev/null | sed -n 1p)"
  [ -n "$xctestrun" ] || { echo "xcodebuild-test: build produced no $scheme xctestrun under $products" >&2; exit 6; }
  if [ "$(git -C "$REPO_TOPLEVEL" rev-parse HEAD)" != "$head" ] || [ "$(snapshot_tree)" != "$tree" ]; then
    echo "xcodebuild-test: the tree changed during the build; not recorded" >&2
    exit 6
  fi
  mkdir -p "$record_dir"
  {
    echo "build_id=$(date +%s)-$$"
    echo "worktree=$worktree"
    echo "head=$head"
    echo "tree=$tree"
    echo "args=$args"
    echo "scheme=$scheme"
    echo "xctestrun=$(basename "$xctestrun")"
    echo "built_at=$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  } > "$record.tmp.$$"
  mv "$record.tmp.$$" "$record"
  echo "BUILD=built XCTESTRUN=$xctestrun RECORD=$record"
  exit 0
fi

# mode = test
stale() {
  echo "xcodebuild-test: STALE=$1: $2" >&2
  echo "  rebuild with: xcodebuild-test.sh build -derivedDataPath $dd_path -destination '$destination'" >&2
  exit 6
}
[ -f "$record" ] || { echo "xcodebuild-test: no build recorded for $scheme in $dd_path; run: xcodebuild-test.sh build -derivedDataPath $dd_path -destination '$destination'" >&2; exit 6; }
[ "$(rec worktree)" = "$worktree" ] || stale worktree "built in $(rec worktree), running in $worktree"
[ "$(rec head)" = "$head" ] || stale head "built at $(rec head), HEAD is now $head"
[ "$(rec tree)" = "$(snapshot_tree)" ] || stale tree "the working tree differs from the built source (built at HEAD $(rec head))"
[ -f "$products/$(rec xctestrun)" ] || stale xctestrun "$products/$(rec xctestrun) is missing"
if dd_is_busy "$dd_path" 1; then
  echo "xcodebuild-test: a live build is rewriting $dd_path; wait for it, then retry" >&2
  exit 3
fi
build_id="$(rec build_id)"

prepare_destination

run_dir="$(mktemp -d "${TMPDIR:-/tmp}/xcodebuild-test.XXXXXX")"
log="$run_dir/xcodebuild.log"
result_bundle="$run_dir/Result.xcresult"
run_xctestrun="$products/run-$(basename "$run_dir").xctestrun"
cleanup_files+=("$run_xctestrun")
cp "$products/$(rec xctestrun)" "$run_xctestrun" || exit 6

# Sets $2=$3 in both environment dicts of every test target (format v2 configurations, or v1 top-level targets).
plist_set_env() {
  local file="$1" key="$2" value="$3" pb=/usr/libexec/PlistBuddy i j target
  set_in() {
    "$pb" -c "Add :$1 dict" "$file" >/dev/null 2>&1
    "$pb" -c "Set :$1:$key $value" "$file" >/dev/null 2>&1 || "$pb" -c "Add :$1:$key string $value" "$file"
  }
  if "$pb" -c "Print :TestConfigurations" "$file" >/dev/null 2>&1; then
    i=0
    while "$pb" -c "Print :TestConfigurations:$i" "$file" >/dev/null 2>&1; do
      j=0
      while "$pb" -c "Print :TestConfigurations:$i:TestTargets:$j" "$file" >/dev/null 2>&1; do
        set_in "TestConfigurations:$i:TestTargets:$j:EnvironmentVariables"
        set_in "TestConfigurations:$i:TestTargets:$j:TestingEnvironmentVariables"
        j=$((j + 1))
      done
      i=$((i + 1))
    done
  else
    "$pb" -c "Print" "$file" | sed -n 's/^    \([A-Za-z0-9_.-]*\) = Dict {$/\1/p' | grep -vx '__xctestrun_metadata__' | while IFS= read -r target; do
      set_in "$target:EnvironmentVariables"
      set_in "$target:TestingEnvironmentVariables"
    done
  fi
}
if [ -n "${PARENTODO_EMULATOR_PORT_OFFSET:-}" ]; then
  plist_set_env "$run_xctestrun" PARENTODO_EMULATOR_PORT_OFFSET "$PARENTODO_EMULATOR_PORT_OFFSET" || exit 6
fi

# -xctestrun cannot be combined with -project or -scheme. -derivedDataPath is opt-in because concurrent runs might contend on its state.
twb_args=(-xctestrun "$run_xctestrun")
skip_next=false
for ((i = 0; i < ${#xcode_args[@]}; i++)); do
  if [ "$skip_next" = true ]; then skip_next=false; continue; fi
  case "${xcode_args[$i]}" in
    -scheme|-project) skip_next=true ;;
    -derivedDataPath)
      skip_next=true
      [ "${PARENTODO_TEST_PASS_DERIVED_DATA_PATH:-0}" = 1 ] && twb_args+=(-derivedDataPath "$dd_path")
      ;;
    -resultBundlePath) skip_next=true; result_bundle="${xcode_args[$((i + 1))]:-}" ;;
    *) twb_args+=("${xcode_args[$i]}") ;;
  esac
done
twb_args+=(-resultBundlePath "$result_bundle")

echo "RUN_DIR=$run_dir LOG=$log RESULT_BUNDLE=$result_bundle"
xcodebuild test-without-building "${twb_args[@]}" 2>&1 | tee "$log"
status=${PIPESTATUS[0]}
if [ "$(rec build_id)" != "$build_id" ]; then
  echo "xcodebuild-test: the build changed during this run; result discarded. Rerun the test." >&2
  exit 6
fi
finish_run "$status"
