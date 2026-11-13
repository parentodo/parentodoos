#!/bin/sh
# Entry-point shim. Implementation: scripts/build/install-git-hooks.sh
exec "$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)/build/install-git-hooks.sh" "$@"
