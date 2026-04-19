#!/bin/bash
# Quick local test runner with code coverage summary.
# Usage:
#   ./scripts/test.sh          # run all tests
#   ./scripts/test.sh coverage  # run tests + print coverage %
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$SCRIPT_DIR"

# Regenerate project
xcodegen generate 2>/dev/null

RESULT_BUNDLE="./build/test_output/Parentodo.xcresult"
rm -rf "$RESULT_BUNDLE"

echo "▸ Running tests..."
xcodebuild test \
  -project Parentodo.xcodeproj \
  -scheme Parentodo \
  -testPlan Parentodo \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro' \
  -resultBundlePath "$RESULT_BUNDLE" \
  CODE_SIGNING_ALLOWED=NO \
  2>&1 | xcbeautify 2>/dev/null || true

# Check test result
if xcodebuild test \
  -project Parentodo.xcodeproj \
  -scheme Parentodo \
  -testPlan Parentodo \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro' \
  -resultBundlePath "${RESULT_BUNDLE}-verify" \
  CODE_SIGNING_ALLOWED=NO \
  > /dev/null 2>&1; then
  echo ""
  echo "✅ All tests passed"
else
  echo ""
  echo "❌ Tests failed"
  exit 1
fi

# Coverage summary (if requested)
if [ "${1:-}" = "coverage" ] && [ -d "$RESULT_BUNDLE" ]; then
  echo ""
  echo "▸ Coverage summary:"
  xcrun xcresulttool get --format json --path "$RESULT_BUNDLE" 2>/dev/null | \
    python3 -c "
import json, sys
try:
    data = json.load(sys.stdin)
    metrics = data.get('metrics', {})
    print(f\"  Tests run: {metrics.get('testsCount', {}).get('_value', 'N/A')}\")
    print(f\"  Tests failed: {metrics.get('testsFailedCount', {}).get('_value', '0')}\")
except:
    print('  (Could not parse coverage — open .xcresult in Xcode for details)')
" 2>/dev/null || echo "  (Install xcresulttool or open .xcresult in Xcode for coverage details)"
fi
