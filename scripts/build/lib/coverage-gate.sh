# Sourced by test-passes.sh after the test passes. coverage_gate checks unit-side (unit and replay passes) plus
# integration coverage and writes coverage-summary.json.

# Args: the unit-side coverage sources: XCRESULT_UNIT first, then per replay run its result bundle, or the
# <run>.coverage.json that lib/replay-cache.sh stored when the run was a cache hit.
coverage_gate() {
  if ! phase_selected unit || ! phase_selected integration; then
    log "Coverage gate skipped: --phase did not select both unit and integration"
  elif [ -d "$XCRESULT_UNIT" ] && [ -d "$XCRESULT_INTEGRATION" ]; then
    local bundle
    for bundle in "$@"; do
      if [ ! -d "$bundle" ] && { [ ! -f "$bundle" ] || [ "${bundle%.coverage.json}" = "$bundle" ]; }; then
        log "ERROR: unit-side result bundle missing for coverage: $bundle"
        exit 1
      fi
    done
    log "Checking code coverage (minimum: ${MIN_COVERAGE}%)..."

    # The unit and replay passes split one old unit pass. Their bundles are joined per function: for each function,
    # the highest coveredLines either pass saw. Each suite drives whole functions, so this matches the single pass
    # (measured on a real split: 4530 of 4530 functions equal). It can only under-count, never over-count.
    # A replay run that was a cache hit gives the coverage report stored when it last passed. Its key covers every
    # app source file, so the report describes the same functions; it joins like a bundle, by path inside the repo,
    # because the pass may come from another worktree. A function it no longer matches falls back to per-file MAX.
    # So a hit, too, can only under-count.
    # xcresulttool merge and xccov merge were measured and rejected: they changed executable line counts and
    # dropped covered lines (ParentodoApp.swift 119 in both inputs, 47 merged).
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
import sys, json, math, os, subprocess
VIEW_DIRS = ('/Views/', '/FeltDollViews.swift', '/SharedComponents.swift', 'ParentodoApp.swift', 'ObjCExceptionCatcher.m', 'AppleSignInCoordinator.swift')
def numbers(entry, xcresult, path):
    try:
        covered = float(entry.get('coveredLines', 0))
        total = float(entry.get('executableLines', 0))
    except (TypeError, ValueError):
        raise RuntimeError(f'Non-numeric coverage values in {xcresult}: {path}')
    if not math.isfinite(covered) or not math.isfinite(total) or covered < 0 or total < 0 or covered > total:
        raise RuntimeError(f'Invalid coverage values in {xcresult}: {path}')
    return covered, total

ROOTS = sorted({sys.argv[1], os.path.realpath(sys.argv[1])})

def report(source):
    if source.endswith('.coverage.json'):
        with open(source) as stored:
            recorded = json.load(stored)
        return recorded['report'], recorded['roots']
    out = subprocess.check_output(
        ['xcrun', 'xccov', 'view', '--report', '--json', source],
        text=True
    )
    return json.loads(out), ROOTS

def inside_repo(path, roots):
    for root in sorted(roots, key=len, reverse=True):
        if path.startswith(root + '/'):
            return path[len(root) + 1:]
    return path

def app_files(xcresult):
    data, roots = report(xcresult)
    if not any(t.get('name') == 'Parentodo.app' for t in data.get('targets', [])):
        raise RuntimeError(f'Parentodo.app coverage target missing from {xcresult}')
    for t in data.get('targets', []):
        if t['name'] != 'Parentodo.app':
            continue
        for f in t.get('files', []):
            path = inside_repo(f.get('path', '') or f.get('name', ''), roots)
            if not any(v in path for v in VIEW_DIRS):
                yield path, f

def function_coverage(f, xcresult, path):
    # {(name, line): (covered, total)} when the functions add up to the file, else None (use the file numbers).
    functions = {}
    for g in f.get('functions') or []:
        key = (g.get('name'), g.get('lineNumber'))
        if key in functions:
            return None
        functions[key] = numbers(g, xcresult, path)
    covered, total = numbers(f, xcresult, path)
    if not functions or sum(c for c, _ in functions.values()) != covered or sum(t for _, t in functions.values()) != total:
        return None
    return functions

def unit_side(bundles):
    # Per-function MAX across the unit-side bundles, summed per file; per-file MAX when functions are missing or disagree.
    per_file = {}
    for xcresult in bundles:
        for path, f in app_files(xcresult):
            per_file.setdefault(path, []).append((numbers(f, xcresult, path), function_coverage(f, xcresult, path)))
    result = {}
    for path, seen in per_file.items():
        file_max = (max(c for (c, _), _ in seen), max(t for (_, t), _ in seen))
        function_maps = [fns for _, fns in seen]
        if all(fns is not None for fns in function_maps) and len({frozenset((k, v[1]) for k, v in fns.items()) for fns in function_maps}) == 1:
            joined = {}
            for fns in function_maps:
                for key, (c, _) in fns.items():
                    joined[key] = max(joined.get(key, 0), c)
            result[path] = (max(file_max[0], sum(joined.values())), file_max[1])
        else:
            result[path] = file_max
    return result

integration, unit_bundles = sys.argv[2], sys.argv[3:]
file_coverage = unit_side(unit_bundles)
for path, f in app_files(integration):
    covered, total = numbers(f, integration, path)
    prev = file_coverage.get(path, (0, 0))
    file_coverage[path] = (max(prev[0], covered), max(prev[1], total))
total_covered = sum(c for c, _ in file_coverage.values())
total_total = sum(t for _, t in file_coverage.values())
if total_total > 0:
    print(f'{total_covered / total_total * 100:.1f}')
else:
    print('0.0')
" "$REPO_DIR" "$XCRESULT_INTEGRATION" "$@"); then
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
