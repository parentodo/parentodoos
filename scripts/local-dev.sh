#!/bin/sh
# Entry-point shim. Implementation: scripts/dev/local-dev.sh
exec "$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)/dev/local-dev.sh" "$@"
