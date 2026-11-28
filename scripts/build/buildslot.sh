#!/bin/bash
# buildslot <command...>: run the command in a build-slot lease on the first free simulator of
# ~/.config/buildslot-sims (one UDID per line). PARENTODO_SIMULATOR_ID, when set, pins one simulator.
# A busy simulator is detected only from build-slot's own refusal before the command starts, so a
# command that fails is never run twice.
set -uo pipefail
case "$(basename "${1:-}")" in
  simlock|simpool) wrapper="$1"; shift; exec "$wrapper" "$0" "$@" ;;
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
    PARENTODO_SIMULATOR_ID="$s" PARENTODO_BUILD_SLOTS="${PARENTODO_BUILD_SLOTS:-${#all[@]}}" \
      "$root/scripts/build/build-slot.sh" run $nowait --keep-derived-data -- "$@" 2>&1 | tee "$log"
    rc=${PIPESTATUS[0]}
    if [ "$rc" = 2 ] && [ "$(wc -l < "$log")" -le 3 ] && { [ ! -s "$log" ] || grep -q -E '^build-slot: (simulator .* is already|.*already leased|all .*slots)' "$log"; }; then
      continue
    fi
    exit "$rc"
  done
  echo "buildslot: all ${#sims[@]} simulators busy; retry in 30 s" >&2; sleep 30
done
