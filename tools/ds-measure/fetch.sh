#!/bin/bash
# Fetches the Figma node dumps (and optional frame renders) the spec was measured from.
# usage: FIGMA_TOKEN=... tools/ds-measure/fetch.sh [cache-dir] [frame-id ...]
# Writes the layout the other scripts read: <cache-dir>/figma/*.json and <cache-dir>/export/cur_<id>@2x.png.
# Not yet run as a script: the 2026-11-15 cache was fetched with the same calls by hand.
# The token goes to curl on stdin, so it never appears in argv, logs or files.
# The cache lives outside the repo (default $DS_FIGMA_CACHE or ~/ds-figma-cache); never commit it.
# 2026-11-15: the shared token is rate-limited (429, retry-after ~3.3 days); use the cache instead.
set -euo pipefail
: "${FIGMA_TOKEN:?export FIGMA_TOKEN first}"
key=kl944gKRmxe30KATkLOQKy
out="${1:-${DS_FIGMA_CACHE:-$HOME/ds-figma-cache}}"; shift || true
mkdir -p "$out/figma" "$out/export"
api() { printf 'header = "X-Figma-Token: %s"\n' "$FIGMA_TOKEN" | curl -sf --max-time 280 --config - "$1"; }

api "https://api.figma.com/v1/files/$key?depth=1" \
  | python3 -c 'import json,sys; d=json.load(sys.stdin); print("lastModified", d["lastModified"], "version", d["version"])' \
  | tee "$out/figma/version.txt"
for id in 1:3873 48:4483; do api "https://api.figma.com/v1/files/$key/nodes?ids=$id" > "$out/figma/${id/:/_}.json"; done
echo "dumps: $out/figma/1_3873.json (Screens) $out/figma/48_4483.json (Components)"

for id in "$@"; do
  url="$(api "https://api.figma.com/v1/images/$key?ids=$id&format=png&scale=2" \
    | python3 -c 'import json,sys; print(next(iter(json.load(sys.stdin)["images"].values())) or "")')"
  [ -n "$url" ] && curl -sf -o "$out/export/cur_${id/:/_}@2x.png" "$url" && echo "render: $out/export/cur_${id/:/_}@2x.png"
done
