"use strict";
// The gate fixtures copy a hand-kept subset of scripts/verify into a temp repo. merge-gate.js and gate-runner.js load
// their requires at start, so a module missing from a list kills the gate child inside that fixture. This walks the
// relative requires of every listed script, transitively, and names each file a list omits. A module the gate gains
// therefore cannot be forgotten: this test fails until every list carries it.
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const test = require("node:test");
const { SCRIPTS } = require("./run-merge-gate.fixture.js");
const { GATE } = require("./merge-gate.fixture.js");
const { TOOLS } = require("./land-ff.fixture.js");
const { ARMED_FILES, scriptsRoot } = require("../build/git-hooks.fixture.js");

const repoRoot = path.resolve(__dirname, "../..");
const repoPath = (file) => path.relative(repoRoot, file).split(path.sep).join("/");
const REQUIRES = /(?:require\s*\(\s*|from\s+|import\s*\(\s*|import\s+)["'](\.[^"']*)["']/g;

// Every file the entries load through a relative require, the entries included.
function requireClosure(entries) {
  const seen = new Set();
  const visit = (file) => {
    if (seen.has(file)) return;
    seen.add(file);
    for (const [, spec] of fs.readFileSync(file, "utf8").matchAll(REQUIRES)) {
      const target = path.resolve(path.dirname(file), spec);
      assert.ok(fs.existsSync(target), `${repoPath(file)} requires ${spec}, which names no file`);
      visit(target);
    }
  };
  for (const entry of entries) visit(entry);
  return [...seen];
}

const copies = (names) => Object.fromEntries(names.map((name) => ["scripts/verify/" + name, path.join(__dirname, name)]));
const LISTS = [
  // lane() copies clean-env.js beside the list, and writes its own diff-risk.js, because gate-runner.js loads clean-env.
  { name: "run-merge-gate.fixture.js SCRIPTS", files: copies(SCRIPTS), beside: ["scripts/build/lib/clean-env.js", "scripts/verify/diff-risk.js"] },
  { name: "merge-gate.fixture.js GATE", files: GATE, beside: [] },
  { name: "land-ff.fixture.js TOOLS", files: TOOLS, beside: [] },
  // buildArmedRepo copies js-tokens.js beside its list, for check-split-equivalence.js.
  { name: "git-hooks.fixture.js buildArmedRepo", files: Object.fromEntries(ARMED_FILES.map((file) => ["scripts/" + file, path.join(scriptsRoot, file)])), beside: ["functions/tools/js-tokens.js"] },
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
