#!/bin/bash
# Single source of truth for build scratch directories.
#
# DerivedData and worktrees live on the Build volume when its target subdirectory is
# writable, else on local disk. The probe tests that subdirectory, not the volume root:
# /Volumes/Build can be root-owned while its jpark-owned children stay writable. The
# default volume must also be a different filesystem than /, because an unmounted
# /Volumes/Build still accepts mkdir and would silently fill the internal disk.
#
# Usage (CLI):
#   ./scripts/build/build-paths.sh derived-data-root   # /Volumes/Build/DerivedData or /tmp
#   ./scripts/build/build-paths.sh worktree-root       # /Volumes/Build/Worktrees or ~/parentodo-wt
# Usage (sourced): derived_data_root; worktree_root
#
# PARENTODO_BUILD_VOLUME_ROOT overrides the volume path (tests, another disk) and
# is trusted as written: no mount probe.

BUILD_PATH_VOLUME_ROOT="${PARENTODO_BUILD_VOLUME_ROOT:-/Volumes/Build}"

build_path_volume_usable() {
  local root="$1"
  [ -d "$root" ] || return 1
  if [ -n "${PARENTODO_BUILD_VOLUME_ROOT:-}" ]; then
    return 0
  fi
  [ "$(stat -f '%d' "$root" 2>/dev/null || true)" != "$(stat -f '%d' / 2>/dev/null || true)" ] || return 1
}

build_scratch_root() {
  local dir="${BUILD_PATH_VOLUME_ROOT%/}/$1"
  if build_path_volume_usable "$BUILD_PATH_VOLUME_ROOT" && mkdir -p "$dir" 2>/dev/null && [ -w "$dir" ]; then
    printf '%s\n' "$dir"
  else
    mkdir -p "$2" 2>/dev/null || true
    printf '%s\n' "$2"
  fi
}

derived_data_root() { build_scratch_root DerivedData /tmp; }

# -H: a symlinked Intermediates.noindex is still searched. A stamp that is a symlink goes too, since gate-stamp.sh
# reads through it. find -delete exits 0 when an unlink fails, so a second find proves none is left. Each find's own
# status counts: a caller that tests the result ("|| exit 1") turns set -e off in here, and a folder find cannot list
# hides its stamps from both.
remove_gate_stamps() {
  local intermediates="$1/Build/Intermediates.noindex" left status=0
  [ -d "$intermediates" ] || return 0
  find -H "$intermediates" -name 'gate-*.stamp' \( -type f -o -type l \) -delete || status=$?
  left="$(find -H "$intermediates" -name 'gate-*.stamp' \( -type f -o -type l \) -print)" || status=$?
  if [ "$status" -ne 0 ] || [ -n "$left" ]; then
    echo "remove_gate_stamps: could not remove the gate-stamp.sh stamps under $intermediates (find exit $status), so a gate build would skip on them: ${left:-a folder find cannot search}. Fix: make that folder readable and writable, or delete $1." >&2
    return 1
  fi
}

worktree_root() { build_scratch_root Worktrees "$HOME/parentodo-wt"; }

if [ "${BASH_SOURCE[0]}" = "$0" ]; then
  set -euo pipefail
  case "${1:-}" in
    derived-data-root) derived_data_root ;;
    worktree-root) worktree_root ;;
    --help|-h)
      printf 'usage: build-paths.sh <derived-data-root|worktree-root>\n'
      printf '  volume %s when it is a mounted writable disk, else /tmp and ~/parentodo-wt\n' \
        "$BUILD_PATH_VOLUME_ROOT"
      ;;
    *)
      echo "build-paths: expected --help, derived-data-root or worktree-root" >&2
      exit 4
      ;;
  esac
fi
