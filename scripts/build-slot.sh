#!/bin/sh
# Entry-point shim. Implementation: scripts/build/build-slot.sh
exec "$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)/build/build-slot.sh" "$@"
