#!/bin/bash
# Emulator port layout shared by emulator-lib.sh and build-slot.sh. Sourced; not run directly.
# A suite at offset N listens on each base + N. Offset 0 is the default suite, which uses Firebase's own ports.
# Pure table lookups, no subprocesses: callers check offsets in loops.

EMU_PORT_BASES=(9099 8080 5001 4000 6400 6900 7400 9600 5500)  # auth firestore functions ui hub logging eventarc tasks firestore-ws
EMU_DEFAULT_PORTS=(9099 8080 5001 4000 4400 4500 9299 9499 9150)
EMU_OFFSET_MIN=10
EMU_OFFSET_STEP=10
# 190 keeps every base + offset below the next base and off the default suite's ports (200 put auth on 9299).
EMU_OFFSET_MAX=190
# WHATWG fetch bad ports: Node's fetch refuses them, so an emulator there fails every HTTP call.
EMU_BAD_PORTS=(1 7 9 11 13 15 17 19 20 21 22 23 25 37 42 43 53 69 77 79 87 95 101 102 103 104 109 110 111 113 115 117
  119 123 135 137 139 143 161 179 389 427 465 512 513 514 515 526 530 531 532 540 548 554 556 563 587 601 636 989 990 993
  995 1719 1720 1723 2049 3659 4045 4190 5060 5061 6000 6566 6665 6666 6667 6668 6669 6679 6697 10080)
_EMU_REFUSED_PORTS=" ${EMU_BAD_PORTS[*]} ${EMU_DEFAULT_PORTS[*]} "

emu_offset_usable() {
  local base
  for base in "${EMU_PORT_BASES[@]}"; do
    case "$_EMU_REFUSED_PORTS" in *" $((base + $1)) "*) return 1 ;; esac
  done
  return 0
}

EMU_USABLE_OFFSETS=()
for ((_emu_offset = EMU_OFFSET_MIN; _emu_offset <= EMU_OFFSET_MAX; _emu_offset += EMU_OFFSET_STEP)); do
  emu_offset_usable "$_emu_offset" && EMU_USABLE_OFFSETS+=("$_emu_offset")
done
unset _emu_offset

emu_usable_offsets() { printf '%s\n' "${EMU_USABLE_OFFSETS[*]}"; }

# A worktree's fallback offset: a stable pick among the usable ones. The primary checkout never offsets.
_emu_port_offset() {
  local slug="$1"
  if [ "$slug" = "parentodoos" ]; then
    printf '0'
    return 0
  fi
  printf '%s' "${EMU_USABLE_OFFSETS[$(( $(printf '%s' "$slug" | cksum | cut -d' ' -f1) % ${#EMU_USABLE_OFFSETS[@]} ))]}"
}

_emu_apply_ports() {
  EMU_AUTH_PORT=$((EMU_PORT_BASES[0] + EMU_PORT_OFFSET))
  EMU_FIRESTORE_PORT=$((EMU_PORT_BASES[1] + EMU_PORT_OFFSET))
  EMU_FUNCTIONS_PORT=$((EMU_PORT_BASES[2] + EMU_PORT_OFFSET))
  EMU_UI_PORT=$((EMU_PORT_BASES[3] + EMU_PORT_OFFSET))
  # Firebase's own defaults (hub 4400, logging 4500, eventarc 9299, tasks 9499, Firestore websocket 9150) are shared
  # by every suite, and eventarc has no fallback, so two suites starting together killed one.
  EMU_HUB_PORT=$((EMU_PORT_BASES[4] + EMU_PORT_OFFSET))
  EMU_LOGGING_PORT=$((EMU_PORT_BASES[5] + EMU_PORT_OFFSET))
  EMU_EVENTARC_PORT=$((EMU_PORT_BASES[6] + EMU_PORT_OFFSET))
  EMU_TASKS_PORT=$((EMU_PORT_BASES[7] + EMU_PORT_OFFSET))
  EMU_FIRESTORE_WS_PORT=$((EMU_PORT_BASES[8] + EMU_PORT_OFFSET))
}
