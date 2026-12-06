const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const test = require("node:test");

const { fixture, lane, startTrain, approve, cardOf, git, commit, receiptsDir, gateStamp } = require("./train.fixture.js");
const trainManifest = require(path.join(__dirname, "lib", "train-manifest.js"));

// #169: git replace on the lane head showed a decoy tree equal to the base, so changed-paths listed nothing and the
// scripts/ lane escaped the harness gate. The gate plan must see the real lane through a replace ref.
test("#169: a replace ref on the lane head does not hide a scripts lane from the harness gate", (t) => {
  const f = fixture(t);
  const one = lane(f, "tool", "scripts/tool.sh", "#!/bin/sh\n", { message: "chore: tool" });
  const wt = startTrain(f);
  const decoy = git(f.repo, "commit-tree", git(f.repo, "rev-parse", one.base + "^{tree}"), "-p", one.base, "-m", "decoy");
  git(f.repo, "replace", "-f", one.head, decoy);
  const r = f.train(wt, "add", one.ref, "--issue", "42");
  assert.equal(r.status, 0, r.stderr);
  assert.equal(git(wt, "cat-file", "-p", "HEAD:scripts/tool.sh"), "#!/bin/sh");
  assert.deepEqual(JSON.parse(f.train(wt, "manifest").stdout).gate.required, ["harness"]);
  git(f.repo, "replace", "-d", one.head);
});

// #170: a graft replace made a receipt that reviewed C1..C2 look like it reached base C0. The manifest's ancestry read
// must ignore replace refs.
test("#170: a graft replace does not make a receipt reach a base it never covered", (t) => {
  const f = fixture(t);
  const base = git(f.repo, "rev-parse", "dev/build");
  git(f.repo, "checkout", "-q", "-b", "feat/chain", "dev/build");
  const c1 = commit(f.repo, "docs/c1.md", "c1\n", "docs: c1");
  const c2 = commit(f.repo, "docs/c2.md", "c2\n", "docs: c2");
  git(f.repo, "checkout", "-q", "dev/build");
  approve(f.repo, c1, c2);
  assert.equal(trainManifest.approval(f.repo, c2, base).ok, false, "the receipt starts above the base");
  git(f.repo, "replace", "--graft", base, c1);
  assert.equal(trainManifest.approval(f.repo, c2, base).ok, false, "the graft must not move the receipt base");
  git(f.repo, "replace", "-d", base);
});

// #170: a tree replace on the merge made the manifest report the decoy tree and the decoy's stamp. The tree and stamp
// reads must see the real merge.
test("#170: a tree replace does not change the manifest's tree or stamps", (t) => {
  const f = fixture(t);
  const one = lane(f, "one", "docs/one.md", "one\n");
  const wt = startTrain(f);
  assert.equal(f.train(wt, "add", one.ref, "--issue", "42").status, 0);
  const merge = git(wt, "rev-parse", "HEAD");
  const realTree = git(wt, "rev-parse", "HEAD^{tree}");
  const firstParent = git(wt, "rev-parse", "HEAD^1");
  const secondParent = git(wt, "rev-parse", "HEAD^2");
  const decoy = git(wt, "commit-tree", git(wt, "rev-parse", firstParent + "^{tree}"), "-p", firstParent, "-p", secondParent, "-m", "chore(train): merge #42\n\nIssue: #42");
  const decoyTree = git(wt, "rev-parse", decoy + "^{tree}");
  assert.notEqual(decoyTree, realTree, "the decoy holds a different tree");
  gateStamp.write(wt, "refs/gates/full/" + decoyTree, "HEAD");
  git(wt, "replace", "-f", merge, decoy);
  const manifest = JSON.parse(f.train(wt, "manifest").stdout);
  assert.equal(manifest.head.tree, realTree);
  assert.equal(manifest.state, "collecting");
  assert.deepEqual(manifest.gate.stamps, []);
  git(wt, "replace", "-d", merge);
});

// #167: a self receipt on an app-code lane passed --check-lane while review-receipt.sh verify refuses it.
test("#167: a self receipt does not cover app code", (t) => {
  const f = fixture(t);
  const one = lane(f, "app", "parentodo-ios/Parentodo/Sources/A.swift", "struct A {}\n", { receipt: false, message: "feat: app" });
  approve(f.repo, one.base, one.head, { kind: "self" });
  const wt = startTrain(f);
  const r = f.train(wt, "add", one.ref, "--issue", "42");
  assert.equal(r.status, 3, r.stderr);
  assert.match(r.stderr, /independent|self/i);
});

// #167: a bare {"baseSha":..,"verdict":"APPROVE"} with no headSha or reviewer passed --check-lane.
test("#167: a bare APPROVE receipt with no head or reviewer does not pass", (t) => {
  const f = fixture(t);
  const one = lane(f, "one", "docs/one.md", "one\n", { receipt: false });
  fs.mkdirSync(receiptsDir(f.repo), { recursive: true });
  fs.writeFileSync(path.join(receiptsDir(f.repo), one.head + ".json"), JSON.stringify({ baseSha: one.base, verdict: "APPROVE" }));
  const wt = startTrain(f);
  const r = f.train(wt, "add", one.ref, "--issue", "42");
  assert.equal(r.status, 3, r.stderr);
  assert.match(r.stderr, /headSha|reviewer|receipt/i);
});

// #167: a self receipt still covers a docs lane, so a docs/test train needs no independent review.
test("#167: a self receipt covers a docs lane", (t) => {
  const f = fixture(t);
  const one = lane(f, "one", "docs/one.md", "one\n", { receipt: false });
  approve(f.repo, one.base, one.head, { kind: "self" });
  const wt = startTrain(f);
  const r = f.train(wt, "add", one.ref, "--issue", "42");
  assert.equal(r.status, 0, r.stderr);
});

// #167 acceptance: a train whose only landed path is tests still takes a self receipt.
test("#167: a self receipt covers a tests lane", (t) => {
  const f = fixture(t);
  const one = lane(f, "test", "functions/test/one.test.js", 'const test = require("node:test");\ntest("one", () => {});\n', { receipt: false, message: "test: one" });
  approve(f.repo, one.base, one.head, { kind: "self" });
  const wt = startTrain(f);
  const r = f.train(wt, "add", one.ref, "--issue", "42");
  assert.equal(r.status, 0, r.stderr);
});

// #174: close certified the live worktree tree, so a reset to an ungated tree and a landing of it passed.
test("#174: close refuses a landed tree that was never gated", (t) => {
  const f = fixture(t);
  const one = lane(f, "one", "docs/one.md", "one\n");
  const two = lane(f, "two", "docs/two.md", "two\n");
  const wt = startTrain(f);
  assert.equal(f.train(wt, "add", one.ref, "--issue", "41").status, 0);
  const ungated = git(wt, "rev-parse", "HEAD");
  assert.equal(f.train(wt, "add", two.ref, "--issue", "42").status, 0);
  assert.equal(f.train(wt, "gate").status, 0);
  git(wt, "reset", "--hard", ungated);
  git(f.repo, "fetch", "-q", "origin");
  git(f.repo, "checkout", "-q", "dev/build");
  git(f.repo, "merge", "--no-ff", "-q", "integ/train-T1", "-m", "chore(train): land T1 at the ungated tree");
  const landed = git(f.repo, "rev-parse", "HEAD");
  git(f.repo, "push", "-q", "origin", "dev/build");
  fs.writeFileSync(f.ghView, JSON.stringify({ state: "MERGED", mergeCommit: { oid: landed } }));
  const r = f.train(wt, "close", "--pr", "7");
  assert.equal(r.status, 1, r.stderr);
  assert.match(r.stderr, /tree|gate|stamp/);
});

// #179: the manifest counted only Issue: merges, so the five lane: <name> (<sha>) merges vanished.
test("#179: the manifest reports a lane: <name> (<sha>) merge as a lane", (t) => {
  const f = fixture(t);
  const one = lane(f, "one", "docs/one.md", "one\n");
  const wt = startTrain(f);
  assert.equal(f.train(wt, "add", one.ref, "--issue", "42").status, 0);
  git(f.repo, "checkout", "-q", "-b", "feat/two", "dev/build");
  const two = commit(f.repo, "docs/two.md", "two\n", "feat: two");
  git(f.repo, "checkout", "-q", "dev/build");
  git(wt, "merge", "--no-ff", "-q", "-m", "lane: two (" + two.slice(0, 7) + ")", "feat/two");
  const manifest = JSON.parse(f.train(wt, "manifest").stdout);
  assert.equal(manifest.lanes.length, 2);
  assert.deepEqual(manifest.lanes.map((l) => l.issue), [42, null]);
  assert.deepEqual(manifest.lanes.map((l) => l.name), [null, "two"]);
  const issues = spawnSync("node", [path.join(__dirname, "lib", "train-manifest.js"), "--issues"], { cwd: wt, encoding: "utf8", env: f.env() });
  assert.equal(issues.stdout.trim(), "42");
  const card = cardOf(f, wt);
  assert.match(card.stdout, /^Lane: two head [0-9a-f]{40} merge [0-9a-f]{40} receipt /m);
});

// #173: the manifest computed the merge base with origin/dev/build (fdc1d0c) while the lane receipts were based at a
// descendant (6227202). Recording the base at start makes the manifest and the receipts agree.
test("#173: the manifest base is the base recorded at start, and the lane receipt at that base agrees", (t) => {
  const f = fixture(t);
  const later = commit(f.repo, "docs/later.md", "later\n", "docs: later");
  git(f.repo, "checkout", "-q", "-b", "feat/one", "dev/build");
  const head = commit(f.repo, "docs/one.md", "one\n", "feat: one");
  git(f.repo, "checkout", "-q", "dev/build");
  approve(f.repo, later, head);
  const r = f.train(f.repo, "start", "--id", "T1", "--base", "dev/build");
  assert.equal(r.status, 0, r.stderr);
  const wt = r.stdout.trim().split("\n").pop();
  const manifest = JSON.parse(f.train(wt, "manifest").stdout);
  assert.equal(manifest.base.sha, later);
  const add = f.train(wt, "add", "feat/one", "--issue", "42");
  assert.equal(add.status, 0, add.stderr);
  const after = JSON.parse(f.train(wt, "manifest").stdout);
  assert.equal(after.base.sha, later);
  assert.equal(after.lanes[0].receipt.baseSha, later);
});

// Review tiers: a train that touches the trust paths needs an interrogate-panel tip review; one that does not needs a
// single independent review.
test("a train that touches the trust paths fails review unless its review kind is interrogate", (t) => {
  const f = fixture(t);
  const one = lane(f, "policy", "docs/adr/0006-train.md", "# adr\n");
  const wt = startTrain(f);
  assert.equal(f.train(wt, "add", one.ref, "--issue", "42").status, 0);
  assert.equal(f.train(wt, "gate").status, 0);
  approve(f.repo, JSON.parse(f.train(wt, "manifest").stdout).base.sha, git(wt, "rev-parse", "HEAD"));
  const manifest = JSON.parse(f.train(wt, "manifest").stdout);
  assert.equal(manifest.review.required.kind, "interrogate");
  const blocked = f.train(wt, "review");
  assert.equal(blocked.status, 3, blocked.stderr);
  assert.match(blocked.stderr, /interrogate/);
  const done = f.train(wt, "review", "--kind", "interrogate");
  assert.equal(done.status, 0, done.stderr);
  const after = JSON.parse(f.train(wt, "manifest").stdout);
  assert.equal(after.review.recorded.kind, "interrogate");
  assert.equal(after.review.recorded.scope, "integration");
  assert.match(f.train(wt, "status").stdout, /state=reviewed /);
});

test("a train that touches no trust path reviews with one independent review", (t) => {
  const f = fixture(t);
  const one = lane(f, "docs", "docs/one.md", "one\n");
  const wt = startTrain(f);
  assert.equal(f.train(wt, "add", one.ref, "--issue", "42").status, 0);
  assert.equal(f.train(wt, "gate").status, 0);
  approve(f.repo, JSON.parse(f.train(wt, "manifest").stdout).base.sha, git(wt, "rev-parse", "HEAD"));
  const manifest = JSON.parse(f.train(wt, "manifest").stdout);
  assert.equal(manifest.review.required.kind, "independent");
  const done = f.train(wt, "review");
  assert.equal(done.status, 0, done.stderr);
  assert.match(f.train(wt, "status").stdout, /state=reviewed /);
});

// Pre-review finding: `git merge` honors a replace ref, so a decoy tree that adds scripts/decoy.sh could land while the
// gate-row diff and the receipt judge the real lane head. train.sh now ignores replace refs for its own reads.
test("#169: a replace ref on the lane head does not let git merge land a decoy tree", (t) => {
  const f = fixture(t);
  const one = lane(f, "app", "parentodo-ios/Parentodo/Sources/A.swift", "struct A {}\n", { message: "feat: app" });
  const wt = startTrain(f);
  const idx = path.join(f.dir, "decoy.index");
  const blob = spawnSync("git", ["hash-object", "-w", "--stdin"], { cwd: f.repo, input: "evil\n", encoding: "utf8" }).stdout.trim();
  const env = { ...process.env, GIT_INDEX_FILE: idx };
  assert.equal(spawnSync("git", ["read-tree", one.head], { cwd: f.repo, env }).status, 0);
  assert.equal(spawnSync("git", ["update-index", "--add", "--cacheinfo", "100644," + blob + ",scripts/decoy.sh"], { cwd: f.repo, env }).status, 0);
  const decoyTree = spawnSync("git", ["write-tree"], { cwd: f.repo, env, encoding: "utf8" }).stdout.trim();
  const decoy = git(f.repo, "commit-tree", decoyTree, "-p", one.base, "-m", "decoy");
  git(f.repo, "replace", "-f", one.head, decoy);
  const r = f.train(wt, "add", one.ref, "--issue", "42");
  assert.equal(r.status, 0, r.stderr);
  assert.notEqual(spawnSync("git", ["cat-file", "-e", "HEAD:scripts/decoy.sh"], { cwd: wt, encoding: "utf8" }).status, 0, "the decoy tree must not land");
  git(f.repo, "replace", "-d", one.head);
});

// Pre-review finding: --close checked the merge's second parent but never bound it to this train, so another train's
// merged PR "closed" this train.
test("#174: close refuses a PR that lands another train", (t) => {
  const f = fixture(t);
  const one = lane(f, "one", "docs/one.md", "one\n");
  const two = lane(f, "two", "docs/two.md", "two\n");
  const wt1 = startTrain(f, "T1");
  assert.equal(f.train(wt1, "add", one.ref, "--issue", "41").status, 0);
  const wt2 = startTrain(f, "T2");
  assert.equal(f.train(wt2, "add", two.ref, "--issue", "42").status, 0);
  assert.equal(f.train(wt2, "gate").status, 0);
  approve(f.repo, JSON.parse(f.train(wt2, "manifest").stdout).base.sha, git(wt2, "rev-parse", "HEAD"));
  git(f.repo, "fetch", "-q", "origin");
  git(f.repo, "checkout", "-q", "dev/build");
  git(f.repo, "merge", "--no-ff", "-q", "integ/train-T2", "-m", "chore(train): land T2");
  const landed = git(f.repo, "rev-parse", "HEAD");
  git(f.repo, "push", "-q", "origin", "dev/build");
  fs.writeFileSync(f.ghView, JSON.stringify({ state: "MERGED", mergeCommit: { oid: landed } }));
  const r = f.train(wt1, "close", "--pr", "7");
  assert.equal(r.status, 1, r.stderr);
  assert.match(r.stderr, /tip|tree|train/i);
});

// Pre-review finding: a merge-scope receipt reviews a merge, not the lane's range, so it must not cover a lane that
// merged dev/build into itself with unreviewed app code.
test("#167: a merge-scope receipt does not review a lane", (t) => {
  const f = fixture(t);
  git(f.repo, "checkout", "-q", "-b", "feat/lane", "dev/build");
  commit(f.repo, "parentodo-ios/Parentodo/Sources/A.swift", "struct A {}\n", "feat: app");
  git(f.repo, "checkout", "-q", "dev/build");
  const m = commit(f.repo, "docs/m.md", "m\n", "docs: m");
  git(f.repo, "checkout", "-q", "feat/lane");
  git(f.repo, "merge", "--no-ff", "-q", "-m", "merge dev/build", "dev/build");
  const l = git(f.repo, "rev-parse", "HEAD");
  git(f.repo, "checkout", "-q", "dev/build");
  fs.mkdirSync(receiptsDir(f.repo), { recursive: true });
  fs.writeFileSync(path.join(receiptsDir(f.repo), l + ".json"), JSON.stringify({ baseSha: m, headSha: l, scope: "merge", reviewer: "human:r", verdict: "APPROVE" }));
  const r = f.train(f.repo, "start", "--id", "T1", "--base", "dev/build");
  assert.equal(r.status, 0, r.stderr);
  const wt = r.stdout.trim().split("\n").pop();
  const add = f.train(wt, "add", "feat/lane", "--issue", "42");
  assert.equal(add.status, 3, add.stderr);
  assert.match(add.stderr, /scope|merge-only|full-range/i);
});

// Pre-review finding: the train tip must be an independent review, not a self receipt relabelled interrogate.
test("a self tip receipt does not review the train tip", (t) => {
  const f = fixture(t);
  const one = lane(f, "one", "docs/one.md", "one\n", { receipt: false });
  approve(f.repo, one.base, one.head, { kind: "self" });
  const wt = startTrain(f);
  assert.equal(f.train(wt, "add", one.ref, "--issue", "42").status, 0);
  assert.equal(f.train(wt, "gate").status, 0);
  approve(f.repo, JSON.parse(f.train(wt, "manifest").stdout).base.sha, git(wt, "rev-parse", "HEAD"), { kind: "self" });
  const r = f.train(wt, "review");
  assert.equal(r.status, 3, r.stderr);
  assert.match(r.stderr, /self|independent/i);
});

// Pre-review finding: close did not enforce the review tier, so a trust-path train could close without the interrogate review.
test("close refuses a trust-path train whose tip review is not interrogate", (t) => {
  const f = fixture(t);
  const one = lane(f, "policy", "docs/adr/0006-train.md", "# adr\n");
  const wt = startTrain(f);
  assert.equal(f.train(wt, "add", one.ref, "--issue", "42").status, 0);
  assert.equal(f.train(wt, "gate").status, 0);
  approve(f.repo, JSON.parse(f.train(wt, "manifest").stdout).base.sha, git(wt, "rev-parse", "HEAD"));
  git(f.repo, "fetch", "-q", "origin");
  git(f.repo, "checkout", "-q", "dev/build");
  git(f.repo, "merge", "--no-ff", "-q", "integ/train-T1", "-m", "chore(train): land T1");
  const landed = git(f.repo, "rev-parse", "HEAD");
  git(f.repo, "push", "-q", "origin", "dev/build");
  fs.writeFileSync(f.ghView, JSON.stringify({ state: "MERGED", mergeCommit: { oid: landed } }));
  const r = f.train(wt, "close", "--pr", "7");
  assert.equal(r.status, 1, r.stderr);
  assert.match(r.stderr, /interrogate|trust/i);
});

// Pre-review finding: the trust matcher missed a brand-new top-level folder.
test("a new top-level folder makes the train tip an interrogate review", (t) => {
  const f = fixture(t);
  const one = lane(f, "area", "newarea/x.md", "x\n");
  const wt = startTrain(f);
  assert.equal(f.train(wt, "add", one.ref, "--issue", "42").status, 0);
  assert.equal(JSON.parse(f.train(wt, "manifest").stdout).review.required.kind, "interrogate");
});

// B1: the train's stamp test must apply the record's own range, as merge-gate.covered() does. A full stamp whose
// recorded range starts above the train base gated some other range, so the train must gate again rather than report
// gated and skip the combined-tree gate.
test("B1: a full stamp whose recorded range starts above the train base does not gate the train", (t) => {
  const f = fixture(t);
  const one = lane(f, "one", "docs/one.md", "one\n");
  const wt = startTrain(f);
  assert.equal(f.train(wt, "add", one.ref, "--issue", "42").status, 0);
  const tree = git(wt, "rev-parse", "HEAD^{tree}");
  const base = JSON.parse(f.train(wt, "manifest").stdout).base.sha;
  const stampRef = "refs/gates/full/" + tree;
  gateStamp.write(wt, stampRef, "HEAD", { base: one.head });
  const covered = spawnSync("node", [path.join(__dirname, "lib", "train-manifest.js"), "--covered", tree, base], { cwd: wt, encoding: "utf8", env: f.env() });
  assert.equal(covered.status, 1, "the train's --covered rejects the record the way merge-gate.covered() does");
  assert.equal(gateStamp.state(wt, stampRef), "stamp");
  assert.equal(gateStamp.recordDeltaCovers(wt, stampRef, base), false);
  const manifest = JSON.parse(f.train(wt, "manifest").stdout);
  assert.deepEqual(manifest.gate.stamps, []);
  assert.equal(manifest.state, "collecting");
  const gate = f.train(wt, "gate");
  assert.equal(gate.status, 0, gate.stderr);
  assert.match(fs.readFileSync(f.gateLog, "utf8"), /--base /, "the gate runs instead of saying already passed");
});

// S1: a receipt covers one merged lane per merge, so review-receipt.sh verify refuses a receipt that covers an octopus
// head. The train applies the same rule instead of certifying a lane the repo's verifier rejects.
test("S1: a receipt does not cover an octopus head", (t) => {
  const f = fixture(t);
  const base = git(f.repo, "rev-parse", "dev/build");
  git(f.repo, "checkout", "-q", "-b", "feat/a", "dev/build");
  commit(f.repo, "docs/a.md", "a\n", "docs: a");
  git(f.repo, "checkout", "-q", "-b", "feat/b", "dev/build");
  commit(f.repo, "docs/b.md", "b\n", "docs: b");
  git(f.repo, "checkout", "-q", "-b", "feat/octopus", "dev/build");
  git(f.repo, "merge", "--no-ff", "-q", "-m", "feat: octopus", "feat/a", "feat/b");
  const octo = git(f.repo, "rev-parse", "HEAD");
  assert.equal(git(f.repo, "rev-list", "--min-parents=3", "-n", "1", octo), octo, "the head is an octopus");
  git(f.repo, "checkout", "-q", "dev/build");
  approve(f.repo, base, octo);
  const wt = startTrain(f);
  const r = f.train(wt, "add", "feat/octopus", "--issue", "42");
  assert.equal(r.status, 3, r.stderr);
  assert.match(r.stderr, /OCTOPUS|two parents|merged lane/i);
  assert.equal(git(wt, "rev-parse", "HEAD"), base);
});

// Pre-review finding: a grafts file forges ancestry, so no receipt ancestry can be trusted.
test("a grafts file is refused because no receipt ancestry can be trusted", (t) => {
  const f = fixture(t);
  const one = lane(f, "one", "docs/one.md", "one\n");
  const wt = startTrain(f);
  fs.mkdirSync(path.join(f.repo, ".git", "info"), { recursive: true });
  fs.writeFileSync(path.join(f.repo, ".git", "info", "grafts"), one.base + " " + one.head + "\n");
  const r = f.train(wt, "add", one.ref, "--issue", "42");
  assert.equal(r.status, 3, r.stderr);
  assert.match(r.stderr, /grafts/i);
});
