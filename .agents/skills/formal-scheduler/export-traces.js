#!/usr/bin/env node
"use strict";
// Converts TLC -simulate file= traces of TraceExport.cfg into replay fixtures for FormalReconcilerTraceReplayTests.
//   node export-traces.js <tlc-trace-dir> <out-dir>
// Each trace file holds STATE_1 ... STATE_n (all variables). Every step is classified from its state diff into the
// model action that took it; a step that matches no action, or more than one, fails the export. A fixture step is
// one external action plus the internal steps (ReconcileStart, Drop, LinkedDrop) that follow it, and expects the
// model state after them, projected to what the Swift driver observes. Traces the driver cannot check
// deterministically are dropped and counted:
//   ambiguous: two internal steps are enabled at once, so Swift may take either order (probe P-a);
//   silent: a denied check leaves its pass waiting on the chain while the coordinator already records a refusal,
//           so nothing observable shows that the pass ran.
// A trace that starts in a background launch (bg) carries "background": true, and the driver first schedules the
// previous process's queue. RefreshFire outside a ready session changes no variable; it is exported as "refresh".
// The rest are deduplicated and written as tlc-<first 16 hex of sha256>.json, sorted keys, so a rerun writes the same
// bytes. Prints the counts; exits 1 when fewer than MIN_TRACES remain.
const fs = require("node:fs");
const path = require("node:path");
const crypto = require("node:crypto");

const MIN_TRACES = Number(process.env.MIN_TRACES || 200);
const INTERNAL = new Set(["ReconcileStart", "Drop", "LinkedDrop"]);

function parseValue(s) {
  let i = 0;
  const ws = () => { while (i < s.length && /\s/.test(s[i])) i++; };
  function list(close) {
    const out = [];
    ws();
    if (s.startsWith(close, i)) { i += close.length; return out; }
    for (;;) {
      out.push(val());
      ws();
      if (s[i] === ",") { i++; continue; }
      if (s.startsWith(close, i)) { i += close.length; return out; }
      throw new Error("bad list at " + i + ": " + s.slice(i, i + 40));
    }
  }
  function val() {
    ws();
    if (s.startsWith("<<", i)) { i += 2; return list(">>"); }
    if (s[i] === "{") { i++; return { set: list("}") }; }
    if (s[i] === "[") {
      i++;
      const o = {};
      for (;;) {
        ws();
        const k = /^[A-Za-z0-9_]+/.exec(s.slice(i))[0];
        i += k.length;
        ws();
        if (!s.startsWith("|->", i)) throw new Error("bad record at " + i);
        i += 3;
        o[k] = val();
        ws();
        if (s[i] === ",") { i++; continue; }
        if (s[i] === "]") { i++; return o; }
        throw new Error("bad record end at " + i);
      }
    }
    if (s[i] === '"') { const j = s.indexOf('"', i + 1); const v = s.slice(i + 1, j); i = j + 1; return v; }
    const m = /^(TRUE|FALSE|-?\d+)/.exec(s.slice(i));
    if (!m) throw new Error("bad value at " + i + ": " + s.slice(i, i + 40));
    i += m[0].length;
    return m[0] === "TRUE" ? true : m[0] === "FALSE" ? false : Number(m[0]);
  }
  const v = val();
  ws();
  if (i !== s.length) throw new Error("trailing text: " + s.slice(i, i + 40));
  return v;
}

function readStates(file) {
  const text = fs.readFileSync(file, "utf8");
  return text.split(/^STATE_\d+ == *$/m).slice(1).map((block) => {
    const vars = {};
    for (const chunk of block.split(/^\/\\ /m).slice(1)) {
      const eq = chunk.indexOf(" = ");
      vars[chunk.slice(0, eq).trim()] = parseValue(chunk.slice(eq + 3).replace(/=+\s*$/, "").trim());
    }
    return vars;
  });
}

const same = (a, b) => JSON.stringify(a) === JSON.stringify(b);
const worldOf = (v) => Object.keys(v.world).sort().map((t) => v.world[t]);

// The model action that takes prev to cur (RescheduleCoordinator.tla). Exactly one must match.
function classify(prev, cur) {
  const found = [];
  if (prev.sess === "out" && cur.sess === "loading") found.push({ model: "ActivateSession", action: { kind: "activate", generation: cur.gen } });
  if (prev.sess === "loading" && cur.sess === "ready") found.push({ model: "SessionReady", action: { kind: "ready", world: worldOf(cur) } });
  // S8b: before this process had a session only a sign-out clears the queue, so a clear then is a sign-out.
  if (cur.resets === prev.resets + 1) {
    found.push({ model: "Reset", action: { kind: "reset", signedOut: !prev.seen && !same(prev.live, cur.live) } });
  }
  if (cur.flips === prev.flips + 1) found.push({ model: "FlipPerm", action: { kind: "flipPermission", denied: cur.perm === "denied" } });
  if (cur.changes === prev.changes + 1) found.push({ model: "Change", action: { kind: "change", world: worldOf(cur) } });
  if (cur.started === prev.started + 1) {
    const kind = cur.pass[cur.started - 1].kind;
    found.push(kind === "refresh"
      ? { model: "RefreshFire", action: { kind: "refresh" } }
      : { model: "Start", action: { kind: "start", foreground: kind === "foreground" } });
  }
  if (cur.day === prev.day + 1) found.push({ model: "Midnight", action: { kind: "midnight" } });
  if (cur.relaunches === prev.relaunches + 1) found.push({ model: "Relaunch", action: { kind: "relaunch" } });
  if (prev.bg && !cur.bg && found.length === 0) found.push({ model: "EnterForeground", action: { kind: "enterForeground" } });
  // Only RefreshFire outside a ready session changes no variable (a stutter, or a self-loop in the graph).
  if (found.length === 0 && same(prev, cur)) {
    return { model: "RefreshFire", action: { kind: "refresh" } };
  }
  for (const name of ["bg", "refreshArmed"]) {
    if (!same(prev[name], cur[name]) && found.length === 0) throw new Error("unsupported step: " + name + " changed");
  }
  if (found.length === 0) {
    prev.pass.forEach((p, j) => {
      const c = cur.pass[j];
      if (same(p, c)) return;
      const pass = j + 1;
      if (p.pc === "perm") found.push({ model: "PermReturn", action: { kind: "permissionReturns", pass }, pass, denied: prev.perm === "denied" });
      else if (p.pc === "post") found.push({ model: "PostPerm", action: { kind: "trailingCheckReturns", pass }, pass, denied: prev.perm === "denied" });
      else if (p.pc === "adding") found.push({ model: "AddReturn", action: { kind: "addReturns", pass, ok: cur.addFails === prev.addFails } });
      else if (p.pc === "queued") found.push({ model: "ReconcileStart" });
      else if (p.pc === "deniedWait" || p.pc === "postDeniedWait") found.push({ model: "Drop" });
      else if (p.pc === "dropQueued" || p.pc === "postDropQueued") found.push({ model: "LinkedDrop" });
      else throw new Error("pass " + pass + " changed from pc " + p.pc);
    });
  }
  if (found.length !== 1) throw new Error("step matches " + found.length + " actions: " + found.map((f) => f.model).join(", "));
  return found[0];
}

// Internal steps enabled in a state (Drop, ReconcileStart, LinkedDrop), as InternalReady counts them.
function enabledInternal(v) {
  const done = (q) => q === 0 || ["post", "postDeniedWait", "postDropQueued", "done", "dead"].includes(v.pass[q - 1].pc);
  let n = 0;
  v.pass.forEach((p, j) => {
    if ((p.pc === "deniedWait" || p.pc === "postDeniedWait") && done(p.waitFor)) n++;
    if (v.tail.length && v.tail[0] === j + 1 && ["queued", "dropQueued", "postDropQueued"].includes(p.pc)) n++;
  });
  return n;
}

function projection(v, deniedSeen, links) {
  const live = (v.live.set || []).map((r) => ({ body: [...(r.body.set || [])].sort(), day: r.day, id: r.id, session: r.sess }))
    .sort((a, b) => JSON.stringify(a).localeCompare(JSON.stringify(b)));
  const gates = [];
  const passGates = {};
  v.pass.forEach((p, j) => {
    if (p.pc === "perm" || p.pc === "post") { gates.push("permission"); passGates[j + 1] = "permission"; }
    else if (p.pc === "adding") { gates.push("add " + p.adds[0].id); passGates[j + 1] = "add " + p.adds[0].id; }
  });
  return {
    expect: {
      claims: [...(v.claimed.set || [])].sort(), completedPasses: v.pass.filter((p) => p.pc === "done").length,
      debounceArmed: v.debounce, deniedSeen, gates: gates.sort(), links, live,
    },
    passGates,
  };
}

// The fixture of one trace, or the reason it is dropped.
function convert(states) {
  const steps = [];
  let deniedSeen = false;
  let links = 0;
  for (let k = 1; k < states.length; k++) {
    const prev = states[k - 1];
    const cur = states[k];
    const step = classify(prev, cur);
    if (enabledInternal(cur) > 1) return { drop: "ambiguous" };
    if (INTERNAL.has(step.model)) {
      if (!steps.length) throw new Error("internal step " + step.model + " before any external one");
      steps[steps.length - 1].model.push(step.model);
      Object.assign(steps[steps.length - 1], projection(cur, deniedSeen, links));
      continue;
    }
    if (step.model === "PermReturn" || step.model === "PostPerm") {
      const pc = cur.pass[step.pass - 1].pc;
      if (step.denied && deniedSeen && (pc === "deniedWait" || pc === "postDeniedWait")) return { drop: "silent" };
      deniedSeen = step.denied;
      if (["queued", "dropQueued", "postDropQueued"].includes(pc)) links++;
    }
    steps.push({ action: step.action, model: [step.model], ...projection(cur, deniedSeen, links) });
  }
  const background = states[0].bg ? { background: true } : {};
  return { trace: { version: 1, world: worldOf(states[0]), ...background, steps } };
}

// JSON with sorted object keys, so the bytes depend only on the content.
function stable(value) {
  if (Array.isArray(value)) return "[" + value.map(stable).join(",") + "]";
  if (value && typeof value === "object") {
    return "{" + Object.keys(value).sort().map((k) => JSON.stringify(k) + ":" + stable(value[k])).join(",") + "}";
  }
  return JSON.stringify(value);
}

function main([inDir, outDir]) {
  if (!inDir || !outDir) { console.error("usage: export-traces.js <tlc-trace-dir> <out-dir>"); return 2; }
  const files = fs.readdirSync(inDir).filter((f) => !f.startsWith(".")).sort((a, b) => {
    const n = (f) => f.split("_").map(Number);
    const [x, y] = [n(a), n(b)];
    return x[1] - y[1] || x[2] - y[2];
  });
  const counts = { behaviours: files.length, ambiguous: 0, silent: 0, duplicate: 0, written: 0 };
  const written = new Map();
  for (const f of files) {
    const result = convert(readStates(path.join(inDir, f)));
    if (result.drop) { counts[result.drop]++; continue; }
    const body = stable(result.trace) + "\n";
    const name = "tlc-" + crypto.createHash("sha256").update(body).digest("hex").slice(0, 16) + ".json";
    if (written.has(name)) { counts.duplicate++; continue; }
    written.set(name, body);
  }
  fs.rmSync(outDir, { recursive: true, force: true });
  fs.mkdirSync(outDir, { recursive: true });
  for (const [name, body] of written) fs.writeFileSync(path.join(outDir, name), body);
  counts.written = written.size;
  console.log("TRACES: " + JSON.stringify(counts));
  if (counts.written < MIN_TRACES) {
    console.error("ERROR: only " + counts.written + " traces left (MIN_TRACES " + MIN_TRACES + ")");
    return 1;
  }
  return 0;
}

if (require.main === module) process.exit(main(process.argv.slice(2)));
module.exports = { parseValue, classify, enabledInternal, convert, stable };
