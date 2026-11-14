#!/bin/bash
# The canonical gate owns simulator selection, visibility, and the three test passes.
set -euo pipefail
REPO_DIR="$(cd "$(dirname "$0")/../.." && pwd)"
[ "${1:-}" != "coverage" ] || shift
exec "$REPO_DIR/scripts/local-build.sh" "$@"
