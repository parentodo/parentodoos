#!/usr/bin/env bash
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
IOS_DIR="$(cd "$SCRIPT_DIR/../../parentodo-ios" && pwd)"
status=0

cd "$IOS_DIR"

swift test -c release --package-path ArchitectureRules 2>&1 | tail -4
[ "${PIPESTATUS[0]}" -eq 0 ] || status=1

./ArchitectureRules/.build/release/architecture-check Parentodo/Sources || status=1

swiftlint --no-cache --config .swiftlint.yml Parentodo/Sources 2>&1 | tail -2
[ "${PIPESTATUS[0]}" -eq 0 ] || status=1

"$SCRIPT_DIR/check-ds-catalog.sh" || status=1

exit "$status"
