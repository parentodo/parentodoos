// The run-merge-gate.sh names below are expected message text; this file starts no lock taker, so it needs no
// PARENTODO_DEV_LOCK_PATH of its own.
"use strict";
// The delta gate's selection: which head a gated parent can narrow, which changes forbid narrowing, what runs and
// what the record says. The parent's stamp and the whole-range gate are decided by the tools at the parent and base
// commits, never by the head's copies.
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const test = require("node:test");
const { git, put, GATE, repoWithLane, stamp } = require("./lib/merge-gate-harness.js");
const { deltaPlan, deltaForbidden, stampsOnTree, recordStamp, gatePassed } = require("./merge-gate.js");
const gateStamp = require("./lib/gate-stamp.js");
const impact = require("./lib/impact-manifest.js");
const { changedPaths } = require("./lib/changed-paths.js");
const { GATES } = require("./diff-risk.js");

const commit = (repo, message) => {
  git(repo, "add", ".");
  git(repo, "commit", "-qm", message);
  return git(repo, "rev-parse", "HEAD");
};

// dev/build D0 -> parent (stamped) -> delta head. The lane change is a functions file, so a docs delta is a real
// narrowing of a full-range gate. parentFiles adds a path to the parent commit; card is the stamp kind on it.
function gatedLane(t, { parentFiles = ["functions/src/change.js"], card = "full", deltaFiles = { "docs/note.md": "a note\n" } } = {}) {
  const repo = repoWithLane(parentFiles, GATE);
  git(repo, "checkout", "-q", "lane");
  const parent = git(repo, "rev-parse", "HEAD");
  const base = git(repo, "rev-parse", "dev/build");
  // A short or harness stamp names its base in the ref; a product stamp does not (merge-gate.js stampRef). The record
  // also names the range it was gated from, which is what lets a delta check the parent covered the whole-range base.
  const ref = "refs/gates/" + card + "/" + treeOf(repo, parent) + (["t0", "t1", "t2", "harness"].includes(card) ? "/" + base : "");
  assert.ok(gateStamp.write(repo, ref, "HEAD", { base }), "no parent stamp written");
  for (const [rel, text] of Object.entries(deltaFiles)) put(repo, rel, text);
  const head = commit(repo, "delta");
  return { repo, parent, head, base };
}

const run = (repo, ...args) => spawnSync(process.execPath, ["scripts/verify/merge-gate.js", ...args], { cwd: repo, encoding: "utf8" });
const treeOf = (repo, rev) => git(repo, "rev-parse", rev + "^{tree}");

test("a parent that is not a commit, and a parent that is not an ancestor, are refused with the fix", (t) => {
  const { repo, base } = gatedLane(t);
  const missing = run(repo, "--delta-plan", "nosuchrev");
  assert.equal(missing.status, 2, missing.stdout + missing.stderr);
  assert.equal(missing.stderr.trim(), "DELTA: nosuchrev is not a commit here. Fix: git fetch, or name the gated parent commit.");

  git(repo, "checkout", "-q", "-b", "side", base);
  put(repo, "docs/side.md", "side\n");
  const side = commit(repo, "side");
  git(repo, "checkout", "-q", "lane");
  const offLine = run(repo, "--delta-plan", side);
  assert.equal(offLine.status, 2, offLine.stdout + offLine.stderr);
  assert.equal(offLine.stderr.trim(), "DELTA: the parent " + side + " is not an ancestor of HEAD, so parent..HEAD is not a delta. Fix: run the gate over base..HEAD instead: scripts/verify/run-merge-gate.sh --base dev/build.");
});

test("a parent that is the head, and a base above the parent, are refused with the fix", (t) => {
  const { repo, parent, head } = gatedLane(t);
  const same = run(repo, "--delta-plan", head);
  assert.equal(same.status, 2, same.stdout + same.stderr);
  assert.equal(same.stderr.trim(), "DELTA: the parent " + head + " is the head, so parent..HEAD is empty. Fix: name the gated parent commit before the delta, or run the full gate: scripts/verify/run-merge-gate.sh --base dev/build.");

  const wrongBase = run(repo, "--delta-plan", parent, "--base", head);
  assert.equal(wrongBase.status, 2, wrongBase.stdout + wrongBase.stderr);
  assert.equal(wrongBase.stderr.trim(), "DELTA: " + head + " is not an ancestor of the parent " + parent + ", so the parent is not inside base..HEAD. Fix: name the base the lane branched from.");
});

test("a parent tree with no passing gate stamp is refused and names the full gate", (t) => {
  const repo = repoWithLane(["functions/src/change.js"], GATE);
  git(repo, "checkout", "-q", "lane");
  const parent = git(repo, "rev-parse", "HEAD");
  put(repo, "docs/note.md", "a note\n");
  commit(repo, "delta");
  const r = run(repo, "--delta-plan", parent);
  assert.equal(r.status, 2, r.stdout + r.stderr);
  assert.equal(r.stderr.trim(), "DELTA: the parent " + parent + " has no passing gate stamp on its tree " + treeOf(repo, parent) + ". Fix: gate the parent first, or run the full gate: scripts/verify/run-merge-gate.sh --base dev/build.");
});

test("a gated parent plus a docs delta narrows to the t0 rows and lists the whole-range rows it skips", (t) => {
  const { repo, parent, base } = gatedLane(t);
  const parentTree = treeOf(repo, parent);
  const plan = deltaPlan(repo, parent, "HEAD", "dev/build");
  assert.equal(plan.error, undefined);
  assert.equal(plan.gate, "t0");
  assert.ok(plan.steps.length > 0, "the delta plan ran no row");
  assert.equal(plan.parent, parent);
  assert.equal(plan.base, base);
  assert.equal(plan.stampBase, base);
  assert.equal(plan.wholeGate, "full");
  assert.equal(plan.fallback, null);
  assert.equal(plan.parentStamp, "refs/gates/full/" + parentTree);
  assert.ok(plan.skipped.length > 0, "the whole-range rows the delta drops are not recorded");
  for (const skip of plan.skipped) {
    assert.ok(skip.row && skip.reason);
    assert.ok(!plan.steps.includes(skip.row), "a row that runs is also skipped: " + skip.row);
  }
  const rows = plan.skipped.map((skip) => skip.row);
  assert.deepEqual([...new Set(rows)], rows, "the skipped rows are not deduped");
  const reason = "the delta's T0 gate does not run it; the parent stamp refs/gates/full/" + parentTree + " covers the parent tree";
  assert.ok(plan.skipped.some((skip) => skip.reason === reason), JSON.stringify(plan.skipped));
  assert.deepEqual(stampsOnTree(repo, parentTree, base), ["full"]);
});

test("a parent stamp that does not cover the whole-range gate falls back to the whole-range rows", (t) => {
  const { repo, parent, base } = gatedLane(t, { card: "t0" });
  const plan = deltaPlan(repo, parent, "HEAD", "dev/build");
  assert.equal(plan.error, undefined);
  assert.ok(plan.fallback, "a t0 stamp covered a full-range gate");
  assert.match(plan.fallback, /does not cover the full gate/);
  assert.equal(plan.wholeGate, "full");
  assert.equal(plan.gate, "full");
  assert.equal(plan.stampBase, base);
  assert.deepEqual(plan.skipped, []);
  assert.ok(plan.steps.length > 0);
  assert.equal(plan.parentStamp, "refs/gates/t0/" + treeOf(repo, parent) + "/" + base);
});

test("a fallback over a short whole-range gate forces the full rows, never a short gate", (t) => {
  const repo = repoWithLane(["docs/a.md"], GATE);
  git(repo, "checkout", "-q", "lane");
  const parent = git(repo, "rev-parse", "HEAD");
  const base = git(repo, "rev-parse", "dev/build");
  // A harness stamp does not cover a t0 gate, so the delta falls back over a docs-only whole range. A harness record
  // needs its track and an impact sha (gate-stamp.js), so write it directly rather than through the harness helper.
  assert.ok(gateStamp.write(repo, "refs/gates/harness/" + treeOf(repo, parent) + "/" + base, "HEAD", { track: "B", impact: "a".repeat(64) }), "no harness stamp written");
  put(repo, "docs/b.md", "b\n");
  commit(repo, "delta");
  const plan = deltaPlan(repo, parent, "HEAD", "dev/build");
  assert.equal(plan.error, undefined);
  assert.equal(plan.wholeGate, "t0", JSON.stringify({ gate: plan.gate, tier: plan.tier, lines: plan.lines, reason: plan.reason, fallback: plan.fallback }));
  assert.match(plan.fallback, /does not cover the t0 gate/);
  assert.equal(plan.gate, "full");
  assert.equal(plan.track, "A");
  assert.deepEqual(plan.steps, GATES.full);
  assert.deepEqual(plan.skipped, []);
  assert.equal(plan.stampBase, base);
});

test("deltaForbidden names every trust-chain and policy owner, and leaves docs and test files alone", () => {
  for (const file of ["scripts/verify/merge-gate.js", "scripts/verify/risk-tier.js", "scripts/verify/two-track-gate.js", "scripts/verify/lib/gate-stamp.js", "scripts/build/git-hooks/pre-commit", "scripts/build/build-paths.sh", ".githooks/pre-commit", "functions/tools/x.js"]) {
    assert.match(deltaForbidden({ paths: [file] }), /trust chain: /, file);
  }
  for (const file of ["docs/agents/issue-tracker.md", "docs/.obsidian/app.json", "parentodo-ios/.claude/settings.json", "some/skills/x/SKILL.md", "a/hooks/x.sh", ".agents/playbooks/x.md", "AGENTS.md", "parentodo-ios/CLAUDE.md", "README.md", "GLOSSARY.md"]) {
    assert.match(deltaForbidden({ paths: [file] }), /policy or agent configuration: /, file);
  }
  assert.match(deltaForbidden({ tokens: ["unknown"] }), /unknown path/);
  assert.match(deltaForbidden({ track: "B" }), /track B/);
  assert.match(deltaForbidden({ paths: ["docs/link"], links: ["docs/link"] }), /symlink: docs\/link/);
  assert.equal(deltaForbidden({ paths: ["docs/a.md"] }), null);
  assert.equal(deltaForbidden({ paths: ["scripts/verify/a.test.js", "scripts/build/a.fixture.js"] }), null);
});

test("--delta-plan prints the parent, the stamp, the skipped rows and the steps, and the fallback line when it runs", (t) => {
  const { repo, parent } = gatedLane(t);
  const parentTree = treeOf(repo, parent);
  const narrow = run(repo, "--delta-plan", parent, "--base", "dev/build");
  assert.equal(narrow.status, 0, narrow.stdout + narrow.stderr);
  for (const prefix of ["BASE=", "TIER=", "TOKENS=", "TRACK=A", "REASON=", "GATE=", "ACCEPTS=", "DELTA-PARENT=" + parent, "DELTA-STAMP=refs/gates/full/" + parentTree, "DELTA-WHOLE-GATE=full"]) {
    assert.match(narrow.stdout, new RegExp("^" + prefix.replace(/[.*+?^${}()|[\]\\]/g, "\\$&"), "m"), prefix + " missing from:\n" + narrow.stdout);
  }
  assert.match(narrow.stdout, /^SKIP-ROW=.+$/m);
  assert.match(narrow.stdout, /^SKIP-WHY=.+$/m);
  assert.match(narrow.stdout, /^STEP=.+$/m);
  assert.doesNotMatch(narrow.stdout, /^DELTA-FALLBACK=/m);

  const fallbackLane = gatedLane(t, { card: "t0" });
  const fallback = run(fallbackLane.repo, "--delta-plan", fallbackLane.parent, "--base", "dev/build");
  assert.equal(fallback.status, 0, fallback.stdout + fallback.stderr);
  assert.match(fallback.stdout, /^DELTA-FALLBACK=the parent stamp refs\/gates\/t0\/.+ does not cover the full gate$/m);
  assert.doesNotMatch(fallback.stdout, /^SKIP-ROW=/m);
});

test("a delta plan the parent tool cannot compute falls back to the whole-range rows", (t) => {
  const { repo, parent } = gatedLane(t, { parentFiles: ["functions/src/change.js", "scripts/verify/risk-tier.js"] });
  const plan = deltaPlan(repo, parent, "HEAD", "dev/build");
  assert.equal(plan.error, undefined);
  assert.ok(plan.fallback, "a plan with no verdict narrowed the gate");
  assert.match(plan.fallback, /could not be computed: the tier tool of the parent .* gave no verdict/);
  // The whole-range plan decides: the parent's own range touches scripts/verify, so it is the harness gate.
  assert.equal(plan.gate, plan.wholeGate);
  assert.ok(plan.steps.length > 0);
  assert.deepEqual(plan.skipped, []);
  const cli = run(repo, "--delta-plan", parent);
  assert.equal(cli.status, 0, cli.stdout + cli.stderr);
  assert.match(cli.stdout, /^DELTA-FALLBACK=the delta plan could not be computed: the tier tool of the parent .* gave no verdict$/m);
});

test("the delta manifest is reproducible, carries the delta object, and the tag carries delta and delta-stamp", (t) => {
  const { repo, parent, head, base } = gatedLane(t);
  const plan = deltaPlan(repo, parent, "HEAD", "dev/build");
  assert.equal(plan.error, undefined);
  const tree = treeOf(repo, head);
  const changed = changedPaths({ root: repo, from: parent + ".." + head });
  const build = () => impact.build({ root: repo, base: parent, head, tree, tier: plan.tier, gate: plan.gate, track: plan.track, rows: plan.steps, delta: plan, changed });
  const first = build();
  const second = build();
  assert.equal(first.sha, second.sha, "the same input gave another sha");
  assert.deepEqual(Object.keys(first.manifest.delta), ["parent", "parentStamp", "wholeGate", "fallback", "base", "head", "tree", "rows", "skipped"]);
  assert.equal(first.manifest.base, parent);
  assert.equal(first.manifest.head, head);
  assert.equal(first.manifest.tree, tree);
  assert.equal(first.manifest.delta.parent, parent);
  assert.equal(first.manifest.delta.parentStamp, plan.parentStamp);
  assert.equal(first.manifest.delta.base, base);
  assert.equal(first.manifest.delta.head, head);
  assert.equal(first.manifest.delta.tree, tree);
  assert.deepEqual(first.manifest.delta.rows, plan.steps);
  assert.deepEqual(first.manifest.delta.skipped, plan.skipped.map((skip) => ({ row: skip.row, reason: skip.reason })));
  const plain = impact.build({ root: repo, base: parent, head, tree, tier: plan.tier, gate: plan.gate, track: plan.track, rows: plan.steps });
  assert.equal("delta" in plain.manifest, false, "a non-delta manifest gained the delta key");

  const ref = recordStamp(repo, plan.gate, plan.stampBase, first.manifest, [], plan.track, { delta: { parent, stamp: plan.parentStamp } });
  assert.equal(ref, "refs/gates/t0/" + tree + "/" + base);
  assert.equal(gateStamp.state(repo, ref), "stamp");
  const tag = git(repo, "cat-file", "tag", git(repo, "rev-parse", ref));
  assert.match(tag, new RegExp("^delta=" + parent + "$", "m"));
  assert.match(tag, new RegExp("^delta-stamp=" + plan.parentStamp.replace(/[.*+?^${}()|[\]\\]/g, "\\$&") + "$", "m"));
  // The record is self-contained: a reviewer on another Mac reads the rows and the skipped reasons from the tag alone,
  // with the local impact manifest gone.
  assert.match(tag, new RegExp("^delta-base=" + base + "$", "m"));
  const line = tag.split("\n").find((l) => l.startsWith("delta-evidence="));
  assert.ok(line, "the delta record carries no evidence line");
  const evidence = JSON.parse(line.slice("delta-evidence=".length));
  assert.deepEqual(evidence.rows, plan.steps);
  assert.deepEqual(evidence.skipped, plan.skipped.map((skip) => ({ row: skip.row, reason: skip.reason })));
  fs.rmSync(impact.manifestPath(repo, plan.gate, tree, plan.stampBase), { force: true });
  assert.equal(gateStamp.read(repo, ref).delta.evidence.skipped.length, plan.skipped.length, "the skipped reasons live only in the local manifest");
});

// A replace ref is local state that swaps one object for another, and every trust-chain reader disables it. The delta
// decides the parent's stamp, ancestry, tree and changed paths, so it must read the real objects too.
test("a replace ref cannot swap the parent tree, its stamp or the delta paths", (t) => {
  const { repo, parent } = gatedLane(t);
  const realTree = treeOf(repo, parent);
  const before = deltaPlan(repo, parent, "HEAD", "dev/build");
  assert.equal(before.error, undefined, before.error);
  git(repo, "checkout", "-q", "-b", "decoy", "dev/build");
  put(repo, "functions/src/decoy.js", "2\n");
  const decoy = commit(repo, "a decoy tree without a stamp");
  git(repo, "checkout", "-q", "lane");
  git(repo, "replace", "-f", parent, decoy);
  const after = deltaPlan(repo, parent, "HEAD", "dev/build");
  assert.equal(after.error, undefined, after.error);
  assert.equal(after.tree, realTree, "the replaced parent tree was used");
  assert.equal(after.parentStamp, "refs/gates/full/" + realTree);
  assert.equal(after.gate, before.gate);
  assert.deepEqual(after.steps, before.steps);
  assert.deepEqual(after.skipped, before.skipped);

  // The inverse. The real parent tree has no stamp and the decoy tree does. A replace-aware read would accept the
  // decoy stamp; the delta must refuse on the real tree.
  const bare = repoWithLane(["functions/src/change.js"], GATE);
  git(bare, "checkout", "-q", "lane");
  const bareParent = git(bare, "rev-parse", "HEAD");
  const bareTree = treeOf(bare, bareParent);
  put(bare, "docs/note.md", "a note\n");
  commit(bare, "delta");
  git(bare, "checkout", "-q", "-b", "decoy", "dev/build");
  put(bare, "functions/src/decoy.js", "2\n");
  const bareDecoy = commit(bare, "a decoy tree with a stamp");
  git(bare, "checkout", "-q", "lane");
  stamp(bare, "full", bareDecoy);
  git(bare, "replace", "-f", bareParent, bareDecoy);
  const refused = deltaPlan(bare, bareParent, "HEAD", "dev/build");
  assert.match(refused.error || "", new RegExp("has no passing gate stamp on its tree " + bareTree));
});

// dev/build B -> C (a server change) -> P (Models, full tier but no server path) -> H (Models). The parent was gated
// C..P by default, so its rows never saw C's server change; the whole range B..H needs the emulator because of C.
// gatedFrom "whole" stamps the parent as gated from B instead.
function rangeDeltaLane(gatedFrom = "short") {
  const repo = repoWithLane(["docs/pre.md"], GATE);
  git(repo, "checkout", "-q", "lane");
  const base = git(repo, "rev-parse", "dev/build");
  put(repo, "functions/src/emulator.js", "1\n");
  const shortBase = commit(repo, "server change before the parent's gate base");
  put(repo, "parentodo-ios/Parentodo/Sources/Models/ScheduleShift.swift", "shift\n");
  const parent = commit(repo, "models");
  const parentStamp = "refs/gates/full/" + treeOf(repo, parent);
  const parentBase = gatedFrom === "whole" ? base : shortBase;
  assert.ok(gateStamp.write(repo, parentStamp, "HEAD", { base: parentBase }), "no parent stamp written");
  put(repo, "parentodo-ios/Parentodo/Sources/Models/OtherShift.swift", "other\n");
  const head = commit(repo, "models delta");
  return { repo, base, shortBase, parent, parentBase, parentStamp, head, tree: treeOf(repo, head) };
}

const shortParentLane = () => rangeDeltaLane();

test("a delta falls back when the parent stamp's range does not reach the whole-range base", (t) => {
  const { repo, base, shortBase, parent } = shortParentLane();
  const plan = deltaPlan(repo, parent, "HEAD", "dev/build");
  assert.equal(plan.error, undefined, plan.error);
  assert.equal(plan.wholeGate, "full");
  assert.match(plan.fallback || "", new RegExp("was gated from " + shortBase + ", which does not reach the whole-range base " + base));
  assert.equal(plan.gate, "full");
  assert.ok(plan.steps.some((row) => /run-functions-emulator-suite/.test(row)), "the fallback dropped the emulator row the whole range needs");
  assert.deepEqual(plan.skipped, []);
  assert.equal(plan.stampBase, base);
});

const deltaManifest = ({ base, parent, parentStamp, head, tree }) => ({
  base: parent, head, tree, tier: "T3", gate: "full", track: "A", rows: [], checks: [], functionsTests: [], pins: [], quarantine: [],
  delta: { parent, parentStamp, wholeGate: "full", fallback: null, base, head, tree, rows: [], skipped: [] },
});

test("admission refuses a delta whose parent stamp's range does not reach the whole-range base", (t) => {
  const { repo, base, parent, parentStamp, head, tree } = shortParentLane();
  const manifest = deltaManifest({ base, parent, parentStamp, head, tree });
  const ref = recordStamp(repo, "full", base, manifest, [], "A", { delta: { parent, stamp: parentStamp } });
  assert.equal(ref, "refs/gates/full/" + tree);
  assert.equal(gatePassed(repo, "full", tree, base), false, "a delta whose parent was gated above the whole-range base landed");
});

test("admission refuses a delta whose named parent stamp is not a passing record", (t) => {
  const repo = repoWithLane(["functions/src/change.js"], GATE);
  git(repo, "checkout", "-q", "lane");
  const base = git(repo, "rev-parse", "dev/build");
  put(repo, "docs/note.md", "a note\n");
  const head = commit(repo, "delta");
  const tree = treeOf(repo, head);
  const parent = git(repo, "rev-parse", "HEAD^");
  const parentStamp = "refs/gates/full/" + treeOf(repo, parent);
  const manifest = deltaManifest({ base, parent, parentStamp, head, tree });
  assert.equal(recordStamp(repo, "full", base, manifest, [], "A", { delta: { parent, stamp: parentStamp } }), "refs/gates/full/" + tree);
  assert.equal(gatePassed(repo, "full", tree, base), false, "a delta with no parent record landed");
});

test("admission accepts a full delta whose parent stamp covers the whole-range base", (t) => {
  const { repo, base, parent, parentStamp, head, tree } = rangeDeltaLane("whole");
  const manifest = deltaManifest({ base, parent, parentStamp, head, tree });
  const ref = recordStamp(repo, "full", base, manifest, [], "A", { delta: { parent, stamp: parentStamp } });
  assert.equal(ref, "refs/gates/full/" + tree);
  assert.equal(gatePassed(repo, "full", tree, base), true);
});

test("a delta record is refused without the impact manifest that names the rows it ran", () => {
  const repo = repoWithLane(["functions/src/change.js"], GATE);
  git(repo, "checkout", "-q", "lane");
  const base = git(repo, "rev-parse", "dev/build");
  assert.throws(
    () => recordStamp(repo, "full", base, null, [], "A", { delta: { parent: base, stamp: "refs/gates/full/" + "0".repeat(40) } }),
    /impact manifest/,
    "a product delta record was written with no manifest",
  );
});

test("a grafts file refuses the delta plan", (t) => {
  const { repo, parent } = gatedLane(t);
  const base = git(repo, "rev-parse", "dev/build");
  const graft = path.join(repo, ".git", "info", "grafts");
  fs.mkdirSync(path.dirname(graft), { recursive: true });
  fs.writeFileSync(graft, base + " " + parent + "\n");
  const plan = deltaPlan(repo, parent, "HEAD", "dev/build");
  assert.match(plan.error || "", /rewrites commit parents, so the gate cannot trust ancestry/);
});
