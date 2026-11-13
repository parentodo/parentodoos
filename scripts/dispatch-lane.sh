#!/bin/bash
# The only sanctioned way to start a lane: create the worktree from dev/build, open an Orca pane,
# dispatch the spec, and prove the pane runs an agent before writing .omo/lanes/<lane>.ready.
# A shell pane is started once more, then refused with its last lines: silence is not a working lane.
#
# usage: dispatch-lane.sh <lane> [--spec <file>]
#
# PARENTODO_LANE_AGENT (default pi), ORCA_BIN (default orca),
# PARENTODO_LANE_VERIFY_ATTEMPTS (default 15) and PARENTODO_LANE_VERIFY_DELAY (default 2s)
# exist for tests and non-default hosts.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_TOPLEVEL="$(git -C "$SCRIPT_DIR" rev-parse --show-toplevel 2>/dev/null)" \
  || { echo "dispatch-lane: not inside a git checkout" >&2; exit 2; }
BASE_REF="dev/build"
LANE=""
SPEC=""
while [ $# -gt 0 ]; do
  case "$1" in
    --spec) [ $# -ge 2 ] || { echo "dispatch-lane: --spec needs a value" >&2; exit 2; }; SPEC="$2"; shift 2 ;;
    -h|--help) sed -n '2p' "$0"; exit 0 ;;
    -*) echo "dispatch-lane: unknown argument $1" >&2; exit 2 ;;
    *) LANE="$1"; shift ;;
  esac
done
[ -n "$LANE" ] || { echo "dispatch-lane: pass a lane name" >&2; exit 2 ; }
[ -z "$SPEC" ] || [ -f "$SPEC" ] || { echo "dispatch-lane: spec file not found: $SPEC" >&2; exit 2 ; }

ORCA="${ORCA_BIN:-orca}"
AGENT="${PARENTODO_LANE_AGENT:-pi}"
ATTEMPTS="${PARENTODO_LANE_VERIFY_ATTEMPTS:-15}"
DELAY="${PARENTODO_LANE_VERIFY_DELAY:-2}"
BUILD_PATHS="$SCRIPT_DIR/build/build-paths.sh"
[ -x "$BUILD_PATHS" ] || BUILD_PATHS="$SCRIPT_DIR/build-paths.sh"
WT_ROOT="$("$BUILD_PATHS" worktree-root)"
WT="$WT_ROOT/$LANE"
MARKER_DIR="$WT/.omo/lanes"
MARKER="$MARKER_DIR/$LANE.ready"

fail() { printf 'dispatch-lane: %s\n' "$1" >&2; exit 1; }

[ ! -d "$WT" ] || fail "lane worktree already exists: $WT"
git -C "$REPO_TOPLEVEL" rev-parse --verify --quiet "refs/heads/$LANE" >/dev/null \
  && fail "branch $LANE already exists; a lane starts once"

mkdir -p "$WT_ROOT"
git -C "$REPO_TOPLEVEL" worktree add -b "$LANE" "$WT" "$BASE_REF" >/dev/null \
  || fail "could not create $WT from $BASE_REF"
START_SHA="$(git -C "$WT" rev-parse HEAD)"
echo "worktree  $WT ($LANE from $BASE_REF @ ${START_SHA:0:12})"

created="$("$ORCA" terminal create --worktree "path:$WT" --title "lane $LANE" --command "$AGENT" --json)"
HANDLE="$(printf '%s\n' "$created" | sed -n 's/.*"handle"[[:space:]]*:[[:space:]]*"\(term_[^"]*\)".*/\1/p' | head -1)"
[ -n "$HANDLE" ] || fail "orca terminal create returned no handle:
$created"
echo "terminal  $HANDLE"

pane_is_agent() {
  "$ORCA" terminal show --terminal "$HANDLE" --json 2>/dev/null \
    | grep -qE '"agentIdentity"[[:space:]]*:[[:space:]]*"[^"]+"'
}
wait_for_agent() {
  local attempt=0
  while [ "$attempt" -lt "$ATTEMPTS" ]; do
    pane_is_agent && return 0
    attempt=$((attempt + 1))
    [ "$attempt" -lt "$ATTEMPTS" ] && sleep "$DELAY"
  done
  return 1
}
dispatch_spec() {
  [ -n "$SPEC" ] || return 0
  "$ORCA" terminal send --terminal "$HANDLE" --text "$(cat "$SPEC")" --enter --json >/dev/null \
    || refuse "could not dispatch the spec to pane $HANDLE"
}
start_agent() {
  "$ORCA" terminal send --terminal "$HANDLE" --text "$AGENT" --enter --json >/dev/null \
    || refuse "could not start $AGENT in pane $HANDLE"
}
refuse() {
  {
    echo "FAIL lane $LANE: $1; no ready marker was written"
    echo "pane last lines:"
    "$ORCA" terminal read --terminal "$HANDLE" --screen --limit 15 2>/dev/null | tail -15 || true
  } >&2
  exit 1
}
write_marker() {
  mkdir -p "$MARKER_DIR"
  local tmp="$MARKER.tmp.$$"
  printf 'handle=%s\nstart_sha=%s\nstarted_at=%s\n' \
    "$HANDLE" "$START_SHA" "$(date -u +%Y-%m-%dT%H:%M:%SZ)" >"$tmp"
  mv "$tmp" "$MARKER"
}

dispatch_spec
if wait_for_agent; then
  write_marker
  echo "LANE-STARTED $LANE $HANDLE $MARKER"
  exit 0
fi

echo "dispatch-lane: pane $HANDLE is a shell, not an agent; starting $AGENT and re-sending the spec once" >&2
start_agent
dispatch_spec

if wait_for_agent; then
  write_marker
  echo "LANE-STARTED $LANE $HANDLE $MARKER"
  exit 0
fi

refuse "pane $HANDLE never reached an agent prompt"
