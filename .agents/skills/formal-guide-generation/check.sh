#!/usr/bin/env bash
# M-GUIDE pass L (GuideGeneration.tla), plan step 9 skeleton: runs TLC on each cfg and prints its size.
#   .agents/skills/formal-guide-generation/check.sh [--edges] [out-dir]
# No invariants exist yet, so a run passes when TLC explores the whole space without an error.
# --edges also counts edges: a second run per cfg with VIEW EdgeView and one worker (breadth first), so each edge is
# kept once; edges = distinct views minus initial states.
# Exit codes: 0 every cfg explored, 1 a TLC error, 2 toolchain missing or not the pinned jar.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SPEC="${SCRIPT_DIR}/GuideGeneration.tla"
PINNED_JAR_SHA256=936a262061c914694dfd669a543be24573c45d5aa0ff20a8b96b23d01e050e88
EDGES=false
if [[ "${1:-}" == --edges ]]; then EDGES=true; shift; fi
OUT_DIR="${1:-${TMPDIR:-/tmp}/formal-guide-generation-out}"
CFGS=(create resub upgrade codetoday)

TLA2TOOLS="${TLA2TOOLS:-${HOME}/.local/share/tla/tla2tools.jar}"
JAVA="${JAVA:-$(command -v java || true)}"
[[ -f "$TLA2TOOLS" ]] || { echo "ERROR: tla2tools.jar not found at $TLA2TOOLS (set TLA2TOOLS)" >&2; exit 2; }
{ [[ -n "$JAVA" && -x "$JAVA" ]] && "$JAVA" -version >/dev/null 2>&1; } || { echo "ERROR: no working java (set JAVA)" >&2; exit 2; }
jar_sha="$(shasum -a 256 "$TLA2TOOLS" | cut -d' ' -f1)"
[[ "$jar_sha" == "$PINNED_JAR_SHA256" ]] || { echo "ERROR: $TLA2TOOLS is not the pinned tla2tools.jar 2.19" >&2; exit 2; }

rm -rf "$OUT_DIR"
mkdir -p "$OUT_DIR"

run_tlc() { # name cfg workers log spec
  local start end
  start=$(date +%s)
  set +e
  "$JAVA" -XX:+UseParallelGC -cp "$TLA2TOOLS" tlc2.TLC -config "$2" -metadir "${OUT_DIR}/$1/meta" \
    -workers "$3" "$5" > "$4" 2>&1
  set -e
  end=$(date +%s)
  echo $((end - start))
}
distinct() { sed -n 's/.*states generated, \([0-9]*\) distinct states found.*/\1/p' "$1" | tail -1; }
generated() { sed -n 's/^\([0-9]*\) states generated,.*/\1/p' "$1" | tail -1; }
initial() { sed -n 's/^Finished computing initial states: \([0-9]*\) distinct state.*/\1/p' "$1" | tail -1; }
depth() { sed -n 's/^The depth of the complete state graph search is \([0-9]*\)\./\1/p' "$1" | tail -1; }
ok() { grep -q "No error has been found" "$1" && ! grep -q '^Error:' "$1"; }

EXIT=0
printf '%-10s %10s %12s %8s %6s %10s %8s\n' cfg distinct generated seconds depth edges edge_s
for name in "${CFGS[@]}"; do
  mkdir -p "${OUT_DIR}/${name}"
  log="${OUT_DIR}/${name}/tlc.log"
  secs=$(run_tlc "$name" "${SCRIPT_DIR}/${name}.cfg" auto "$log" "$SPEC")
  edges="-"; esecs="-"
  if ! ok "$log"; then
    EXIT=1
    echo "ERROR: TLC failed on ${name}.cfg; log: $log" >&2
    sed -n '/^Error:/,$p' "$log" | head -40 >&2
  elif $EDGES; then
    # TLC reads a cfg only from the spec's folder, so the edge run gets a copy of both modules.
    edir="${OUT_DIR}/${name}-edges"
    mkdir -p "$edir"
    cp "$SPEC" "${SCRIPT_DIR}/GuideTable.tla" "$edir/"
    { cat "${SCRIPT_DIR}/${name}.cfg"; echo "VIEW EdgeView"; } > "$edir/edges.cfg"
    elog="${edir}/edges.log"
    esecs=$(run_tlc "${name}-edges" "$edir/edges.cfg" 1 "$elog" "$edir/GuideGeneration.tla")
    if ok "$elog"; then edges=$(( $(distinct "$elog") - $(initial "$elog") )); else EXIT=1; echo "ERROR: edge run failed: $elog" >&2; fi
  fi
  printf '%-10s %10s %12s %8s %6s %10s %8s\n' "$name" "$(distinct "$log")" "$(generated "$log")" "$secs" "$(depth "$log")" "$edges" "$esecs"
done
exit "$EXIT"
