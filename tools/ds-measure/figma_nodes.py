#!/usr/bin/env python3
"""Query a Figma /v1/files/:key/nodes JSON dump.

Fetch the dump first (fetch.sh). The token never touches this script.

  figma_nodes.py <dump.json> frames
  figma_nodes.py <dump.json> tree <node-id> [max-depth]
  figma_nodes.py <dump.json> stats <kind>        kind = fills|strokes|radius|text|effects|spacing
  figma_nodes.py <dump.json> find <regex>        nodes whose name matches
  figma_nodes.py <dump.json> brushes             brush strokes by name and parameters

Coordinates in `tree` are relative to the top-level frame that contains the node.
"""
import json
import re
import sys
from collections import Counter


def hex_of(paint):
    c = paint.get("color", {})
    rgb = "#%02X%02X%02X" % tuple(round(c.get(k, 0) * 255) for k in "rgb")
    alpha = paint.get("opacity", 1) * c.get("a", 1)
    return rgb if alpha >= 0.999 else f"{rgb}@{alpha:.2f}"


def paints(node, key):
    out = []
    for p in node.get(key, []) or []:
        if p.get("visible", True) is False:
            continue
        if p.get("type") == "SOLID":
            out.append(hex_of(p))
        else:
            out.append(p.get("type", "?").lower())
    return out


def radius(node):
    if "rectangleCornerRadii" in node:
        r = node["rectangleCornerRadii"]
        return "/".join(str(round(v, 1)) for v in r) if len(set(r)) > 1 else str(round(r[0], 1))
    if node.get("cornerRadius"):
        return str(round(node["cornerRadius"], 1))
    return None


def effects(node):
    out = []
    for e in node.get("effects", []) or []:
        if e.get("visible", True) is False:
            continue
        kind = e["type"].lower()
        if "SHADOW" in e["type"]:
            off = e.get("offset", {})
            out.append(f"{kind}({hex_of(e)} x{off.get('x', 0):g} y{off.get('y', 0):g} b{e.get('radius', 0):g} s{e.get('spread', 0):g})")
        else:
            out.append(f"{kind}(b{e.get('radius', 0):g})")
    return out


def text_style(node):
    s = node.get("style", {})
    lh = s.get("lineHeightPx")
    return f"{s.get('fontFamily')} {s.get('fontWeight')} {s.get('fontSize'):g}/{lh:.1f}" + (
        f" ls{s['letterSpacing']:.2f}" if s.get("letterSpacing") else "") + (
        f" align={s.get('textAlignHorizontal', '').lower()}")


def describe(node, origin):
    b = node.get("absoluteBoundingBox") or {}
    x = b.get("x", 0) - origin[0]
    y = b.get("y", 0) - origin[1]
    parts = [f"{node['type'].lower()} '{node.get('name', '')}' [{node['id']}]",
             f"@{x:g},{y:g} {b.get('width', 0):g}x{b.get('height', 0):g}"]
    if r := radius(node):
        parts.append(f"r{r}")
    if f := paints(node, "fills"):
        parts.append("fill=" + ",".join(f))
    if s := paints(node, "strokes"):
        parts.append(f"stroke={','.join(s)} w{node.get('strokeWeight', 0):g} {node.get('strokeAlign', '').lower()}")
        if (node.get("complexStrokeProperties") or {}).get("strokeType") == "BRUSH":
            parts.append(f"brush={node['complexStrokeProperties'].get('brushName')}")
    if e := effects(node):
        parts.append("fx=" + ";".join(e))
    if node.get("opacity", 1) < 1:
        parts.append(f"opacity={node['opacity']:.2f}")
    if node.get("layoutMode"):
        parts.append(f"auto={node['layoutMode'].lower()} gap{node.get('itemSpacing', 0):g} "
                     f"pad{node.get('paddingTop', 0):g},{node.get('paddingRight', 0):g},"
                     f"{node.get('paddingBottom', 0):g},{node.get('paddingLeft', 0):g}")
    if node["type"] == "TEXT":
        parts.append(text_style(node))
        parts.append(repr(node.get("characters", "")[:40]))
    return " ".join(parts)


def load(path):
    data = json.load(open(path))
    return [n["document"] for n in data["nodes"].values()]


def walk(node, depth=0, frame=None):
    yield node, depth, frame
    for child in node.get("children", []) or []:
        if child.get("visible", True) is not False:
            yield from walk(child, depth + 1, frame or (node if depth == 1 else None))


def top_frames(roots):
    for root in roots:
        for child in root.get("children", []):
            yield child


def main():
    path, cmd, *rest = sys.argv[1:]
    roots = load(path)
    frames = list(top_frames(roots))
    origin_of = {}
    for f in frames:
        b = f.get("absoluteBoundingBox") or {"x": 0, "y": 0}
        for n, _, _ in walk(f):
            origin_of[n["id"]] = (b["x"], b["y"])

    if cmd == "frames":
        for f in frames:
            b = f.get("absoluteBoundingBox") or {}
            print(f"{f['id']}\t{f.get('name')}\t{b.get('width', 0):g}x{b.get('height', 0):g}\t{f['type'].lower()}")
    elif cmd == "tree":
        target, max_depth = rest[0], int(rest[1]) if len(rest) > 1 else 99
        for root in roots:
            for n, _, _ in walk(root):
                if n["id"] == target:
                    for m, md, _ in walk(n):
                        if md <= max_depth and m.get("visible", True) is not False:
                            print("  " * md + describe(m, origin_of.get(m["id"], (0, 0))))
                    return
        print("not found")
    elif cmd == "stats":
        kind = rest[0]
        counter = Counter()
        for root in roots:
            for n, _, _ in walk(root):
                if n.get("visible", True) is False:
                    continue
                if kind == "fills":
                    counter.update(paints(n, "fills"))
                elif kind == "strokes":
                    brush = " brush" if (n.get("complexStrokeProperties") or {}).get("strokeType") == "BRUSH" else ""
                    counter.update(f"{s} w{n.get('strokeWeight', 0):g} {n.get('strokeAlign', '').lower()}{brush}"
                                   for s in paints(n, "strokes"))
                elif kind == "radius" and (r := radius(n)):
                    counter[r] += 1
                elif kind == "text" and n["type"] == "TEXT":
                    counter[text_style(n).rsplit(" align", 1)[0] + " " + ",".join(paints(n, "fills"))] += 1
                elif kind == "effects":
                    counter.update(effects(n))
                elif kind == "spacing" and n.get("layoutMode"):
                    counter[f"gap {n.get('itemSpacing', 0):g}"] += 1
                    counter.update(f"pad {n.get(k, 0):g}" for k in ("paddingTop", "paddingRight", "paddingBottom", "paddingLeft"))
        for k, v in counter.most_common(int(rest[1]) if len(rest) > 1 else 60):
            print(f"{v}\t{k}")
    elif cmd == "brushes":
        counter = Counter()
        for root in roots:
            for n, _, _ in walk(root):
                p = n.get("complexStrokeProperties") or {}
                if p.get("strokeType") == "BRUSH":
                    counter[(p.get("brushName"), p.get("brushType"), round(p.get("gap", 0), 2),
                             p.get("rotation"), p.get("angularJitter"), round(p.get("sizeJitter", 0), 2))] += 1
        for (name, kind, gap, rot, jitter, size_jitter), v in counter.most_common():
            print(f"{v}\t{name} {kind.lower()} gap{gap} rotation{rot:g} angularJitter{jitter:g} sizeJitter{size_jitter}")
    elif cmd == "find":
        rx = re.compile(rest[0])
        for root in roots:
            for n, _, _ in walk(root):
                if rx.search(n.get("name", "")):
                    print(describe(n, origin_of.get(n["id"], (0, 0))))


if __name__ == "__main__":
    main()
