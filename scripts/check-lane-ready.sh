#!/bin/bash
# Decides whether a lane may be merged: ready marker, receipt, report, and diff scope, all from artifacts.
# usage: check-lane-ready.sh <lane> [--base <ref>] [--report <path>]
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_TOPLEVEL="$(git -C "$SCRIPT_DIR" rev-parse --show-toplevel 2>/dev/null)"
[ -n "$REPO_TOPLEVEL" ] || { echo "check-lane-ready: not inside a git checkout" >&2; exit 2; }
BASE_REF="dev/build"
LANE=""
REPORT=""
while [ $# -gt 0 ]; do
  case "$1" in
    --base) [ $# -ge 2 ] || { echo "check-lane-ready: --base needs a value" >&2; exit 2; }; BASE_REF="$2"; shift 2 ;;
    --report) [ $# -ge 2 ] || { echo "check-lane-ready: --report needs a value" >&2; exit 2; }; REPORT="$2"; shift 2 ;;
    -h|--help) sed -n '2p' "$0"; exit 0 ;;
    -*) echo "check-lane-ready: unknown argument $1" >&2; exit 2 ;;
    *) LANE="$1"; shift ;;
  esac
done
[ -n "$LANE" ] || { echo "check-lane-ready: pass a lane name (its worktree is <worktree-root>/<lane>)" >&2; exit 2 ; }

BUILD_PATHS="$SCRIPT_DIR/build/build-paths.sh"
[ -x "$BUILD_PATHS" ] || BUILD_PATHS="$SCRIPT_DIR/build-paths.sh"
WT_ROOT="$("$BUILD_PATHS" worktree-root 2>/dev/null || echo "$REPO_TOPLEVEL-wt")"
WT="$WT_ROOT/$LANE"
[ -d "$WT" ] || { echo "FAIL worktree missing: $WT" >&2; exit 1 ; }
[ -n "$REPORT" ] || REPORT="/tmp/$LANE-report.md"

BASE_SHA="$(git -C "$REPO_TOPLEVEL" rev-parse "$BASE_REF")"
HEAD_SHA="$(git -C "$WT" rev-parse HEAD)"
MERGE_BASE="$(git -C "$WT" merge-base "$BASE_SHA" "$HEAD_SHA")"
MARKER="$WT/.omo/lanes/$LANE.ready"
status=0

echo "lane      $LANE"
echo "head      $HEAD_SHA"
if [ ! -f "$MARKER" ]; then
  echo "FAIL marker: $MARKER is missing (MISSING-READY-MARKER); start the lane with scripts/dispatch-lane.sh so its pane proves an agent ran" >&2
  status=1
else
  START_SHA="$(sed -n 's/^start_sha=//p' "$MARKER" | head -1)"
  if [ -n "$START_SHA" ] && git -C "$WT" merge-base --is-ancestor "$START_SHA" "$HEAD_SHA" 2>/dev/null; then
    echo "marker    ${START_SHA:0:12} started the lane"
  else
    echo "FAIL marker: recorded start '${START_SHA:-<none>}' is not an ancestor of $HEAD_SHA (MISSING-READY-MARKER stale); the marker does not belong to this lane" >&2
    status=1
  fi
fi
echo "commits   $(git -C "$WT" rev-list --count "$MERGE_BASE..$HEAD_SHA")"
if [ "$MERGE_BASE" != "$BASE_SHA" ]; then
  echo "note      lane is behind $BASE_REF; diff is taken from merge-base $MERGE_BASE"
fi

files="$(git -C "$WT" diff --name-only "$MERGE_BASE".."$HEAD_SHA")"
echo "files"
echo "$files" | sed 's/^/  /'
out_of_scope="$(echo "$files" | grep -vE '^(parentodo-ios/Parentodo/(Sources|Resources)/|parentodo-ios/ParentodoTests/|parentodo-ios/ParentodoUITests/|parentodo-ios/firestore\.rules|functions/(src|test)/|functions/package\.json|scripts/)' || true)"
if [ -n "$out_of_scope" ]; then
  echo "FAIL scope: these files are outside the lane roots" >&2
  echo "$out_of_scope" | sed 's/^/  /' >&2
  status=1
fi

if ( cd "$REPO_TOPLEVEL" && "$SCRIPT_DIR/review-receipt.sh" verify --base "$BASE_REF" "$HEAD_SHA" >/tmp/check-lane-ready.receipt 2>&1 ); then
  echo "receipt   $(head -1 /tmp/check-lane-ready.receipt)"
else
  echo "FAIL receipt: $(tail -1 /tmp/check-lane-ready.receipt)" >&2
  status=1
fi

if [ -f "$REPORT" ]; then
  if grep -q 'DONE-VERIFIED' "$REPORT"; then
    echo "report    DONE-VERIFIED present"
  else
    echo "FAIL report: $REPORT has no DONE-VERIFIED section; the lane still owes its unproven list" >&2
    status=1
  fi
  executions="$(grep -acE 'Test run with [0-9]+ tests?|Executed [0-9]+ tests?' "$REPORT" || true)"
  echo "evidence  $executions executed-count line(s) in $REPORT"
  if [ "${executions:-0}" -eq 0 ]; then
    echo "FAIL evidence: no 'Test run with N tests' or 'Executed N tests' line; a green claim without a count proves nothing" >&2
    status=1
  fi
else
  echo "FAIL report: $REPORT does not exist" >&2
  status=1
fi

if [ "$status" -eq 0 ]; then echo "READY $LANE $HEAD_SHA"; else echo "NOT-READY $LANE"; fi
exit "$status"
