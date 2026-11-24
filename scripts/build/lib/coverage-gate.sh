# Sourced by test-passes.sh after the test passes. merge_unit_bundles joins the unit and replay result bundles into
# XCRESULT_UNIT; coverage_gate checks merged unit + integration coverage and writes coverage-summary.json.

# merge_unit_bundles <bundle>...: one bundle is moved into place, more are merged with xcresulttool, which unions the
# line coverage. A per-file MAX across bundles would under-count a file whose lines the unit and replay suites split.
merge_unit_bundles() {
  rm -rf "$XCRESULT_UNIT"
  if [ "$#" -eq 1 ]; then
    mv "$1" "$XCRESULT_UNIT"
    return 0
  fi
  log "Merging $# unit-side result bundles into $XCRESULT_UNIT..."
  if ! xcrun xcresulttool merge --output-path "$XCRESULT_UNIT" "$@" >> "$BUILD_LOG" 2>&1; then
    log "ERROR: xcresulttool merge failed for $*; last $FAIL_TAIL lines of $BUILD_LOG:" >&2
    tail -"$FAIL_TAIL" "$BUILD_LOG" >&2
    exit 1
  fi
}

coverage_gate() {
  if ! phase_selected unit || ! phase_selected integration; then
    log "Coverage gate skipped: --phase did not select both unit and integration"
  elif [ -d "$XCRESULT_UNIT" ] && [ -d "$XCRESULT_INTEGRATION" ]; then
    log "Checking code coverage (minimum: ${MIN_COVERAGE}%)..."

    # XCRESULT_UNIT is the unit and replay passes merged by merge_unit_bundles, so it holds the line-level union of
    # the tests the single unit pass used to run.
    # Aggregate coverage across unit + integration xcresults. Different passes
    # exercise different file subsets (unit → ViewModels/Models, integration →
    # Repositories via Firestore emulator), so unit-only measurement
    # systematically under-reports the project's real test coverage.
    #
    # Per-file MAX semantics: for each source file, use the highest
    # coveredLines observed across passes. This is a slight UNDER-estimate of
    # the true union (if unit hits lines 1-10 and integration hits 5-15, the
    # real union is 15 lines, but MAX is 10). Line-level merging would require
    # `xccov view --archive --file` for every file — overkill here.
    # View files are excluded: SwiftUI body code inflates line counts with
    # little unit-test value. UI pass is excluded too (same reason — mostly
    # View coverage that we already filter out).
    if ! COVERAGE=$(python3 -c "
import sys, json, math, subprocess
VIEW_DIRS = ('/Views/', '/FeltDollViews.swift', '/SharedComponents.swift', 'ParentodoApp.swift', 'ObjCExceptionCatcher.m', 'AppleSignInCoordinator.swift')
file_coverage = {}
for xcresult in sys.argv[1:]:
    out = subprocess.check_output(
        ['xcrun', 'xccov', 'view', '--report', '--json', xcresult],
        text=True
    )
    data = json.loads(out)
    if not any(t.get('name') == 'Parentodo.app' for t in data.get('targets', [])):
        raise RuntimeError(f'Parentodo.app coverage target missing from {xcresult}')
    for t in data.get('targets', []):
        if t['name'] != 'Parentodo.app':
            continue
        for f in t.get('files', []):
            path = f.get('path', '') or f.get('name', '')
            if any(v in path for v in VIEW_DIRS):
                continue
            covered = f.get('coveredLines', 0)
            total = f.get('executableLines', 0)
            try:
                covered = float(covered)
                total = float(total)
            except (TypeError, ValueError):
                raise RuntimeError(f'Non-numeric coverage values in {xcresult}: {path}')
            if not math.isfinite(covered) or not math.isfinite(total) or covered < 0 or total < 0 or covered > total:
                raise RuntimeError(f'Invalid coverage values in {xcresult}: {path}')
            prev = file_coverage.get(path, (0, 0))
            file_coverage[path] = (max(prev[0], covered), max(prev[1], total))
total_covered = sum(c for c, _ in file_coverage.values())
total_total = sum(t for _, t in file_coverage.values())
if total_total > 0:
    print(f'{total_covered / total_total * 100:.1f}')
else:
    print('0.0')
" "$XCRESULT_UNIT" "$XCRESULT_INTEGRATION"); then
      log "ERROR: could not calculate finite coverage from unit and integration xcresults"
      exit 1
    fi

    log "Coverage: ${COVERAGE}% (minimum: ${MIN_COVERAGE}%, merged unit+integration)"

    if ! COVERAGE_GATE_RESULT=$(python3 - "$COVERAGE" "$MIN_COVERAGE" "$XCRESULT_UNIT" "$XCRESULT_INTEGRATION" "$COVERAGE_SUMMARY_PATH" <<'PYEOF'
import json
import math
import os
import sys
import tempfile

coverage_raw, minimum_raw, unit_xcresult, integration_xcresult, summary_path = sys.argv[1:]

def parse_percent(raw, label):
    try:
        value = float(raw)
    except (TypeError, ValueError):
        raise ValueError(f"{label} is not a number: {raw!r}")
    if not math.isfinite(value) or not 0.0 <= value <= 100.0:
        raise ValueError(f"{label} must be finite and between 0 and 100: {raw!r}")
    return value

try:
    coverage = parse_percent(coverage_raw, "coverage_percent")
    minimum = parse_percent(minimum_raw, "minimum_percent")
except ValueError as error:
    print(f"invalid:{error}")
    sys.exit(0)

if coverage < minimum:
    print("below")
    sys.exit(0)

canonical_results = []
for result_path, label in (
    (unit_xcresult, "unit_xcresult"),
    (integration_xcresult, "integration_xcresult"),
):
    if not os.path.isabs(result_path) or not os.path.isdir(result_path):
        print(f"invalid:{label} must be an existing absolute path")
        sys.exit(0)
    canonical_path = os.path.realpath(result_path)
    if canonical_path != result_path:
        print(f"invalid:{label} must be canonical")
        sys.exit(0)
    canonical_results.append(canonical_path)

if not os.path.isabs(summary_path):
    print("invalid:coverage summary path must be absolute")
    sys.exit(0)

payload = {
    "schema_version": 1,
    "coverage_percent": coverage,
    "minimum_percent": minimum,
    "unit_xcresult": canonical_results[0],
    "integration_xcresult": canonical_results[1],
    "status": "passed",
}
output_dir = os.path.dirname(summary_path)
temporary_path = None
try:
    file_descriptor, temporary_path = tempfile.mkstemp(
        prefix=".coverage-summary.",
        dir=output_dir,
    )
    os.fchmod(file_descriptor, 0o600)
    with os.fdopen(file_descriptor, "w", encoding="utf-8") as output:
        json.dump(payload, output, indent=2)
        output.write("\n")
        output.flush()
        os.fsync(output.fileno())
    os.replace(temporary_path, summary_path)
except OSError as error:
    print(f"invalid:could not atomically write coverage summary: {error}")
    sys.exit(0)
finally:
    if temporary_path and os.path.exists(temporary_path):
        os.unlink(temporary_path)

print("passed")
PYEOF
); then
      log "ERROR: coverage summary validation failed"
      exit 1
    fi
    case "$COVERAGE_GATE_RESULT" in
      passed)
        log "Coverage check passed"
        ;;
      below)
        log "FAILED: Coverage ${COVERAGE}% is below minimum ${MIN_COVERAGE}%"
        exit 1
        ;;
      invalid:*)
        log "ERROR: invalid coverage result: ${COVERAGE_GATE_RESULT#invalid:}"
        exit 1
        ;;
      *)
        log "ERROR: unexpected coverage validation result: $COVERAGE_GATE_RESULT"
        exit 1
        ;;
    esac
  else
    log "ERROR: Unit and integration xcresult bundles are both required for coverage"
    exit 1
  fi

}
