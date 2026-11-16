#!/bin/bash
# Compares 1pt strips below a card node in the Figma reference and in the felt render, the way D-28 review reads
# the white grain over the shadow: distinct levels, share of the two most common levels, and the median level.
# usage: tools/ds-measure/felt-strips.sh <card@2x.png> [reference-png] [pxprobe-binary]
# Reference node bottom is y=231.5 on 25_main_a.png, render node bottom is y=70 on the card scene.
set -euo pipefail
render="${1:?card render png}"
ref="${2:-$HOME/parentodoos/docs/figma-screenshot/25_main_a.png}"
probe="${3:-/tmp/pxprobe-ds}"
[ -x "$probe" ] || { swiftc -O "$(dirname "$0")/pxprobe.swift" -o "$probe"; }

stats() { # png y -> "levels top2% median"
  "$probe" hist "$1" 87 "$2" 200 1 64 | python3 -c '
import sys
rows = [(int(l.split()[0][1:3], 16), float(l.split()[1].rstrip("%"))) for l in sys.stdin if l.strip()]
rows.sort()
total = sum(p for _, p in rows)
acc, median = 0, rows[0][0]
for level, share in rows:
    acc += share
    if acc >= total / 2:
        median = level
        break
top2 = sum(sorted((p for _, p in rows), reverse=True)[:2])
print("levels=%d top2=%.0f%% median=%02X" % (len(rows), top2, median))'
}

for d in 4 6 7 8; do
  printf "d=%spt  ref: %s | render: %s\n" "$d" "$(stats "$ref" "$(echo "231.5 + $d" | bc)")" "$(stats "$render" "$(echo "70 + $d" | bc)")"
done
