#!/bin/sh
# Entry-point shim. Implementation: scripts/verify/preflight-doctor.sh
exec "$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)/verify/preflight-doctor.sh" "$@"
