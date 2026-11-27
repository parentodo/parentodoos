#!/bin/bash
# Prints one loud line on stderr when the last nightly verdict was red, and one when no verdict is fresh. A verdict is a
# night that ran: the PASS or FAIL line in last-verdict.txt. A SKIPPED night only rewrites latest.txt, so it neither
# hides a FAIL (it stays red until a later PASS) nor keeps the schedule looking alive. Always exits 0, so a hook or a
# gate never fails because of it.
#   NIGHTLY-RED: <verdict line>, or a verdict file without a PASS or FAIL line. Fix: read <log>, fix the suite; the next
#                PASS of scripts/build/nightly-replays-job.sh clears it (a run of nightly-replays.sh alone writes no verdict).
#   NIGHTLY-STALE: no verdict at all, or the newest is older than 48 h (PARENTODO_NIGHTLY_STALE_SECONDS)
# The files are written by scripts/build/nightly-replays-job.sh. Where: PARENTODO_NIGHTLY_LATEST_DIR, else the newest
# of <build volume>/Work/lanes/nightly-replays and ~/parentodo-nightly-replays/lanes. No git call, no mkdir.
set -euo pipefail
trap 'exit 0' ERR

if [ -n "${PARENTODO_NIGHTLY_LATEST_DIR:-}" ]; then
  candidates=("$PARENTODO_NIGHTLY_LATEST_DIR")
else
  candidates=("${PARENTODO_BUILD_VOLUME_ROOT:-/Volumes/Build}/Work/lanes/nightly-replays" "$HOME/parentodo-nightly-replays/lanes")
fi
mtime() { stat -f %m "$1" 2>/dev/null || stat -c %Y "$1"; }
FIX_SCHEDULE="Fix: run scripts/build/install-nightly-replays.sh, or check launchctl print gui/$(id -u)/local.parentodo.nightly-replays and the SKIPPED lines in latest.txt."
file="" newest=0
for dir in "${candidates[@]}"; do
  [ -f "$dir/last-verdict.txt" ] || continue
  m="$(mtime "$dir/last-verdict.txt")"
  if [ "$m" -gt "$newest" ]; then file="$dir/last-verdict.txt"; newest="$m"; fi
done
if [ -z "$file" ]; then
  echo "NIGHTLY-STALE: no nightly verdict (PASS or FAIL) in ${candidates[*]}, so the nightly replays never ran or every night skipped. $FIX_SCHEDULE" >&2
  exit 0
fi

line=""
{ read -r line < "$file"; } 2>/dev/null || true
status=""
[ -z "$line" ] || read -r _ status _ <<< "$line" || true
# Anything but a PASS line is red: an empty, garbled or unreadable verdict proves no green night.
if [ "$status" = FAIL ]; then
  log="${line##* log=}"
  [ "$log" != "$line" ] || log="the nightly log folder"
  echo "NIGHTLY-RED: $line. Fix: read $log and fix the failing replay suite; the next PASS of scripts/build/nightly-replays-job.sh (the 03:30 schedule, or run it by hand) clears this line." >&2
elif [ "$status" != PASS ]; then
  echo "NIGHTLY-RED: $file holds no PASS or FAIL line (${line:-empty or unreadable}). Fix: run scripts/build/nightly-replays-job.sh; its PASS rewrites the file." >&2
fi

age=$(($(date +%s) - newest))
if [ "$age" -ge "${PARENTODO_NIGHTLY_STALE_SECONDS:-172800}" ]; then
  echo "NIGHTLY-STALE: $file is $((age / 3600)) h old, so no nightly has run since. $FIX_SCHEDULE" >&2
fi
exit 0
