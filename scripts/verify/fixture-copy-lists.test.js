"use strict";
// The gate and hook fixtures copy a hand-kept subset of the tree into a temp repo. merge-gate.js and gate-runner.js load
// their requires at start, so a module missing from a list kills the gate child inside that fixture. This walks the
// relative requires of every listed Node script, transitively, and names each file a list omits. A module reached
// through a relative require therefore cannot be forgotten: this test fails until every list carries it. A load a
// script makes in a child process or from a shell command is outside this walk.
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const test = require("node:test");
const { SCRIPTS } = require("./run-merge-gate.fixture.js");
const { GATE } = require("./merge-gate.fixture.js");
const { GATE: HARNESS_GATE } = require("./lib/merge-gate-harness.js");
const { TOOLS } = require("./land-ff.fixture.js");
const { ARMED_FILES, HOOK_TREE_FILES, scriptsRoot } = require("../build/git-hooks.fixture.js");

const repoRoot = path.resolve(__dirname, "../..");
const repoPath = (file) => path.relative(repoRoot, file).split(path.sep).join("/");
const REQUIRES = /(?:require\s*\(\s*|from\s+|import\s*\(\s*|import\s+)["'](\.[^"']*)["']/g;

// Node loads "./x" as x, x.js, x.json or x/index.js. A directory alone names no module body.
function resolveRequired(from, spec) {
  const base = path.resolve(path.dirname(from), spec);
  const found = [base, base + ".js", base + ".json", path.join(base, "index.js")].find((file) => fs.existsSync(file) && fs.statSync(file).isFile());
  assert.ok(found, `${repoPath(from)} requires ${spec}, which names no file`);
  return found;
}

// Every file the entries load through a relative require, the entries included.
function requireClosure(entries) {
  const seen = new Set();
  const visit = (file) => {
    if (seen.has(file)) return;
    seen.add(file);
    for (const [, spec] of fs.readFileSync(file, "utf8").matchAll(REQUIRES)) visit(resolveRequired(file, spec));
  };
  for (const entry of entries) visit(entry);
  return [...seen];
}

const copies = (names) => Object.fromEntries(names.map((name) => ["scripts/verify/" + name, path.join(__dirname, name)]));
const fromScriptsRoot = (files) => Object.fromEntries(files.map((file) => ["scripts/" + file, path.join(scriptsRoot, file)]));
const LISTS = [
  // lane() copies clean-env.js beside the list because gate-runner.js loads it, and writes its own diff-risk.js to
  // control the gate rows.
  { name: "run-merge-gate.fixture.js SCRIPTS", files: copies(SCRIPTS), beside: ["scripts/build/lib/clean-env.js", "scripts/verify/diff-risk.js"] },
  { name: "merge-gate.fixture.js GATE", files: GATE, beside: [] },
  { name: "lib/merge-gate-harness.js GATE", files: HARNESS_GATE, beside: [] },
  { name: "land-ff.fixture.js TOOLS", files: TOOLS, beside: [] },
  // Both hook fixtures copy js-tokens.js beside their list, for check-split-equivalence.js.
  { name: "git-hooks.fixture.js buildArmedRepo", files: fromScriptsRoot(ARMED_FILES), beside: ["functions/tools/js-tokens.js"] },
  { name: "git-hooks.fixture.js hookTree", files: fromScriptsRoot(HOOK_TREE_FILES), beside: ["functions/tools/js-tokens.js"] },
];

for (const list of LISTS) {
  test(`${list.name} carries every file its Node scripts load through a relative require`, () => {
    const carried = new Set([...Object.keys(list.files), ...list.beside]);
    const entries = Object.entries(list.files).filter(([rel]) => rel.endsWith(".js")).map(([, from]) => from);
    assert.ok(entries.length > 0, "the list holds no Node script to walk");
    const missing = requireClosure(entries).map(repoPath).filter((rel) => !carried.has(rel));
    assert.deepEqual(missing, [], `${list.name} omits ${missing.join(", ")}`);
  });
}
