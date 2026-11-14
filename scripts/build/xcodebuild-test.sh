#!/bin/bash
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_TOPLEVEL="$(git -C "$SCRIPT_DIR" rev-parse --show-toplevel 2>/dev/null)"
if [ -z "$REPO_TOPLEVEL" ]; then REPO_TOPLEVEL="$(cd "$SCRIPT_DIR/../.." && pwd)"; fi
TESTS_DIR="$REPO_TOPLEVEL/parentodo-ios/ParentodoTests"
UITESTS_DIR="$REPO_TOPLEVEL/parentodo-ios/ParentodoUITests"

usage() {
  cat <<'EOF'
usage: xcodebuild-test.sh -destination <dest> -derivedDataPath <path> -only-testing:Target/Suite [...] -- [extra xcodebuild args]

Target is ParentodoTests or ParentodoUITests. Validates every -only-testing suite against the real test type names before building, refuses a
DerivedData path that a live xcodebuild is already using, and fails the run when the log reports
zero executed tests. Exit 4 means the selector matched no type, exit 5 means zero tests ran.
EOF
}

selectors=()
xcode_args=()
while [ $# -gt 0 ]; do
  case "$1" in
    -only-testing:*) selectors+=("${1#-only-testing:}"); xcode_args+=("$1") ;;
    --) shift; continue ;;
    -h|--help) usage; exit 0 ;;
    *) xcode_args+=("$1") ;;
  esac
  shift
done

if [ ${#selectors[@]} -eq 0 ]; then
  echo "xcodebuild-test: pass at least one -only-testing:Target/Suite; a full-suite run belongs to local-build.sh" >&2
  exit 2
fi

types_in() { grep -rhoE '^(struct|final class|class) [A-Za-z_][A-Za-z0-9_]*' "$1" 2>/dev/null | awk '{print $NF}' | sort -u; }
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
    close="$(grep -i "$(sed 's/Tests$//' <<<"$suite" | cut -c1-6)" <<<"$type_names" | head -5 | tr '\n' ' ')"
    [ -n "$close" ] && echo "  Near misses: $close" >&2
    missing=1
  fi
done
[ "$missing" -eq 0 ] || exit 4

dd_path=""
has_project=0
has_scheme=0
destination=""
destination_count=0
for ((i = 0; i < ${#xcode_args[@]}; i++)); do
  [ "${xcode_args[$i]}" = "-derivedDataPath" ] && dd_path="${xcode_args[$((i + 1))]:-}"
  [ "${xcode_args[$i]}" = "-project" ] && has_project=1
  [ "${xcode_args[$i]}" = "-scheme" ] && has_scheme=1
  if [ "${xcode_args[$i]}" = "-destination" ]; then
    destination="${xcode_args[$((i + 1))]:-}"
    destination_count=$((destination_count + 1))
  fi
done
[ "$has_project" -eq 1 ] || xcode_args=(-project "$REPO_TOPLEVEL/parentodo-ios/Parentodo.xcodeproj" "${xcode_args[@]}")
[ "$has_scheme" -eq 1 ] || xcode_args=(-scheme "$([ "$ui_run" = true ] && echo ParentodoUITests || echo Parentodo)" "${xcode_args[@]}")
if [ -n "$dd_path" ] && [ -d "$dd_path/Build/Intermediates.noindex/XCBuildData" ]; then
  holder="$(pgrep -f -- "derivedDataPath $dd_path" | head -1)"
  if [ -n "$holder" ]; then
    echo "xcodebuild-test: $dd_path is in use by pid $holder; a second build on one DerivedData locks build.db" >&2
    exit 3
  fi
fi

if [ "$ui_run" = true ]; then
  [ "$destination_count" -eq 1 ] || { echo "xcodebuild-test: UI tests need exactly one iPhone 18 Pro destination" >&2; exit 2; }
  simulator="$(node "$SCRIPT_DIR/ui-test-simulator.js" destination "$destination")" || exit 2
  node "$SCRIPT_DIR/ui-test-simulator.js" prepare "$simulator" || exit 2
  xcode_args+=(-parallel-testing-enabled NO -maximum-concurrent-test-simulator-destinations 1)
  ui_lock="${TMPDIR:-/tmp}/parentodo-ui-test-$simulator"
  if ! mkdir "$ui_lock" 2>/dev/null; then
    ui_holder="$(cat "$ui_lock/pid" 2>/dev/null || true)"
    if [ -z "$ui_holder" ] || kill -0 "$ui_holder" 2>/dev/null; then
      echo "xcodebuild-test: another UI run owns $simulator${ui_holder:+ (pid $ui_holder)}" >&2
      exit 2
    fi
    rm -rf "$ui_lock"
    mkdir "$ui_lock" || { echo "xcodebuild-test: cannot lock $simulator" >&2; exit 2; }
  fi
  printf '%s\n' "$$" > "$ui_lock/pid"
  trap 'rm -rf "$ui_lock"' EXIT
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

log="$(mktemp -t xcodebuild-test)"
xcodebuild test "${xcode_args[@]}" 2>&1 | tee "$log"
status=${PIPESTATUS[0]}

# A mixed target prints two summaries in one log: the Swift Testing one ('Test run with N tests') before the
# XCTest one ('Executed N tests'). Taking the last match read a passing @Suite as zero executed and exited 5.
count_of() { local pattern="$1" n; n="$(grep -aoE "$pattern" "$log" | tail -1 | grep -oE '[0-9]+')"; printf '%s' "${n:-0}"; }
executed=$(( $(count_of 'Executed [0-9]+ tests?') + $(count_of 'Test run with [0-9]+ tests?') ))
if [ "$executed" -eq 0 ]; then
  if ! grep -qaE 'Executed [0-9]+ tests?|Test run with [0-9]+ tests?' "$log"; then
    echo "xcodebuild-test: the log reports no executed-test count, so this run proves nothing (xcodebuild exit $status)" >&2
  else
    echo "xcodebuild-test: 0 tests executed; the selector matched nothing. xcodebuild exit $status" >&2
  fi
  rm -f "$log"; exit 5
fi

echo "EXECUTED=$executed RESULT=$([ "$status" -eq 0 ] && echo pass || echo fail)"
rm -f "$log"
exit "$status"
