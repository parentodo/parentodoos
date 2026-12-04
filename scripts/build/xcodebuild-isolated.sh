#!/bin/bash
# Run xcodebuild with a DerivedData path isolated per worktree.
#
# Usage:
#   ./scripts/build/xcodebuild-isolated.sh build -project Parentodo.xcodeproj -scheme Parentodo
#   ./scripts/build/xcodebuild-isolated.sh --print-derived-data-path
#
# Path resolution: XCODEBUILD_DERIVED_DATA_PATH if set, else <derived data root>/wt-<worktree
# name> in a linked worktree (/Volumes/Build/DerivedData, or /tmp when that volume is
# unavailable), else parentodo-ios/.derivedData in the main checkout because
# .vscode/settings.json and buildServer.json point there.
# Exit 3 when a live xcodebuild already uses the resolved path: the second build
# blocks on that build.db until the first one exits.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_DIR="$(cd "$SCRIPT_DIR/../.." && pwd)"
source "$SCRIPT_DIR/build-paths.sh"

resolve_derived_data_path() {
  if [ -n "${XCODEBUILD_DERIVED_DATA_PATH:-}" ]; then
    printf '%s\n' "$XCODEBUILD_DERIVED_DATA_PATH"
    return 0
  fi
  local toplevel common main_repo
  toplevel="$(cd "$REPO_DIR" && git rev-parse --show-toplevel 2>/dev/null || true)"
  if [ -z "$toplevel" ]; then
    # Not a git checkout (a copied source tree): keep the historical in-repo path.
    printf '%s\n' "$REPO_DIR/parentodo-ios/.derivedData"
    return 0
  fi
  common="$(cd "$REPO_DIR" && git rev-parse --git-common-dir)"
  case "$common" in
    /*) ;;
    *) common="$REPO_DIR/$common" ;;
  esac
  main_repo="$(cd "$(dirname "$common")" && pwd -P)"
  if [ "$(cd "$toplevel" && pwd -P)" = "$main_repo" ]; then
    printf '%s\n' "$REPO_DIR/parentodo-ios/.derivedData"
  else
    printf '%s/wt-%s\n' "$(derived_data_root)" "$(basename "$toplevel")"
  fi
}

assert_path_free() {
  local raw="$1"
  local canonical="$2"
  local users
  users="$(ps -ww -axo pid=,command= | a="$raw" b="$canonical" awk 'BEGIN { a = ENVIRON["a"]; b = ENVIRON["b"] }
    $0 ~ /(^|[[:space:]\/])xcodebuild([[:space:]]|$)/ {
      for (i = 1; i < NF; i++) {
        if ($i == "-derivedDataPath") {
          v = $(i + 1)
          gsub(/"/, "", v)
          if (v == a || v == b) {
            print
            next
          }
        }
      }
    }')"
  if [ -z "$users" ]; then
    return 0
  fi
  echo "xcodebuild-isolated: REFUSED: a live build already uses $canonical" >&2
  printf '%s\n' "$users" | sed 's/^/  /' >&2
  echo "xcodebuild-isolated: run in another worktree, or set XCODEBUILD_DERIVED_DATA_PATH" >&2
  return 3
}

PRINT_ONLY=false
CALLER_PATH=""
ARGS=()
while [ $# -gt 0 ]; do
  case "$1" in
    --print-derived-data-path)
      PRINT_ONLY=true
      shift
      ;;
    -derivedDataPath)
      CALLER_PATH="${2:-}"
      ARGS+=("$1" "${2:-}")
      shift 2
      ;;
    *)
      ARGS+=("$1")
      shift
      ;;
  esac
done

PATH_TO_USE="${CALLER_PATH:-$(resolve_derived_data_path)}"
if [ "$PRINT_ONLY" = true ]; then
  printf '%s\n' "$PATH_TO_USE"
  exit 0
fi

if ! mkdir -p "$PATH_TO_USE"; then
  echo "xcodebuild-isolated: cannot create $PATH_TO_USE" >&2
  exit 1
fi
CANONICAL="$(cd "$PATH_TO_USE" && pwd -P)"

assert_path_free "$PATH_TO_USE" "$CANONICAL" || exit 3

# gate-stamp.sh skips a build phase on a stamp in DerivedData; the merge gate runs every phase.
if [ "${MERGE_GATE:-false}" = true ]; then
  remove_gate_stamps "$CANONICAL" || exit 1
fi

if [ -n "$CALLER_PATH" ]; then
  exec xcodebuild "${ARGS[@]+"${ARGS[@]}"}"
fi
exec xcodebuild -derivedDataPath "$CANONICAL" "${ARGS[@]+"${ARGS[@]}"}"
