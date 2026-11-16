#!/bin/bash
# Prints every Figma value design-system-spec.md cites, from the dumps fetch.sh wrote.
# usage: tools/ds-measure/figma-values.sh [dump-dir]
# Default dump dir is $DS_FIGMA_CACHE/figma (DS_FIGMA_CACHE defaults to ~/ds-figma-cache); no API call is made.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
dir="${1:-${DS_FIGMA_CACHE:-$HOME/ds-figma-cache}/figma}"
[ -f "$dir/1_3873.json" ] || { echo "no Figma dump in '$dir' (set DS_FIGMA_CACHE)" >&2; exit 1; }
q() { python3 "$here/figma_nodes.py" "$dir/1_3873.json" "$@"; }
cat "$dir/version.txt" 2>/dev/null || true
echo "## frames"; q frames
echo "## text styles"; q stats text 40
echo "## strokes"; q stats strokes 30
echo "## effects"; q stats effects
echo "## radius"; q stats radius 30
echo "## spacing"; q stats spacing 40
echo "## brushes"; q brushes
# Component sheet (Frame 204) and the screen nodes the spec's component tables cite.
for id in 376:6407 1:5210 1:5507 1:4808 1:4416 1:5041 1:4363 1:4059 1:4076 1:4182 1:5542 1:5711 1:5717 1:5739 1:5749 1:6394 1:5813; do
  echo "## tree $id"; q tree "$id" 12
done
