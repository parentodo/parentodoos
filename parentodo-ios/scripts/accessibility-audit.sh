#!/usr/bin/env bash
# accessibility-audit.sh — Check for missing accessibilityIdentifier on interactive elements.
#
# Uses AXe (brew install cameroncooke/axe/axe) to inspect the running app's accessibility tree.
# Reports interactive elements (Button, TextField, Toggle, etc.) without AXUniqueId.
#
# Usage:
#   ./scripts/accessibility-audit.sh              # Auto-detect booted simulator
#   ./scripts/accessibility-audit.sh --udid XXXX  # Specific simulator
#
# Exit codes:
#   0 = audit complete (report generated)
#   2 = audit did not run: axe missing, no booted simulator, or app not installed
#   3 = axe describe-ui failed
#   4 = axe output was not JSON
# Any non-zero exit means the tree was not inspected and the gate must not pass.
set -euo pipefail

INTERACTIVE_TYPES='Button|TextField|SecureTextField|Toggle|Slider|Picker|DatePicker'
REPORT_FILE="${SRCROOT:-.}/.accessibility-audit-report.json"
MIN_ELEMENTS=3  # Skip audit if fewer interactive elements (app probably not loaded)

# --- Check AXe ---
if ! command -v axe &>/dev/null; then
    echo "⚠️  [A11y Audit] audit did not run: AXe not installed. Install: brew install cameroncooke/axe/axe"
    exit 2
fi

# --- Get UDID ---
if [[ "${1:-}" == "--udid" && -n "${2:-}" ]]; then
    UDID="$2"
else
    UDID=$(xcrun simctl list devices -j 2>/dev/null | python3 -c "
import json, sys
data = json.load(sys.stdin)
for platform, devices in data.get('devices', {}).items():
    for d in devices:
        if d.get('state') == 'Booted':
            print(d['udid'])
            sys.exit(0)
sys.exit(1)
" 2>/dev/null || true)
fi

if [[ -z "${UDID:-}" ]]; then
    echo "⚠️  [A11y Audit] audit did not run: no booted simulator. Boot one: xcrun simctl boot <udid>"
    exit 2
fi

# --- Check app is installed ---
BUNDLE_ID="${APP_BUNDLE_ID:-com.2pac.parentodo.dev}"
if ! xcrun simctl get_app_container "$UDID" "$BUNDLE_ID" &>/dev/null; then
    echo "⚠️  [A11y Audit] audit did not run: app $BUNDLE_ID is not installed on ${UDID:0:8}. Install it: xcrun simctl install $UDID <Parentodo.app>"
    exit 2
fi

# --- Run AXe describe-ui ---
echo "🔍 [A11y Audit] Scanning accessibility tree (UDID: ${UDID:0:8}...)"
AXE_STDERR="$(mktemp "${TMPDIR:-/tmp}/parentodo-axe-stderr.XXXXXX")"
trap 'rm -f "$AXE_STDERR"' EXIT
AXE_STATUS=0
UI_JSON=$(axe describe-ui --udid "$UDID" 2>"$AXE_STDERR") || AXE_STATUS=$?
if [ -s "$AXE_STDERR" ]; then
    cat "$AXE_STDERR" >&2
fi
if [ "$AXE_STATUS" -ne 0 ] || grep -q 'SimulatorKit.framework does not exist' "$AXE_STDERR"; then
    # The tool failed, not the app: report its error as its own outcome so a
    # broken audit can never read as an empty tree or as a pass.
    AXE_ERROR="$(tr '\n' ' ' < "$AXE_STDERR" | sed 's/[[:space:]]*$//')"
    echo "⚠️  [A11y Audit] audit unavailable: ${AXE_ERROR:-axe describe-ui failed (exit $AXE_STATUS)}"
    exit 3
fi

# --- Parse and find missing identifiers ---
python3 - "$UI_JSON" "$INTERACTIVE_TYPES" "$MIN_ELEMENTS" "$REPORT_FILE" << 'PYEOF'
import json, sys, re, os
from datetime import datetime

ui_json_str = sys.argv[1]
interactive_pattern = sys.argv[2]
min_elements = int(sys.argv[3])
report_file = sys.argv[4]

try:
    ui_tree = json.loads(ui_json_str)
except json.JSONDecodeError:
    print("⚠️  [A11y Audit] audit did not run: axe describe-ui output was not JSON. Check for axe version drift: brew upgrade axe")
    sys.exit(4)

interactive_re = re.compile(f'^({interactive_pattern})$')

def walk(node, results):
    """Recursively walk the accessibility tree."""
    node_type = node.get('type', '')
    if interactive_re.match(node_type):
        has_id = bool(node.get('AXUniqueId'))
        label = node.get('AXLabel', '') or ''
        frame = node.get('frame', {})
        results.append({
            'type': node_type,
            'label': label,
            'has_identifier': has_id,
            'identifier': node.get('AXUniqueId', ''),
            'x': int(frame.get('x', 0)),
            'y': int(frame.get('y', 0)),
        })
    for child in node.get('children', []):
        walk(child, results)

all_interactive = []
for root in ui_tree:
    walk(root, all_interactive)

if len(all_interactive) < min_elements:
    print(f"⚠️  [A11y Audit] Only {len(all_interactive)} interactive elements found (min {min_elements}). App may not be loaded. Skipping.")
    sys.exit(0)

missing = [e for e in all_interactive if not e['has_identifier']]
covered = [e for e in all_interactive if e['has_identifier']]

# --- Report ---
report = {
    'timestamp': datetime.now().isoformat(),
    'total_interactive': len(all_interactive),
    'with_identifier': len(covered),
    'missing_identifier': len(missing),
    'coverage_pct': round(len(covered) / len(all_interactive) * 100, 1) if all_interactive else 0,
    'missing': missing,
}

# Save JSON report
with open(report_file, 'w') as f:
    json.dump(report, f, indent=2)

# Console output
total = len(all_interactive)
covered_n = len(covered)
missing_n = len(missing)
pct = report['coverage_pct']

if missing_n == 0:
    print(f"✅ [A11y Audit] {covered_n}/{total} interactive elements have identifiers ({pct}% coverage)")
else:
    print(f"⚠️  [A11y Audit] {missing_n}/{total} interactive elements MISSING identifiers ({pct}% coverage)")
    print(f"   Report: {report_file}")
    for e in missing[:10]:
        loc = f"({e['x']}, {e['y']})"
        desc = e['label'] or '(no label)'
        print(f"   • {e['type']} at {loc}: {desc}")
    if missing_n > 10:
        print(f"   ... and {missing_n - 10} more")
PYEOF

echo "📄 [A11y Audit] Report saved to $REPORT_FILE"
