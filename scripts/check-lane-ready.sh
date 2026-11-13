#!/bin/sh
# Entry-point shim. Implementation: scripts/review/check-lane-ready.sh
exec "$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)/review/check-lane-ready.sh" "$@"
