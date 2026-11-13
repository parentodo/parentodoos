#!/bin/sh
# Entry-point shim. Implementation: scripts/build/local-build.sh
exec "$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)/build/local-build.sh" "$@"
