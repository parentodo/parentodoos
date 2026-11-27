#!/bin/bash
# Sourced by checks-scripts.sh, and read by scripts/verify/red-fixtures.js, so preflight's check_script_tests and the
# red-fixture proof share one list of the script tests the gate runs.
# script_test_files <root>: every scripts/**/*.test.js and parentodo-ios/scripts/**/*.test.js under <root>, one per
# line, sorted. When find fails under a folder it prints that folder alone and returns 1.
script_test_files() {
  local root="$1" dir listing files=""
  for dir in scripts parentodo-ios/scripts; do
    [ -d "$root/$dir" ] || continue
    if ! listing="$(cd "$root" && find "$dir" -name '*.test.js' -not -path '*/node_modules/*' 2>/dev/null)"; then
      printf '%s\n' "$dir"
      return 1
    fi
    files+="$listing"$'\n'
  done
  printf '%s\n' "$files" | sed '/^$/d' | sort
}
