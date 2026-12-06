"use strict";
// The delta gate through the real entry point: the parent's copy selects and runs the rows, a head that plants a
// weaker selector changes nothing, and a change the delta cannot vouch for falls back to the whole-range rows.
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const test = require("node:test");
const { lane, git } = require("./run-merge-gate.fixture.js");
const gateStamp = require("./lib/gate-stamp.js");
const impact = require("./lib/impact-manifest.js");

const commitAll = (repo, message) => {
  git(repo, "add", ".");
  git(repo, "commit", "-qm", message);
  return git(repo, "rev-parse", "HEAD");
};
const runGate = (l, args) => spawnSync("scripts/verify/run-merge-gate.sh", args, { cwd: l.repo, env: l.env, encoding: "utf8" });
// lane() seals PARENTODO_DEV_LOCK_PATH to a lock of this test's own, so the gate never waits on the real one.
const head = (l) => git(l.repo, "rev-parse", "HEAD");
const tree = (l) => git(l.repo, "rev-parse", "HEAD^{tree}");

// A tier tool that sizes a docs-only range t0 and anything else full. merge-gate.js runs the base commit's copy, so
// the normal run on the parent sees the functions change and the delta run on the parent sees only the docs commit.
function shortTier() {
  return [
    "#!/usr/bin/env node",
    "const { spawnSync } = require('node:child_process');",
    "const [, , , base, hd] = process.argv;",
    "const files = spawnSync('git', ['diff', '--name-only', base, hd], { encoding: 'utf8' }).stdout.split('\\n').filter(Boolean);",
    "const docs = files.length > 0 && files.every((file) => file.startsWith('docs/'));",
    "console.log((docs",
    "  ? ['TIER=T0', 'TOKENS=', 'TRACK=A', 'REASON=Only docs changed.', 'GATE=t0', 'ACCEPTS=t0,t1,t2,full,calendar', 'STEP=echo docs-row']",
    "  : ['TIER=T3', 'TOKENS=logic', 'TRACK=A', 'REASON=Logic changed.', 'GATE=full', 'ACCEPTS=full,calendar']).join('\\n'));",
    "",
  ].join("\n");
}

// A docs commit on top of a gated parent, and the parent sha.
function docsDelta(l, name = "docs/note.md") {
  fs.mkdirSync(path.join(l.repo, path.dirname(name)), { recursive: true });
  fs.writeFileSync(path.join(l.repo, name), "a note\n");
  return commitAll(l.repo, "docs: " + name);
}

test("a docs delta on a gated parent runs only the docs row, records the t0 stamp for the parent, and names the delta", (t) => {
  const l = lane(t, ["echo full-row"], {}, { baseTool: shortTier() });
  const first = runGate(l, ["--base", "dev/build"]);
  assert.equal(first.status, 0, first.stdout + first.stderr);
  const parent = head(l);
  const parentTree = git(l.repo, "rev-parse", parent + "^{tree}");
  const deltaHead = docsDelta(l);
  const r = runGate(l, ["--delta", parent]);
  assert.equal(r.status, 0, r.stdout + r.stderr);
  const refs = git(l.repo, "for-each-ref", "--format=%(refname)", "refs/gates/").split("\n");
  const base = git(l.repo, "rev-parse", "dev/build");
  assert.ok(refs.includes("refs/gates/t0/" + tree(l) + "/" + base), r.stdout + r.stderr);
  assert.match(r.stdout, /\[gate\] passed +1\/1 echo docs-row/);
  assert.doesNotMatch(r.stdout, /\[gate\] (start|passed) .*echo full-row/);
  const reason = "the delta's T0 gate does not run it; the parent stamp refs/gates/full/" + parentTree + " covers the parent tree";
  assert.match(r.stdout, new RegExp("\\[gate\\] skip +echo full-row +" + reason.replace(/[.*+?^${}()|[\]\\]/g, "\\$&")));
  assert.match(r.stdout, new RegExp("run-merge-gate: delta " + parent.slice(0, 12) + "\\.\\." + deltaHead.slice(0, 12) + " parent=refs/gates/full/" + parentTree + " rows=1 skipped=1"));
  const manifest = JSON.parse(fs.readFileSync(impact.manifestPath(l.repo, "t0", tree(l), base), "utf8"));
  assert.equal(manifest.base, parent);
  assert.equal(manifest.head, deltaHead);
  assert.equal(manifest.tree, tree(l));
  assert.deepEqual(manifest.rows, ["echo docs-row"]);
  assert.equal(manifest.delta.parent, parent);
  assert.equal(manifest.delta.parentStamp, "refs/gates/full/" + parentTree);
  assert.equal(manifest.delta.wholeGate, "full");
  assert.equal(manifest.delta.fallback, null);
  assert.equal(manifest.delta.base, git(l.repo, "rev-parse", "dev/build"));
  assert.deepEqual(manifest.delta.rows, ["echo docs-row"]);
  assert.deepEqual(manifest.delta.skipped, [{ row: "echo full-row", reason }]);
  const tag = git(l.repo, "cat-file", "tag", git(l.repo, "rev-parse", "refs/gates/t0/" + tree(l) + "/" + base));
  assert.match(tag, new RegExp("^delta=" + parent + "$", "m"));
  assert.match(tag, /^delta-stamp=refs\/gates\/full\/.+$/m);
  assert.match(tag, new RegExp("^delta-base=" + base + "$", "m"));
  assert.match(tag, /^delta-evidence=.+$/m);
});

test("a head that plants a zero-row selector and a marker runner still runs the parent copy's full rows", (t) => {
  const l = lane(t, ["echo full-row"], {}, { baseTool: shortTier() });
  assert.equal(runGate(l, ["--base", "dev/build"]).status, 0);
  const parent = head(l);
  fs.writeFileSync(path.join(l.repo, "scripts/verify/merge-gate.js"), 'console.log("TIER=T0\\nTOKENS=\\nTRACK=A\\nREASON=head\\nGATE=t0\\nACCEPTS=t0\\nSTEP=echo head-sel-row");\n');
  fs.writeFileSync(path.join(l.repo, "scripts/verify/gate-runner.js"), 'require("node:fs").writeFileSync(' + JSON.stringify(path.join(l.dir, "head-runner-ran")) + ", \"x\");\n");
  commitAll(l.repo, "plant a weaker selector");
  const r = runGate(l, ["--delta", parent]);
  assert.equal(r.status, 0, r.stdout + r.stderr);
  assert.match(r.stdout, /passed .* echo full-row/);
  assert.doesNotMatch(r.stdout, /head-sel-row/);
  assert.equal(fs.existsSync(path.join(l.dir, "head-runner-ran")), false, "the head's gate-runner ran");
  assert.match(r.stdout, /delta fallback: the delta changes the gate's trust chain: scripts\/verify\/(gate-runner|merge-gate)\.js/);
  const manifest = JSON.parse(fs.readFileSync(impact.manifestPath(l.repo, "full", tree(l), ""), "utf8"));
  assert.match(manifest.delta.fallback, /trust chain: scripts\/verify\/(gate-runner|merge-gate)\.js/);
});

test("a parent copy without delta support runs the whole-range gate from that copy and says the selection was unavailable", (t) => {
  const l = lane(t, ["echo full-row"], {}, { baseTool: shortTier() });
  const stub = [
    "#!/usr/bin/env node",
    'const { spawnSync } = require("node:child_process");',
    "if (require.main === module) {",
    '  if (process.argv[2] === "--plan") {',
    '    const base = spawnSync("git", ["rev-parse", process.argv[3] || "dev/build"], { encoding: "utf8" }).stdout.trim();',
    '    console.log(["BASE=" + base, "TIER=T3", "TOKENS=logic", "TRACK=A", "REASON=stub plan", "GATE=full", "ACCEPTS=full,calendar", "STEP=echo full-row"].join("\\n"));',
    "  } else {",
    '    console.error("usage: stub");',
    "    process.exit(2);",
    "  }",
    "}",
    'module.exports = { recordStamp: () => "refs/gates/full/stub" };',
    "",
  ].join("\n");
  fs.writeFileSync(path.join(l.repo, "scripts/verify/merge-gate.js"), stub);
  commitAll(l.repo, "parent without delta");
  const parent = head(l);
  const parentTree = git(l.repo, "rev-parse", parent + "^{tree}");
  assert.ok(gateStamp.write(l.repo, "refs/gates/full/" + parentTree, "HEAD"), "no parent stamp written");
  docsDelta(l);
  const r = runGate(l, ["--delta", parent]);
  assert.equal(r.status, 0, r.stdout + r.stderr);
  assert.match(r.stdout, /run-merge-gate: delta selection unavailable: .*lacks --delta-plan or --delta.*whole-range gate runs from that copy/);
  assert.match(r.stdout, /passed .* echo full-row/);
});

test("a parent copy that cannot be extracted runs the whole-range gate from this tree and says the selection was unavailable", (t) => {
  const l = lane(t, ["echo full-row"], {}, { baseTool: shortTier() });
  // The parent tree has no gate-runner.js, so the copy cannot run a delta; the delta commit restores it so this tree can.
  fs.rmSync(path.join(l.repo, "scripts/verify/gate-runner.js"));
  commitAll(l.repo, "parent without a gate runner");
  const parent = head(l);
  fs.copyFileSync(path.join(__dirname, "gate-runner.js"), path.join(l.repo, "scripts/verify/gate-runner.js"));
  docsDelta(l);
  const r = runGate(l, ["--delta", parent]);
  assert.equal(r.status, 0, r.stdout + r.stderr);
  assert.match(r.stdout, /run-merge-gate: delta selection unavailable: .*could not be extracted.*whole-range gate runs from this tree/);
  assert.match(r.stdout, /passed .* echo full-row/);
});

test("a gate-path delta runs the full rows and its record names the path as the fallback", (t) => {
  const l = lane(t, ["echo full-row"], {}, { baseTool: shortTier() });
  assert.equal(runGate(l, ["--base", "dev/build"]).status, 0);
  const parent = head(l);
  fs.writeFileSync(path.join(l.repo, "scripts/verify/risk-tier.js"), "// the gate tool moved under a delta\n");
  commitAll(l.repo, "move the tier tool");
  const r = runGate(l, ["--delta", parent]);
  assert.equal(r.status, 0, r.stdout + r.stderr);
  assert.match(r.stdout, /passed .* echo full-row/);
  const refs = git(l.repo, "for-each-ref", "--format=%(refname)", "refs/gates/").split("\n");
  assert.ok(refs.includes("refs/gates/full/" + tree(l)), r.stdout + r.stderr);
  const manifest = JSON.parse(fs.readFileSync(impact.manifestPath(l.repo, "full", tree(l), ""), "utf8"));
  assert.equal(manifest.delta.fallback, "the delta changes the gate's trust chain: scripts/verify/risk-tier.js");
  assert.deepEqual(manifest.delta.skipped, []);
});

const withoutMachineProblem = (l) => {
  const file = path.join(l.repo, "scripts/verify/gate-runner.js");
  fs.writeFileSync(file, fs.readFileSync(file, "utf8").replace("machineProblem(plan, machineIsM4())", "null").replaceAll("machineProblem", "machineGone"));
  commitAll(l.repo, "parent from before the machine rule");
  const parent = head(l);
  const parentTree = git(l.repo, "rev-parse", parent + "^{tree}");
  assert.ok(gateStamp.write(l.repo, "refs/gates/full/" + parentTree, "HEAD"), "no parent stamp written");
  docsDelta(l);
  return parent;
};

test("a parent copy without the machine rule is refused off the M4, before any row and any stamp", (t) => {
  const l = lane(t, ["echo full-row"], {}, { baseTool: shortTier(), m4: false });
  const parent = withoutMachineProblem(l);
  const r = runGate(l, ["--delta", parent]);
  assert.equal(r.status, 2, r.stdout + r.stderr);
  assert.match(r.stderr, /^run-merge-gate: .*machine rule.*Fix: /m);
  assert.doesNotMatch(r.stdout, /docs-row|full-row/);
  assert.equal(git(l.repo, "for-each-ref", "--format=%(refname)", "refs/gates/"), "refs/gates/full/" + git(l.repo, "rev-parse", parent + "^{tree}"));
});

test("a parent copy without the machine rule still runs on the M4", (t) => {
  const l = lane(t, ["echo full-row"], {}, { baseTool: shortTier() });
  const parent = withoutMachineProblem(l);
  const r = runGate(l, ["--delta", parent]);
  assert.equal(r.status, 0, r.stdout + r.stderr);
  assert.match(r.stdout, /passed .* echo full-row/);
});
