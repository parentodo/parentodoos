#!/bin/sh
# Entry-point shim. Implementation: scripts/dev/work.sh
exec "$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)/dev/work.sh" "$@"
