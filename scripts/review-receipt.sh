#!/bin/sh
# Entry-point shim. Implementation: scripts/review/review-receipt.sh
exec "$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)/review/review-receipt.sh" "$@"
