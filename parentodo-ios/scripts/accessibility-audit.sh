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
#   0 = audit complete on a drawn tree (report generated)
#   2 = audit did not run: axe missing, no booted simulator, or app not installed
#   3 = axe describe-ui failed
#   4 = axe output was not JSON
#   5 = the app did not render: no element has a non-zero frame
#   6 = the tree has no interactive element, so 0/0 would read as a pass
#   7 = interactive elements are missing accessibilityIdentifier (report written)
#   8 = the scanned tree is not the app's: the app is not running or has not drawn yet
# Any non-zero exit means the gate must not pass.
set -euo pipefail

INTERACTIVE_TYPES='Button|TextField|SecureTextField|Toggle|Slider|Picker|DatePicker'
REPORT_FILE="${SRCROOT:-.}/.accessibility-audit-report.json"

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

# --- Find the app's process ---
# axe describes whatever owns the screen. Right after a launch that is still the home
# screen, so only a tree whose root carries the app's pid may be scored.
APP_PID="$(xcrun simctl spawn "$UDID" launchctl list 2>/dev/null \
    | job="UIKitApplication:$BUNDLE_ID[" awk 'BEGIN { job = ENVIRON["job"] } index($3, job) == 1 && !found { print $1; found = 1 }' || true)"

# --- Run AXe describe-ui ---
echo "🔍 [A11y Audit] Scanning accessibility tree (UDID: ${UDID:0:8}...)"
AXE_STDERR="$(mktemp "${TMPDIR:-/tmp}/parentodo-axe-stderr.XXXXXX")"
completed=false; trap 'exit_status=$?; rm -f "$AXE_STDERR"; [ "$exit_status" -ne 0 ] || [ "$completed" = true ] || exit_status=1; exit "$exit_status"' EXIT  # #139: bash 3.2 enters this trap with $? = 0 after a set -u death, so only a run that set completed=true ends 0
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
python3 - "$UI_JSON" "$INTERACTIVE_TYPES" "$REPORT_FILE" "$APP_PID" "$BUNDLE_ID" << 'PYEOF'
import json, sys, re, os
from datetime import datetime

ui_json_str = sys.argv[1]
interactive_pattern = sys.argv[2]
report_file = sys.argv[3]
app_pid = sys.argv[4]
bundle_id = sys.argv[5]

try:
    ui_tree = json.loads(ui_json_str)
except json.JSONDecodeError:
    print("⚠️  [A11y Audit] audit did not run: axe describe-ui output was not JSON. Check for axe version drift: brew upgrade axe")
    sys.exit(4)
if isinstance(ui_tree, dict):
    ui_tree = [ui_tree]

interactive_re = re.compile(f'^({interactive_pattern})$')
drawn = []

def is_drawn(node):
    """A drawn frame is evidence the app actually rendered a tree."""
    frame = node.get('frame') or {}
    try:
        return float(frame.get('width', 0)) > 0 and float(frame.get('height', 0)) > 0
    except (TypeError, ValueError):
        return False

def walk(node, results):
    """Recursively walk the accessibility tree."""
    if is_drawn(node):
        drawn.append(node)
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
app_roots = [root for root in ui_tree if str(root.get('pid', '')) == app_pid]
for root in ui_tree:
    walk(root, all_interactive if root in app_roots else [])

# The count of interactive elements says nothing about whether the app drew its
# UI: StartView legitimately has one button. A drawn frame is the evidence.
if not drawn:
    print("⚠️  [A11y Audit] audit did not render: no element has a non-zero frame. Check the simulator screen and app log, then retry.")
    sys.exit(5)

if not app_pid.isdigit():
    print(f"⚠️  [A11y Audit] audit scanned no app tree: {bundle_id} is not running. Launch it and retry.")
    sys.exit(8)
if not app_roots:
    owners = ', '.join(f"pid {root.get('pid')}" for root in ui_tree)
    print(f"⚠️  [A11y Audit] audit scanned another app ({owners}), not {bundle_id} (pid {app_pid}): the app has not drawn its first screen yet. Retry after it renders.")
    sys.exit(8)

# A drawn tree with no interactive element means the scan missed the screen or the
# app has not rendered its content yet. Reporting 0/0 would read as full coverage.
if not all_interactive:
    print("⚠️  [A11y Audit] audit saw no interactive element: the tree has no Button, TextField, SecureTextField, Toggle, Slider, Picker or DatePicker. Check the simulator screen and app log, then retry.")
    sys.exit(6)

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
    sys.exit(7)
PYEOF

echo "📄 [A11y Audit] Report saved to $REPORT_FILE"
completed=true
