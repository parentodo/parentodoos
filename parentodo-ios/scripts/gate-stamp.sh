#!/bin/bash
# Run a build gate only when its inputs changed since the last passing run.
#
# Usage:
#   scripts/gate-stamp.sh run <name> <path>... -- <command> [args...]
#
# <path> is a file or a directory; directories are read recursively in sorted order.
# The stamp records the gate command and the inputs that produced the last passing
# verdict, so a failing gate keeps re-running and editing the command re-runs it too.
# A listed path that does not exist aborts instead of being skipped: a stamp that
# ignored a missing input would freeze the gate for good.
# Stamps live in $DERIVED_FILE_DIR, so a fresh DerivedData runs every gate once.
#
# Why the phases set basedOnDependencyAnalysis: false: a directory listed in inputFiles keeps its
# mtime when a file inside it changes, so Xcode's dependency analysis would skip the phase. The
# [Lint] SwiftLint and [Arch] Detect Test-Only Symbols phases therefore run every build, and this
# script decides freshness.

set -euo pipefail

: "${DERIVED_FILE_DIR:?DERIVED_FILE_DIR is required}"

usage() {
  echo "usage: gate-stamp.sh run <name> <path>... -- <command> [args...]" >&2
  exit 2
}

[ "${1:-}" = "run" ] || usage
shift

name="${1:-}"
[ -n "$name" ] || usage
shift
case "$name" in
  *[!A-Za-z0-9._-]*) echo "gate-stamp: invalid gate name: $name" >&2; exit 2 ;;
esac

inputs=()
while [ "$#" -gt 0 ] && [ "$1" != "--" ]; do
  inputs+=("$1")
  shift
done
[ "${1:-}" = "--" ] && shift
[ "${#inputs[@]}" -gt 0 ] || usage
[ "$#" -gt 0 ] || usage

command_line=("$@")

signature() {
  local path
  printf 'cmd:%s\n' "${command_line[@]}"
  for path in "${inputs[@]}"; do
    if [ -d "$path" ]; then
      find "$path" -type f -print0 | LC_ALL=C sort -z | xargs -0 cat
    elif [ -f "$path" ]; then
      cat "$path"
    else
      echo "gate-stamp: missing input: $path" >&2
      return 1
    fi
  done
}

stamp="$DERIVED_FILE_DIR/gate-$name.stamp"
current="$(signature | shasum | cut -d' ' -f1)"

if [ -f "$stamp" ] && [ "$(cat "$stamp")" = "$current" ]; then
  echo "note: [gate] $name: inputs unchanged, skipped"
  exit 0
fi

echo "note: [gate] $name: running"
"$@"
printf '%s\n' "$current" > "$stamp"
