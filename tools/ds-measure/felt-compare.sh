#!/bin/bash
# Builds the D-28 comparison sheets: Figma reference crop on top, the production felt render below.
# usage: tools/ds-measure/felt-compare.sh [felt-render-dir] [reference-png-dir] [out-dir]
# The render dir holds bottombar@2x.png and card@2x.png from FeltSurfaceRenderTests
# (TEST_RUNNER_FELT_OUT=<dir> when running through xcodebuild-test.sh).
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
renders="${1:-$HOME/ds-captures/felt}"
refs="${2:-$HOME/parentodoos/docs/figma-screenshot}"
out="${3:-$HOME/ds-captures/felt}"
mkdir -p "$out"
bin="${TMPDIR:-/tmp}/compose-ds"
[ "$bin" -nt "$here/compose.swift" ] || swiftc -O "$here/compose.swift" -o "$bin"

"$bin" "$out/felt-bottombar.png" "$refs/03_onboarding01.png@0,704,375,108" "$renders/bottombar@2x.png"
"$bin" "$out/felt-card.png" "$refs/25_main_a.png@0,162,375,90" "$renders/card@2x.png"
# Edge close-up: left 110pt of the bottom bar.
"$bin" "$out/felt-edge-zoom.png" "$refs/03_onboarding01.png@0,704,110,108" "$renders/bottombar@2x.png@0,0,110,108"
