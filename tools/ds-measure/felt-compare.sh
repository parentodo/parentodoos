#!/bin/bash
# Builds the D-28 comparison sheets: reference crop on top, then each felt-edge variant.
# usage: tools/ds-measure/felt-compare.sh <felt-render-dir> [reference-png-dir] [out-dir]
# The render dir comes from FeltEdgePrototypeRenderTests (TEST_RUNNER_FELT_OUT=<dir>).
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
renders="${1:?render dir}"
refs="${2:-$HOME/parentodoos/docs/figma-screenshot}"
out="${3:-$renders}"
bin="${TMPDIR:-/tmp}/compose-ds"
[ "$bin" -nt "$here/compose.swift" ] || swiftc -O "$here/compose.swift" -o "$bin"

# Renders are written at 2x but named without "@2x"; link them so compose reads them as 2x.
for f in "$renders"/bottombar-*.png "$renders"/card-*.png; do
  [[ "$f" == *@2x.png ]] || ln -sf "$f" "${f%.png}@2x.png"
done

variants=(scatter blurredStroke nineSlice)
"$bin" "$out/felt-bottombar.png" "$refs/03_onboarding01.png@0,704,375,108" \
  $(for v in "${variants[@]}"; do echo "$renders/bottombar-$v@2x.png"; done)
"$bin" "$out/felt-card.png" "$refs/25_main_a.png@0,162,375,90" \
  $(for v in "${variants[@]}"; do echo "$renders/card-$v@2x.png"; done)
# Edge close-up: left 100pt of the bottom bar, reference first.
"$bin" "$out/felt-edge-zoom.png" "$refs/03_onboarding01.png@0,704,110,108" \
  $(for v in "${variants[@]}"; do echo "$renders/bottombar-$v@2x.png@0,0,110,108"; done)
