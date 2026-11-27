#!/usr/bin/env node
"use strict";
// Converts a TLC state graph (-dump dot,actionlabels with VIEW GraphView) of RescheduleCoordinator.tla into the
// walk-cover fixtures of FormalReconcilerGraphReplayTests.
//   node export-graph.js <name> <graph.dot> <out-dir>
// A driver edge starts in a settled state (no internal step enabled) and is one external action followed by its
// internal closure: every settled state the internal steps can reach. Swift must reach one of them.
//   ambiguous edge: its closure has more than one result (internal steps in either order, probe P-a). It may only
//     end a walk, since what follows depends on the result Swift reached.
//   same-kind edge: its closure parks two new gates of one kind whose passes are not interchangeable, so the driver
//     cannot tell them apart. Counted, and the export fails when there is one.
// Walks start in an initial state and use only single-result edges until their last step; every edge reachable
// that way is covered at least once. Writes <name>.states.txt, <name>.edges.txt, <name>.walks.txt (deflated) and
// <name>.json (counts and the sha256 of each uncompressed table). The tables are raw DEFLATE; a rerun writes the same bytes.
const fs = require("node:fs");
const path = require("node:path");
const zlib = require("node:zlib");
const crypto = require("node:crypto");
const readline = require("node:readline");
const { parseValue, classify, stable } = require("./export-traces.js");

const INTERNAL = new Set(["ReconcileStart", "Drop", "LinkedDrop"]);
const MAX_WALK = Number(process.env.MAX_WALK || 64);

function unescapeLabel(s) {
  return s.replace(/\\(.)/g, (_, c) => (c === "n" ? "\n" : c));
}

function stateOf(label) {
  const vars = {};
  for (const chunk of label.split(/^\/\\ /m).slice(1)) {
    const eq = chunk.indexOf(" = ");
    vars[chunk.slice(0, eq).trim()] = parseValue(chunk.slice(eq + 3).trim());
  }
  return vars;
}

async function readDot(file) {
  const nodes = new Map();
  const inits = [];
  const out = new Map();
  const rl = readline.createInterface({ input: fs.createReadStream(file), crlfDelay: Infinity });
  for await (const line of rl) {
    let m = /^(-?\d+) \[label="(.*)"(,style = filled)?\];?$/.exec(line);
    if (m) {
      nodes.set(m[1], stateOf(unescapeLabel(m[2])));
      if (m[3]) inits.push(m[1]);
      continue;
    }
    m = /^(-?\d+) -> (-?\d+) \[label="(\w+)"/.exec(line);
    if (m) {
      if (!out.has(m[1])) out.set(m[1], []);
      out.get(m[1]).push({ to: m[2], label: m[3] });
    }
  }
  return { nodes, inits, out };
}

function gateOf(p) {
  if (p.pc === "perm" || p.pc === "post") return "permission";
  if (p.pc === "adding") return "add " + p.adds[0].id;
  return null;
}

function stateRecord(v) {
  const live = (v.live.set || []).map((r) => ({ body: [...(r.body.set || [])].sort(), day: r.day, id: r.id, session: r.sess }))
    .sort((a, b) => JSON.stringify(a).localeCompare(JSON.stringify(b)));
  const passGates = {};
  v.pass.forEach((p, j) => { const g = gateOf(p); if (g) passGates[j + 1] = g; });
  return {
    claims: [...(v.claimed.set || [])].sort(), completedPasses: v.pass.filter((p) => p.pc === "done").length,
    debounceArmed: v.debounce, gates: Object.values(passGates).sort(), live, passGates,
  };
}

// Two passes waiting at one kind of gate are interchangeable when releasing either gives the same result: any two
// trailing checks ("post"), or first checks of passes alike in all but their start kind and session.
function interchangeable(a, b) {
  if (a.pc === "post" && b.pc === "post") return true;
  const strip = (p) => ({ ...p, kind: "", csess: "" });
  return same(strip(a), strip(b));
}
const same = (a, b) => JSON.stringify(a) === JSON.stringify(b);

function sameKindProblem(src, dst, releasedPass) {
  const fresh = {};
  dst.pass.forEach((p, j) => {
    const g = gateOf(p);
    if (!g) return;
    const before = src.pass[j];
    if (j + 1 !== releasedPass && gateOf(before) === g && before.pc === p.pc) return;
    (fresh[g] = fresh[g] || []).push(p);
  });
  return Object.values(fresh).some((ps) => ps.length > 1 && !ps.every((p) => interchangeable(ps[0], p)));
}

async function main([name, dotFile, outDir]) {
  if (!name || !dotFile || !outDir) { console.error("usage: export-graph.js <name> <graph.dot> <out-dir>"); return 2; }
  const { nodes, inits, out } = await readDot(dotFile);
  const internalEdges = (id) => (out.get(id) || []).filter((e) => INTERNAL.has(e.label));
  const settled = (id) => internalEdges(id).length === 0;
  const keyMemo = new Map();
  // State order by content: TLC's fingerprints (the dot ids) change with its random fingerprint seed.
  const keyOf = (id) => { if (!keyMemo.has(id)) keyMemo.set(id, stable(nodes.get(id))); return keyMemo.get(id); };
  const byContent = (a, b) => (keyOf(a) < keyOf(b) ? -1 : keyOf(a) > keyOf(b) ? 1 : 0);
  const closureMemo = new Map();
  function closure(id) {
    if (closureMemo.has(id)) return closureMemo.get(id);
    let result;
    if (settled(id)) result = [id];
    else {
      const set = new Set();
      for (const e of internalEdges(id)) for (const r of closure(e.to)) set.add(r);
      result = [...set].sort(byContent);
    }
    closureMemo.set(id, result);
    return result;
  }
  // Driver edges out of every settled state reached from the initial states.
  const sortedInits = [...inits].sort(byContent);
  for (const i of sortedInits) if (!settled(i)) throw new Error("initial state with an internal step");
  const counts = { states: nodes.size, settled: 0, edges: 0, ambiguous: 0, sameKind: 0, walks: 0, steps: 0, uncovered: 0 };
  const edgesOf = new Map();
  const queue = [...sortedInits];
  const seen = new Set(queue);
  while (queue.length) {
    const s = queue.shift();
    counts.settled++;
    const list = [];
    for (const e of out.get(s) || []) {
      if (INTERNAL.has(e.label)) continue;
      const step = classify(nodes.get(s), nodes.get(e.to));
      if (step.model !== e.label) throw new Error("edge " + e.label + " classified as " + step.model);
      const results = closure(e.to);
      const releasedPass = step.action.pass || 0;
      const problem = results.some((r) => sameKindProblem(nodes.get(s), nodes.get(r), releasedPass));
      const cur = nodes.get(e.to);
      const denied = step.model === "Relaunch" ? "r"
        : (step.model === "PermReturn" || step.model === "PostPerm") ? (nodes.get(s).perm === "denied" ? "t" : "f") : "k";
      const link = (step.model === "PermReturn" || step.model === "PostPerm")
        && ["queued", "dropQueued", "postDropQueued"].includes(cur.pass[step.action.pass - 1].pc) ? 1 : 0;
      // Two model actions can drive the same step to the same results (a Reset that keeps no queue, signed out
      // or not); the driver replays it once.
      const key = stable(step.action) + "|" + results.join(",");
      if (list.some((x) => x.key === key)) continue;
      list.push({ src: s, action: step.action, results, ambiguous: results.length > 1, sameKind: problem, denied, link, key });
      for (const r of results) if (!seen.has(r)) { seen.add(r); queue.push(r); }
    }
    list.sort((a, b) => (stable(a.action) + a.results.map(keyOf).join()).localeCompare(stable(b.action) + b.results.map(keyOf).join()));
    edgesOf.set(s, list);
  }
  const allEdges = [];
  for (const s of seen) for (const e of edgesOf.get(s) || []) { e.id = allEdges.length; allEdges.push(e); }
  counts.edges = allEdges.length;
  counts.ambiguous = allEdges.filter((e) => e.ambiguous).length;
  counts.sameKind = allEdges.filter((e) => e.sameKind).length;
  // Deterministic prefixes: a BFS tree over single-result edges.
  const parent = new Map();
  const reach = [...sortedInits];
  for (const i of sortedInits) parent.set(i, null);
  for (let k = 0; k < reach.length; k++) {
    for (const e of edgesOf.get(reach[k]) || []) {
      if (e.ambiguous || e.sameKind) continue;
      const r = e.results[0];
      if (!parent.has(r)) { parent.set(r, e); reach.push(r); }
    }
  }
  const covered = new Uint8Array(allEdges.length);
  const walks = [];
  const pathTo = (s) => { const p = []; let e = parent.get(s); while (e) { p.push(e); e = parent.get(e.src); } return p.reverse(); };
  const initOf = (s) => { let cur = s; let e = parent.get(cur); while (e) { cur = e.src; e = parent.get(cur); } return cur; };
  for (const e of allEdges) {
    if (covered[e.id] || e.sameKind || !parent.has(e.src)) continue;
    const walk = [...pathTo(e.src), e];
    let cur = e.ambiguous ? null : e.results[0];
    while (cur && walk.length < MAX_WALK) {
      const next = (edgesOf.get(cur) || []).find((x) => !covered[x.id] && !x.sameKind && !walk.includes(x));
      if (!next) break;
      walk.push(next);
      cur = next.ambiguous ? null : next.results[0];
    }
    for (const x of walk) covered[x.id] = 1;
    walks.push({ init: initOf(walk[0].src), edges: walk.map((x) => x.id) });
  }
  counts.walks = walks.length;
  counts.steps = walks.reduce((n, w) => n + w.edges.length, 0);
  counts.uncovered = allEdges.filter((e) => !covered[e.id]).length;
  // Compact ids for the states the fixtures use.
  const used = new Map();
  const sid = (s) => { if (!used.has(s)) used.set(s, used.size); return used.get(s); };
  for (const w of walks) { sid(w.init); for (const id of w.edges) { const e = allEdges[id]; sid(e.src); e.results.forEach(sid); } }
  const stateLines = [...used.entries()].map(([s, n]) => n + "\t" + stable(stateRecord(nodes.get(s)))).join("\n") + "\n";
  const edgeIds = new Map();
  const edgeLines = [];
  for (const w of walks) for (const id of w.edges) {
    if (edgeIds.has(id)) continue;
    const e = allEdges[id];
    edgeIds.set(id, edgeIds.size);
    edgeLines.push([edgeIds.get(id), sid(e.src), stable(e.action), e.results.map(sid).join(","), e.denied, e.link].join("\t"));
  }
  const walkLines = walks.map((w, n) => [n, sid(w.init), stable(Object.keys(nodes.get(w.init).world).sort().map((t) => nodes.get(w.init).world[t])), w.edges.map((id) => edgeIds.get(id)).join(",")].join("\t"));
  const tables = { states: stateLines, edges: edgeLines.join("\n") + "\n", walks: walkLines.join("\n") + "\n" };
  fs.mkdirSync(outDir, { recursive: true });
  const sha = {};
  for (const [k, text] of Object.entries(tables)) {
    sha[k] = crypto.createHash("sha256").update(text).digest("hex");
    fs.writeFileSync(path.join(outDir, name + "." + k + ".txt.deflate"), zlib.deflateRawSync(Buffer.from(text), { level: 9 }));
  }
  fs.writeFileSync(path.join(outDir, name + ".json"), stable({ counts, name, sha256: sha, version: 1 }) + "\n");
  console.log("GRAPH " + name + ": " + JSON.stringify(counts));
  if (counts.sameKind > 0) { console.error("ERROR: " + counts.sameKind + " edges park two gates of one kind the driver cannot tell apart"); return 1; }
  return 0;
}

if (require.main === module) main(process.argv.slice(2)).then((code) => process.exit(code), (e) => { console.error(e.stack || e); process.exit(1); });
