#!/usr/bin/env node
"use strict";
// Calendar oracle tier B (design-calendar-v2 section 11.2): every chunk of O1, O2, O3 (both request forms), O6, O8
// and O9 over the full day sets, against the oracle's chunk digests and the ledger. Sharded over worker processes.
//
//   node test/calendar-oracle/tier-b.js [--shards N] [--dump DIR]
//       run every chunk in N workers (default: the CPU count), compare, print the times; exit 0 green, 1 not.
//       --results FILE writes every chunk's digest as JSON (to build or review the ledger).
//       --dump DIR writes each differing chunk's rows to DIR/<key>.txt, to diff against
//       python3 -I scripts/tools/calendar-oracle/calendar-oracle.py --rows <OP> <rest of the key>.
//   node test/calendar-oracle/tier-b.js --worker I/N [--dump DIR]    one shard; prints its digests as JSON.

const { spawn } = require("node:child_process");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const L = require("./oracle");

function tasks() {
  const digests = L.readFixture("digests.json");
  const anchored = L.readFixture("anchored.json");
  const sequences = L.readFixture("sequences.json");
  const out = [];
  for (const lab of digests.deltas.all) out.push(["O1", lab]);
  for (const form of ["O2@soloRelative", "O3@wire", "O3@raw"]) {
    for (const lab of digests.deltas.window) for (const n of digests.lengths) out.push([form, lab, n]);
  }
  for (let fw = 1; fw <= 7; fw += 1) out.push(["O6", fw]);
  anchored.rules.forEach((rule, i) => anchored.offsets.forEach((lab) => out.push(["O8", i, lab])));
  sequences.rules.forEach((rule, i) => sequences.pairs.forEach((pair) => out.push(["O9", i, pair])));
  return { list: out, anchored, sequences };
}

function runTask(task, ctx, sink) {
  const [op] = task;
  if (op === "O1") L.runO1(sink, task[1], L.FULL, (s) => "O1|" + task[1] + "|" + L.decade(s));
  else if (op.startsWith("O2") || op.startsWith("O3")) {
    const [, lab, n] = task;
    L.runWindow(sink, op, lab, n, L.FULL, (o, s) => o + "|" + lab + "|" + n + "|" + L.decade(s));
  } else if (op === "O6") L.runO6(sink, task[1]);
  else if (op === "O8") L.runO8(sink, task[1], ctx.anchored.rules[task[1]], task[2]);
  else if (op === "O9") L.runO9(sink, task[1], ctx.sequences.rules[task[1]], task[2]);
}

function oracleChunks(ctx) {
  const all = { ...L.readFixture("digests.json").chunks, ...ctx.anchored.chunks, ...ctx.sequences.chunks };
  const out = {};
  for (const [k, v] of Object.entries(all)) {
    if (k.startsWith("TICK|")) continue;
    if (k.startsWith("O3|") || k.startsWith("O10|O3|")) {
      out[k + "@wire"] = v;
      out[k + "@raw"] = v;
    } else out[k] = v;
  }
  return out;
}

function worker(shard, dump) {
  const [i, n] = shard.split("/").map(Number);
  const ctx = tasks();
  const oracle = dump ? oracleChunks(ctx) : null;
  const result = { digests: {}, ms: {}, rows: 0 };
  ctx.list.forEach((task, k) => {
    if (k % n !== i) return;
    const t0 = process.hrtime.bigint();
    const sink = L.newSink(Boolean(dump));
    runTask(task, ctx, sink);
    const digests = L.sinkDigests(sink);
    for (const [key, c] of sink) {
      result.rows += c.count;
      if (dump && oracle[key] !== digests[key]) fs.writeFileSync(path.join(dump, key.replace(/[|@]/g, "_") + ".txt"), c.rows.join("\n") + "\n");
    }
    Object.assign(result.digests, digests);
    const op = task[0].split("@")[0];
    result.ms[op] = (result.ms[op] || 0) + Number(process.hrtime.bigint() - t0) / 1e6;
  });
  process.stdout.write(JSON.stringify(result));
}

function runWorker(i, n, dump) {
  return new Promise((resolve, reject) => {
    const args = [__filename, "--worker", i + "/" + n, ...(dump ? ["--dump", dump] : [])];
    const child = spawn(process.execPath, args, { stdio: ["ignore", "pipe", "inherit"] });
    let out = "";
    child.stdout.on("data", (d) => { out += d; });
    child.on("close", (code) => (code === 0 ? resolve(JSON.parse(out)) : reject(new Error("shard " + i + " exited " + code))));
  });
}

async function main(argv) {
  const opt = (name) => { const k = argv.indexOf(name); return k >= 0 ? argv[k + 1] : null; };
  const dump = opt("--dump");
  if (dump) fs.mkdirSync(dump, { recursive: true });
  if (opt("--worker")) return worker(opt("--worker"), dump);
  const n = Number(opt("--shards")) || os.cpus().length;
  const ctx = tasks();
  const started = process.hrtime.bigint();
  const parts = await Promise.all(Array.from({ length: n }, (_, i) => runWorker(i, n, dump)));
  const wallMs = Number(process.hrtime.bigint() - started) / 1e6;
  const results = {};
  const cpu = {};
  let rows = 0;
  for (const p of parts) {
    Object.assign(results, p.digests);
    rows += p.rows;
    for (const [op, ms] of Object.entries(p.ms)) cpu[op] = (cpu[op] || 0) + ms;
  }
  if (opt("--results")) fs.writeFileSync(opt("--results"), JSON.stringify(results, null, 1) + "\n");
  const ledger = L.ledgerIndex(L.readLedger()).chunks || {};
  const problems = L.compareWithLedger("chunk", results, oracleChunks(ctx), ledger);
  for (const p of problems.slice(0, 200)) console.log(p);
  if (problems.length > 200) console.log("... " + (problems.length - 200) + " more");
  const ledgered = Object.keys(results).filter((k) => ledger[k]).length;
  console.log("tier B: " + rows + " rows in " + Object.keys(results).length + " chunks (" + ledgered + " ledgered), "
    + ctx.list.length + " tasks on " + n + " workers, wall " + (wallMs / 1000).toFixed(1) + " s, CPU by op (s): "
    + Object.entries(cpu).map(([op, ms]) => op + " " + (ms / 1000).toFixed(1)).join(", ") + ". "
    + (problems.length ? problems.length + " problems" : "green"));
  return problems.length ? 1 : 0;
}

if (require.main === module) {
  main(process.argv.slice(2)).then((code) => { if (code !== undefined) process.exitCode = code; },
    (error) => { console.error(error); process.exitCode = 1; });
}
