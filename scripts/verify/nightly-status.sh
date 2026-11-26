#!/bin/bash
# Prints one loud line on stderr when the nightly replay run was red or the schedule is not running. Prints nothing
# for PASS, SKIPPED or a missing file. Always exits 0, so a hook or a gate never fails because of it.
#   NIGHTLY-RED: <latest.txt line>. Fix: read <log>, fix the failing replay suite, or rerun scripts/verify/nightly-replays.sh.
#   NIGHTLY-STALE: <file> is older than 48 h ... (PARENTODO_NIGHTLY_STALE_SECONDS)
# latest.txt is written by scripts/build/nightly-replays-job.sh. Where: PARENTODO_NIGHTLY_LATEST_DIR, else
# <build volume>/Work/lanes/nightly-replays, else ~/parentodo-nightly-replays/lanes. No git call, no mkdir.
set -euo pipefail
trap 'exit 0' ERR

if [ -n "${PARENTODO_NIGHTLY_LATEST_DIR:-}" ]; then
  candidates=("$PARENTODO_NIGHTLY_LATEST_DIR")
else
  candidates=("${PARENTODO_BUILD_VOLUME_ROOT:-/Volumes/Build}/Work/lanes/nightly-replays" "$HOME/parentodo-nightly-replays/lanes")
fi
file=""
for dir in "${candidates[@]}"; do
  if [ -f "$dir/latest.txt" ]; then file="$dir/latest.txt"; break; fi
done
[ -n "$file" ] || exit 0

line=""
read -r line < "$file" || true
[ -n "$line" ] || exit 0
read -r _ status _ <<< "$line" || true
if [ "$status" = FAIL ]; then
  log="${line##* log=}"
  [ "$log" != "$line" ] || log="the nightly log folder"
  echo "NIGHTLY-RED: $line. Fix: read $log, fix the failing replay suite, or rerun scripts/verify/nightly-replays.sh." >&2
fi

mtime="$(stat -f %m "$file" 2>/dev/null || stat -c %Y "$file")"
age=$(($(date +%s) - mtime))
if [ "$age" -ge "${PARENTODO_NIGHTLY_STALE_SECONDS:-172800}" ]; then
  echo "NIGHTLY-STALE: $file is $((age / 3600)) h old, so the nightly schedule is not running. Fix: run scripts/build/install-nightly-replays.sh, or check launchctl print gui/$(id -u)/local.parentodo.nightly-replays." >&2
fi
exit 0
