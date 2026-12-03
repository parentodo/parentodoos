#!/bin/bash
# run-checks: tree
# run-checks: track A
# CONFIG:SWIFT6_REQUIRED and CONFIG:PRODUCT_SCOPE over parentodo-ios/project*.yml.
set -euo pipefail
exec /bin/bash -p "$(dirname "$0")/../check-project-config.sh" "$@"
