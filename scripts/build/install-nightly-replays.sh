#!/bin/bash
# Installs (or removes) the launchd agent that runs the nightly replays at 03:30 every day.
#   scripts/build/install-nightly-replays.sh              render scripts/build/nightly-replays.plist for this Mac, put it in
#                                                         ~/Library/LaunchAgents and load it (a second run reloads it)
#   scripts/build/install-nightly-replays.sh --dry-run    print the rendered plist and the commands; change nothing
#   scripts/build/install-nightly-replays.sh --uninstall  unload the agent and remove the plist (also with --dry-run)
# The agent runs scripts/build/nightly-replays-job.sh of the checkout that holds this script, so run it from the
# checkout that stays (not a lane worktree that will be removed).
#   PARENTODO_LAUNCH_AGENTS_DIR  (~/Library/LaunchAgents)   PARENTODO_LAUNCHCTL  (launchctl)
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_DIR="$(cd "$SCRIPT_DIR/../.." && pwd -P)"
source "$SCRIPT_DIR/build-paths.sh"

LABEL="local.parentodo.nightly-replays"
AGENTS_DIR="${PARENTODO_LAUNCH_AGENTS_DIR:-$HOME/Library/LaunchAgents}"
LAUNCHCTL="${PARENTODO_LAUNCHCTL:-launchctl}"
TARGET="$AGENTS_DIR/$LABEL.plist"
DOMAIN="gui/$(id -u)"

dry=0
uninstall=0
for arg in "$@"; do
  case "$arg" in
    --dry-run) dry=1 ;;
    --uninstall) uninstall=1 ;;
    *) echo "usage: install-nightly-replays.sh [--dry-run] [--uninstall]" >&2; exit 2 ;;
  esac
done

# The launchd log goes where nightly-replays.sh keeps its own logs (build-paths.sh decides the volume).
if build_path_volume_usable "$BUILD_PATH_VOLUME_ROOT"; then
  LOG_DIR="${BUILD_PATH_VOLUME_ROOT%/}/Work/nightly-replays"
else
  LOG_DIR="$HOME/parentodo-nightly-replays"
fi

xml() { local s="$1"; s="${s//&/&amp;}"; s="${s//</&lt;}"; printf '%s' "${s//>/&gt;}"; }

render() {
  local text
  text="$(cat "$SCRIPT_DIR/nightly-replays.plist")"
  text="${text//@REPO@/$(xml "$REPO_DIR")}"
  text="${text//@HOME@/$(xml "$HOME")}"
  text="${text//@LOG_DIR@/$(xml "$LOG_DIR")}"
  printf '%s\n' "$text"
}

# step <command...>: print it in a dry run, run it otherwise. A bootout of an agent that is not loaded may fail.
step() {
  if [ "$dry" = 1 ]; then echo "+ $*"; else "$@"; fi
}
bootout() {
  if [ "$dry" = 1 ]; then echo "+ $LAUNCHCTL bootout $DOMAIN/$LABEL"; else "$LAUNCHCTL" bootout "$DOMAIN/$LABEL" 2>/dev/null || true; fi
}

if [ "$uninstall" = 1 ]; then
  bootout
  step rm -f "$TARGET"
  [ "$dry" = 1 ] || echo "removed $TARGET"
  exit 0
fi

if [ "$dry" = 1 ]; then
  render
  echo "+ mkdir -p $AGENTS_DIR $LOG_DIR"
  echo "+ write $TARGET"
else
  mkdir -p "$AGENTS_DIR" "$LOG_DIR"
  render > "$TARGET.tmp"
  if command -v plutil >/dev/null 2>&1; then plutil -lint "$TARGET.tmp" >/dev/null || { rm -f "$TARGET.tmp"; echo "INSTALL-NIGHTLY: the rendered plist is not valid at scripts/build/install-nightly-replays.sh:$LINENO. Fix: check scripts/build/nightly-replays.plist." >&2; exit 1; }; fi
  mv -f "$TARGET.tmp" "$TARGET"
fi
bootout
step "$LAUNCHCTL" bootstrap "$DOMAIN" "$TARGET"
[ "$dry" = 1 ] || echo "installed $TARGET (daily 03:30; result: <build volume>/Work/lanes/nightly-replays/latest.txt)"
