#!/usr/bin/env bash
# Runs a lane's heavy job in one of the check slots of the machine (scripts/build/lib/hook-slots.sh), the same slots
# pre-push takes for its checks. Not a git hook.
#   scripts/build/hook-slot.sh run --class long|short -- <command...>
# long: whole-tree work (run-checks.sh --all or --commit, TLC, a build). short: a small node run, a range.
# It waits while every slot of the class is busy and says who holds them, then runs the command with its stdin and
# gives back its exit code. The run ends with a line in the timing log of the clone it runs in (hook "slot:<class>",
# mode: the command's name; scripts/verify/hook-timing.js report reads it), or in the file PARENTODO_HOOK_TIMING_LOG
# names; outside a clone it logs nothing. A push inside the command takes no second slot.
set -uo pipefail

if [ $# -lt 5 ] || [ "$1" != run ] || [ "$2" != --class ] || { [ "$3" != long ] && [ "$3" != short ]; } || [ "$4" != -- ]; then
  echo "usage: scripts/build/hook-slot.sh run --class long|short -- <command...>" >&2
  exit 2
fi
class="$3"
shift 4
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/hook-slots.sh"
now() { perl -MTime::HiRes=time -e 'printf "%.2f", time'; }

began="$(now)"
hook_slot_take "$class" "$(git rev-parse --show-toplevel 2>/dev/null || pwd) ${1##*/}" hook-slot
status=0
PARENTODO_HOOK_SLOT_HELD="$class" "$@" 8>&- || status=$?
hook_slot_release

log="${PARENTODO_HOOK_TIMING_LOG:-}"
[ -n "$log" ] || { common="$(git rev-parse --path-format=absolute --git-common-dir 2>/dev/null)" && log="$common/parentodo-hook-timing.log"; }
if [ -n "$log" ]; then
  { printf '%s\tslot:%s\t-\t%s\t0\t%s\t%s\t%s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$class" "$(printf '%s' "${1##*/}" | tr '\t\n' '  ')" \
    "$(perl -e 'printf "%.2f", $ARGV[0] - $ARGV[1]' "$(now)" "$began")" "$HOOK_SLOT_WAITED" "$status" >>"$log"; } 2>/dev/null || true
fi
exit "$status"
