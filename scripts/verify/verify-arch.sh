#!/usr/bin/env bash
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
IOS_DIR="$(cd "$SCRIPT_DIR/../../parentodo-ios" && pwd)"
status=0

cd "$IOS_DIR"

swift test -c release --package-path ArchitectureRules 2>&1 | tail -4
[ "${PIPESTATUS[0]}" -eq 0 ] || status=1

# swift test does not relink the CLI, so a checker older than its rules could run here. The CLI gets
# its own scratch path under the build volume, apart from swift test's .build and from
# checks.d/11-architecture.sh, so no build undoes another.
scratch="$("$SCRIPT_DIR/../build/build-paths.sh" derived-data-root)/architecture-check/verify-arch-build"
if swift build -c release --package-path ArchitectureRules --scratch-path "$scratch" --product architecture-check 2>&1 | tail -2 && [ "${PIPESTATUS[0]}" -eq 0 ]; then
  "$scratch/release/architecture-check" Parentodo/Sources || status=1
else
  echo "error: [Architecture] The architecture checker does not build. Fix: run 'swift build -c release --package-path parentodo-ios/ArchitectureRules' and repair the error it prints."
  status=1
fi

# Git hooks run this from scripts/verify/checks.d/31-arch-ratchet-raise.sh.
node "$SCRIPT_DIR/check-arch-ratchet-raise.js" --all || status=1

# Same flags as the Xcode "[Lint] SwiftLint" phase in project.yml (check-verify-arch-parity.js keeps them equal).
swiftlint lint --strict --config .swiftlint.yml --no-cache Parentodo/Sources 2>&1 | tail -2
[ "${PIPESTATUS[0]}" -eq 0 ] || status=1

"$SCRIPT_DIR/check-ds-catalog.sh" || status=1

exit "$status"
