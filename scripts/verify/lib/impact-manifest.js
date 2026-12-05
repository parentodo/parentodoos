#!/usr/bin/env node
// The impact target manifest: the exact rows, checks.d ids and selected functions tests a landing range can affect.
// Canonical JSON only (fixed key order, sorted lists, no timestamp and no absolute path), so the same base and head give
// byte-identical bytes and the same sha256. It is the auditable "why only these tests ran" record of a gate.
const crypto = require("node:crypto");
const fs = require("node:fs");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const changedPaths = require("./changed-paths.js");
const quarantine = require("./flaky-quarantine.js");

const VERSION = 1;
const RANGE_BOUND = ["t0", "t1", "t2", "harness"];
const CHECK_ID = /^[0-9][0-9]-[a-z0-9-]+$/;
const sorted = (list) => [...new Set(list)].sort();
const byId = (a, b) => (a[0] < b[0] ? -1 : a[0] > b[0] ? 1 : 0);

/** The checks.d ids in the tree under check. A tree without the folder reaches none. */
function checkIds(root) {
  try {
    return fs.readdirSync(path.join(root, "scripts/verify/checks.d")).filter((name) => name.endsWith(".sh")).map((name) => name.slice(0, -3)).filter((id) => CHECK_ID.test(id)).sort();
  } catch {
    return [];
  }
}

function runChecks(args, all) {
  const only = /(?:^|\s)--only\s+([0-9a-z,-]+)/.exec(args);
  const except = ((/(?:^|\s)--except\s+([0-9a-z,-]+)/.exec(args) || [])[1] || "").split(",").filter(Boolean);
  // An --only id that the tree does not hold reaches nothing; an --except id that it does not hold excludes nothing.
  return (only ? only[1].split(",") : all).filter((id) => all.includes(id) && !except.includes(id));
}

// The static row -> check mapping. hook-tiers.test.js keeps its own independent computation on purpose: the two must
// agree, and sharing a helper would hide a drift behind one edit.
function rowChecks(rows, root = process.cwd()) {
  const all = checkIds(root);
  const out = new Set();
  const add = (id) => all.includes(id) && out.add(id);
  for (const row of rows) {
    if (/(^|\s)scripts\/verify\/verify-arch\.sh(\s|$)/.test(row)) for (const id of ["10-swiftlint", "11-architecture", "14-symlinks", "15-ios-source-scans"]) add(id);
    const runner = /(^|\s)scripts\/verify\/run-checks\.sh\s+(--.*)$/.exec(row);
    if (runner) for (const id of runChecks(runner[2], all)) out.add(id);
    const build = /(^|\s)scripts\/local-build\.sh(\s|$)/.test(row) ? (/--phase\s+(\S+)/.exec(row) || [])[1] : null;
    if (build && build.split(",").includes("functions")) add("50-functions-tests");
    if (/^node scripts\/tools\/generate-tokens\.js --check$/.test(row)) add("41-tokens");
    if (/^scripts\/verify\/check-ds-catalog\.sh$/.test(row)) add("41-tokens");
    if (/^node scripts\/verify\/check-localization-tables\.js$/.test(row)) add("41-tokens");
  }
  return [...out].sort();
}

const changedPathsOf = (root, base, head) => {
  try {
    return changedPaths.changedPaths({ root, from: base + ".." + head });
  } catch {
    return [];
  }
};

// The functions unit tests the changed paths can affect, from the selector the gate uses. A tree without the selector
// selects none; a selector that runs and fails is an error, so the build fails closed instead of under-reporting.
function functionsTestsOf(root, changed) {
  const tool = path.join(root, "scripts/verify/functions-test-deps.js");
  if (!fs.existsSync(tool)) return [];
  const input = changed.length ? changed.join("\0") + "\0" : "";
  const run = spawnSync(process.execPath, [tool, "--select"], { cwd: root, encoding: "utf8", input, maxBuffer: 64 * 1024 * 1024 });
  if (run.status !== 0) throw new Error("functions-test-deps.js --select failed: " + String(run.stderr || "").split("\n")[0]);
  return sorted(run.stdout.split("\n").slice(1).filter(Boolean));
}

// The full registry from the tree under check, sorted by id, each entry as [id, owner, expiry]. It is the input the
// manifest pins: no date, so the same base, head and registry content give the same bytes. The active set at run time is
// separate evidence and goes in the gate tag.
function quarantineEntries(root) {
  const file = path.join(root, quarantine.REGISTRY);
  if (!fs.existsSync(file)) return [];
  return quarantine.parse(fs.readFileSync(file, "utf8"), { exists: quarantine.existsIn(root) })
    .sort((a, b) => (a.id < b.id ? -1 : a.id > b.id ? 1 : 0))
    .map((entry) => [entry.id, entry.owner, entry.expiry]);
}

const normalizeQuarantine = (list) => list.map((entry) => (Array.isArray(entry) ? entry : [entry.id, entry.owner, entry.expiry])).sort(byId);

// delta: the evidence of a run that reused a gated parent, or undefined so a non-delta record keeps its exact bytes.
function manifest({ base, head, tree, tier, gate, track, rows, checks, functionsTests, pins, quarantine: entries, delta }) {
  const record = {
    version: VERSION, base, head, tree, tier, gate, track,
    rows: [...rows], checks: sorted(checks), functionsTests: sorted(functionsTests), pins: sorted(pins), quarantine: normalizeQuarantine(entries),
  };
  if (delta !== undefined) {
    record.delta = {
      parent: delta.parent, parentStamp: delta.parentStamp, wholeGate: delta.wholeGate,
      fallback: delta.fallback === undefined ? null : delta.fallback,
      base: delta.base, head, tree, rows: [...rows],
      skipped: (delta.skipped || []).map((skip) => ({ row: skip.row, reason: skip.reason })),
    };
  }
  return record;
}

const canonical = (record) => JSON.stringify(record);
const digest = (record) => crypto.createHash("sha256").update(canonical(record)).digest("hex");

// The manifest of one plan. changed: the range's changed paths when the caller already listed them; quarantine: the
// full registry entries when a caller (the supervisor) read them with the base copy's parser; delta: a delta run's
// record when the caller has one.
function build({ root = process.cwd(), base, head, tree, tier, gate, track, rows = [], checks, changed, pins = [], quarantine: entries, delta }) {
  const reach = checks === undefined ? rowChecks(rows, root) : checks;
  const functionsTests = reach.includes("50-functions-tests") ? functionsTestsOf(root, changed === undefined ? changedPathsOf(root, base, head) : changed) : [];
  const record = manifest({ base, head, tree, tier, gate, track, rows, checks: reach, functionsTests, pins, quarantine: entries === undefined ? quarantineEntries(root) : entries, delta });
  return { manifest: record, canonical: canonical(record), sha: digest(record) };
}

// <git-common-dir>/parentodo-gate-manifests/<kind>/<tree>[/<base>].json, mirroring the stamp ref.
function manifestPath(root, kind, tree, base) {
  const common = spawnSync("git", ["rev-parse", "--path-format=absolute", "--git-common-dir"], { cwd: root, encoding: "utf8" });
  if (common.status !== 0 || !common.stdout.trim()) return null;
  const rel = path.join("parentodo-gate-manifests", kind, tree + (RANGE_BOUND.includes(kind) ? "/" + base : "")) + ".json";
  return path.join(common.stdout.trim(), rel);
}

// Writes the canonical bytes at the manifest path, tmp then rename. Returns { path, sha } or null.
function write(root, kind, tree, base, record) {
  const file = manifestPath(root, kind, tree, base);
  if (!file) return null;
  fs.mkdirSync(path.dirname(file), { recursive: true });
  const tmp = file + ".tmp." + process.pid;
  fs.writeFileSync(tmp, canonical(record));
  fs.renameSync(tmp, file);
  return { path: file, sha: digest(record) };
}

module.exports = { VERSION, build, canonical, digest, rowChecks, checkIds, functionsTestsOf, quarantineEntries, manifestPath, write };
