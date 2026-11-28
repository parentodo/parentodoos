#!/bin/bash
# buildslot [--slots N] <command...>: run the command in a build-slot lease on the first free simulator of
# ~/.config/buildslot-sims (one UDID per line). PARENTODO_SIMULATOR_ID, when set, pins one simulator.
# build-slot.sh caps concurrent builds on the machine; --slots N raises that cap for this run only.
# A full machine or a busy simulator is detected only from build-slot's own refusal before the command
# starts, so a command that fails is never run twice. It retries every $BUILDSLOT_RETRY_SECONDS (30).
set -uo pipefail
slots=""
if [ "${1:-}" = --slots ]; then
  [ $# -ge 2 ] || { echo "buildslot: --slots needs a count" >&2; exit 2; }
  slots="$2"; shift 2
fi
retry="${BUILDSLOT_RETRY_SECONDS:-30}" # bound-ok: wait between tries of a full machine, limits no work
case "$(basename "${1:-}")" in
  simlock|simpool) wrapper="$1"; shift; exec "$wrapper" "$0" ${slots:+--slots} ${slots:+"$slots"} "$@" ;;
esac
root="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "buildslot: run inside a repo worktree" >&2; exit 2; }
read_sims() {
  all=(); while IFS= read -r line; do all+=("$line"); done < <(grep -v -E '^[[:space:]]*(#|$)' "$HOME/.config/buildslot-sims" 2>/dev/null)
  [ ${#all[@]} -gt 0 ] || { echo "buildslot: no simulators in ~/.config/buildslot-sims" >&2; exit 2; }
  if [ -n "${PARENTODO_SIMULATOR_ID:-}" ]; then sims=("$PARENTODO_SIMULATOR_ID"); else sims=("${all[@]}"); fi
}
nowait=""; grep -q -- '--no-wait' "$root/scripts/build/build-slot.sh" && nowait="--no-wait"
log="$(mktemp -t buildslot.XXXXXX)"; trap 'rm -f "$log"' EXIT
while :; do
  read_sims
  for s in "${sims[@]}"; do
    PARENTODO_SIMULATOR_ID="$s" \
      "$root/scripts/build/build-slot.sh" run $nowait ${slots:+--slots} ${slots:+"$slots"} --keep-derived-data -- "$@" 2>&1 | tee "$log"
    rc=${PIPESTATUS[0]}
    if [ "$rc" = 2 ] && [ "$(wc -l < "$log")" -le 3 ] && { [ ! -s "$log" ] || grep -q -E '^build-slot: (simulator .* is already|.*already leased|all .*slots|no free build slot)' "$log"; }; then
      continue
    fi
    exit "$rc"
  done
  echo "buildslot: no free build slot on all ${#sims[@]} simulators; retry in $retry s" >&2; sleep "$retry"
done
