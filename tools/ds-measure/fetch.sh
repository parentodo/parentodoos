#!/bin/bash
# Fetches the Figma node dumps (and optional frame renders) the spec was measured from.
# usage: FIGMA_TOKEN=... tools/ds-measure/fetch.sh [out-dir] [frame-id ...]
# The token goes to curl on stdin, so it never appears in argv, logs or files.
# Dumps land outside the repo (default /tmp/ds-figma); never commit them. Copy them to $DS_FIGMA_CACHE/figma (default ~/ds-figma-cache/figma).
# 2026-11-15: the shared token is rate-limited (429, retry-after ~3.3 days); use the cache instead.
set -euo pipefail
: "${FIGMA_TOKEN:?export FIGMA_TOKEN first}"
key=kl944gKRmxe30KATkLOQKy
out="${1:-/tmp/ds-figma}"; shift || true
mkdir -p "$out"
api() { printf 'header = "X-Figma-Token: %s"\n' "$FIGMA_TOKEN" | curl -sf --max-time 280 --config - "$1"; }

api "https://api.figma.com/v1/files/$key?depth=1" \
  | python3 -c 'import json,sys; d=json.load(sys.stdin); print("lastModified", d["lastModified"], "version", d["version"])' \
  | tee "$out/version.txt"
for id in 1:3873 48:4483; do api "https://api.figma.com/v1/files/$key/nodes?ids=$id" > "$out/${id/:/_}.json"; done
echo "dumps: $out/1_3873.json (Screens) $out/48_4483.json (Components)"

for id in "$@"; do
  url="$(api "https://api.figma.com/v1/images/$key?ids=$id&format=png&scale=2" \
    | python3 -c 'import json,sys; print(next(iter(json.load(sys.stdin)["images"].values())) or "")')"
  [ -n "$url" ] && curl -sf -o "$out/cur_${id/:/_}@2x.png" "$url" && echo "render: $out/cur_${id/:/_}@2x.png"
done
