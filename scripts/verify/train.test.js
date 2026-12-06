const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const test = require("node:test");

const { gateStamp, fixture, lane, startTrain, approve, attestation, cardOf, git, commit } = require("./train.fixture.js");

test("start creates integ/train-<id> at origin/dev/build and prints its worktree", (t) => {
  const f = fixture(t);
  fs.writeFileSync(path.join(f.repo, "untracked.txt"), "not committed\n");
  const wt = startTrain(f);
  assert.equal(path.basename(wt), "train-T1");
  assert.equal(git(wt, "rev-parse", "HEAD"), git(f.repo, "rev-parse", "origin/dev/build"));
  assert.equal(git(wt, "symbolic-ref", "--short", "HEAD"), "integ/train-T1");
});

test("add merges a reviewed lane with an Issue trailer and the manifest names it", (t) => {
  const f = fixture(t);
  const one = lane(f, "one", "docs/one.md", "one\n");
  const wt = startTrain(f);
  const r = f.train(wt, "add", one.ref, "--issue", "42");
  assert.equal(r.status, 0, r.stderr);
  const merge = git(wt, "rev-parse", "HEAD");
  assert.equal(git(wt, "rev-parse", "HEAD^1"), git(f.repo, "rev-parse", "dev/build"));
  assert.equal(git(wt, "rev-parse", "HEAD^2"), one.head);
  assert.match(git(wt, "log", "-1", "--format=%B"), /^Issue: #42$/m);

  const manifest = JSON.parse(f.train(wt, "manifest").stdout);
  assert.equal(manifest.base.sha, git(f.repo, "rev-parse", "dev/build"));
  assert.equal(manifest.head.sha, merge);
  assert.equal(manifest.head.tree, git(wt, "rev-parse", "HEAD^{tree}"));
  assert.equal(manifest.lanes.length, 1);
  assert.equal(manifest.lanes[0].issue, 42);
  assert.equal(manifest.lanes[0].head, one.head);
  assert.equal(manifest.lanes[0].merge, merge);
  assert.equal(manifest.lanes[0].receipt.verdict, "APPROVE");
});

test("add refuses a lane with no APPROVE receipt and leaves the train where it was", (t) => {
  const f = fixture(t);
  const one = lane(f, "one", "docs/one.md", "one\n", { receipt: false });
  const wt = startTrain(f);
  const before = git(wt, "rev-parse", "HEAD");
  const r = f.train(wt, "add", one.ref, "--issue", "42");
  assert.equal(r.status, 3, r.stderr);
  assert.match(r.stderr, /receipt/);
  assert.equal(git(wt, "rev-parse", "HEAD"), before);
});

test("add refuses a lane that touches the gate row", (t) => {
  const f = fixture(t);
  const one = lane(f, "tool", "scripts/tool.sh", "#!/bin/sh\n", { message: "chore: tool" });
  const wt = startTrain(f);
  const before = git(wt, "rev-parse", "HEAD");
  const r = f.train(wt, "add", one.ref, "--issue", "42");
  assert.equal(r.status, 2, r.stderr);
  assert.match(r.stderr, /scripts/);
  assert.equal(git(wt, "rev-parse", "HEAD"), before);
});

// #199: add judged the lane on train base..lane head, so a path that landed on the base after the lane branched
// counted as the lane's change.
test("#199: a path that landed on the base after the lane branched is not the lane's change", (t) => {
  const f = fixture(t);
  const one = lane(f, "one", "docs/one.md", "one\n");
  commit(f.repo, "scripts/later.sh", "#!/bin/sh\n", "chore: later");
  const wt = startTrain(f);
  const r = f.train(wt, "add", one.ref, "--issue", "42");
  assert.equal(r.status, 0, r.stderr);
  assert.doesNotMatch(r.stderr, /later\.sh/);
  assert.equal(git(wt, "rev-parse", "HEAD^2"), one.head);
});

test("add returns a conflict to the lane and leaves the train where it was", (t) => {
  const f = fixture(t);
  const one = lane(f, "one", "docs/same.md", "one\n");
  const two = lane(f, "two", "docs/same.md", "two\n");
  const wt = startTrain(f);
  assert.equal(f.train(wt, "add", one.ref, "--issue", "41").status, 0);
  const before = git(wt, "rev-parse", "HEAD");
  const r = f.train(wt, "add", two.ref, "--issue", "42");
  assert.equal(r.status, 4, r.stderr);
  assert.match(r.stderr, /resolve the conflict in the lane/);
  assert.equal(git(wt, "rev-parse", "HEAD"), before);
  assert.equal(git(wt, "status", "--porcelain"), "");
});

test("gate runs the gate once for the tree and base and refuses a second run", (t) => {
  const f = fixture(t);
  const one = lane(f, "one", "docs/one.md", "one\n");
  const wt = startTrain(f);
  assert.equal(f.train(wt, "add", one.ref, "--issue", "42").status, 0);
  const base = JSON.parse(f.train(wt, "manifest").stdout).base.sha;
  const gate = f.train(wt, "gate");
  assert.equal(gate.status, 0, gate.stderr);
  assert.equal(git(wt, "ls-remote", ".", "refs/gates/full/" + git(wt, "rev-parse", "HEAD^{tree}")).length > 0, true);
  assert.deepEqual(fs.readFileSync(f.gateLog, "utf8").trim().split("\n"), ["--base " + base + " --push"]);
  const again = f.train(wt, "gate");
  assert.equal(again.status, 3, again.stderr);
  assert.match(again.stderr, /already/);
  assert.equal(fs.readFileSync(f.gateLog, "utf8").trim().split("\n").length, 1);
});

test("review waits for the tip receipt and then reports it", (t) => {
  const f = fixture(t);
  const one = lane(f, "one", "docs/one.md", "one\n");
  const wt = startTrain(f);
  assert.equal(f.train(wt, "add", one.ref, "--issue", "42").status, 0);
  assert.equal(f.train(wt, "gate").status, 0);
  const tip = git(wt, "rev-parse", "HEAD");
  const waiting = f.train(wt, "review");
  assert.equal(waiting.status, 3, waiting.stderr);
  assert.match(waiting.stderr, /record --range/);
  approve(f.repo, JSON.parse(f.train(wt, "manifest").stdout).base.sha, tip);
  const done = f.train(wt, "review");
  assert.equal(done.status, 0, done.stderr);
  assert.match(done.stdout, /independent APPROVE/);
});

test("status and manifest follow the train from collecting to reviewed", (t) => {
  const f = fixture(t);
  const one = lane(f, "one", "docs/one.md", "one\n");
  const wt = startTrain(f);
  assert.match(f.train(wt, "status").stdout, /^train integ\/train-T1 state=collecting /m);
  assert.equal(f.train(wt, "add", one.ref, "--issue", "42").status, 0);
  assert.match(f.train(wt, "status").stdout, /state=collecting/);
  assert.equal(f.train(wt, "gate").status, 0);
  assert.match(f.train(wt, "status").stdout, /state=gated /);
  const tip = git(wt, "rev-parse", "HEAD");
  approve(f.repo, JSON.parse(f.train(wt, "manifest").stdout).base.sha, tip);
  assert.match(f.train(wt, "status").stdout, /state=reviewed /);
});

test("drop takes back only the last lane", (t) => {
  const f = fixture(t);
  const one = lane(f, "one", "docs/one.md", "one\n");
  const two = lane(f, "two", "docs/two.md", "two\n");
  const wt = startTrain(f);
  assert.equal(f.train(wt, "add", one.ref, "--issue", "41").status, 0);
  const first = git(wt, "rev-parse", "HEAD");
  assert.equal(f.train(wt, "add", two.ref, "--issue", "42").status, 0);
  const refused = f.train(wt, "drop", "41");
  assert.equal(refused.status, 2, refused.stderr);
  const dropped = f.train(wt, "drop", "42");
  assert.equal(dropped.status, 0, dropped.stderr);
  assert.equal(git(wt, "rev-parse", "HEAD"), first);
});

test("bisect makes a prefix branch per merge for gate attribution", (t) => {
  const f = fixture(t);
  const one = lane(f, "one", "docs/one.md", "one\n");
  const two = lane(f, "two", "docs/two.md", "two\n");
  const wt = startTrain(f);
  assert.equal(f.train(wt, "add", one.ref, "--issue", "41").status, 0);
  const m1 = git(wt, "rev-parse", "HEAD");
  assert.equal(f.train(wt, "add", two.ref, "--issue", "42").status, 0);
  const r = f.train(wt, "bisect");
  assert.equal(r.status, 0, r.stderr);
  assert.match(r.stdout, /integ\/train-T1-p1/);
  assert.match(r.stdout, /integ\/train-T1-p2/);
  assert.equal(git(wt, "rev-parse", "refs/heads/integ/train-T1-p1"), m1);
});

test("land refuses before the gate and the review", (t) => {
  const f = fixture(t);
  const one = lane(f, "one", "docs/one.md", "one\n");
  const wt = startTrain(f);
  assert.equal(f.train(wt, "add", one.ref, "--issue", "42").status, 0);
  const early = f.train(wt, "land");
  assert.equal(early.status, 3, early.stderr);
  assert.match(early.stderr, /gate/);
  assert.equal(git(wt, "ls-remote", "origin", "refs/heads/integ/train-T1"), "");
});

test("land pushes the train and opens the PR with the card, and never merges", (t) => {
  const f = fixture(t);
  const one = lane(f, "one", "docs/one.md", "one\n");
  const wt = startTrain(f);
  assert.equal(f.train(wt, "add", one.ref, "--issue", "42").status, 0);
  assert.equal(f.train(wt, "gate").status, 0);
  approve(f.repo, JSON.parse(f.train(wt, "manifest").stdout).base.sha, git(wt, "rev-parse", "HEAD"));
  const r = f.train(wt, "land", "--attestation", attestation(f));
  assert.equal(r.status, 0, r.stderr);
  assert.notEqual(git(wt, "ls-remote", "origin", "refs/heads/integ/train-T1"), "");
  const log = fs.readFileSync(f.ghLog, "utf8");
  assert.match(log, /^pr create --base dev\/build /m);
  assert.match(log, /^pr comment 7 /m);
  assert.match(log, /^issue comment 42 /m);
  assert.match(log, /^pr edit 7 --add-label merge-ready$/m);
  assert.doesNotMatch(log, /pr merge/);
  const body = JSON.parse(fs.readFileSync(f.ghCreate, "utf8"));
  assert.equal(body.branch, "integ/train-T1");
  assert.equal(body.lanes.length, 1);
  assert.doesNotMatch(fs.readFileSync(f.pushLog, "utf8"), /refs\/gates/);
  const card = fs.readFileSync(f.ghBody, "utf8");
  assert.match(card, /^Card-Id: [0-9a-f]{16}$/m);
  assert.match(card, /^Merge tree T2: [0-9a-f]{40}$/m);
  assert.match(card, /^Recommendation: MERGE-READY$/m);
  for (const field of ["Card time", "Skip", "Independent test", "Independent review", "Live proof", "Follow-ups", "Open owner questions", "Stale"]) {
    assert.match(card, new RegExp("^" + field + ": ", "m"));
  }
  assert.match(card, /^Live proof: verify-onboarding artifact=\/tmp\/proof$/m);
  for (const angle of ["correctness/domain", "security/data", "tests/evidence", "ui/ux/a11y", "design/docs"]) {
    assert.match(card, new RegExp("^- " + angle.replace("/", "\\/") + ": PASS$", "m"));
  }
});

test("the card is BLOCKED without an attestation and still names every criterion 10 field", (t) => {
  const f = fixture(t);
  const one = lane(f, "one", "docs/one.md", "one\n");
  const wt = startTrain(f);
  assert.equal(f.train(wt, "add", one.ref, "--issue", "42").status, 0);
  assert.equal(f.train(wt, "gate").status, 0);
  approve(f.repo, JSON.parse(f.train(wt, "manifest").stdout).base.sha, git(wt, "rev-parse", "HEAD"));
  const r = cardOf(f, wt);
  assert.equal(r.status, 0, r.stderr);
  assert.match(r.stdout, /^Recommendation: BLOCKED$/m);
  assert.match(r.stdout, /^Card time: \d{4}-\d\d-\d\dT/m);
  assert.match(r.stdout, /^Independent test: UNKNOWN \(no attestation\)$/m);
  assert.match(r.stdout, /^- correctness\/domain: UNKNOWN \(no attestation\)$/m);
  assert.match(r.stdout, /^Stale: no$/m);
});

test("a BLOCKED card gets no merge-ready label", (t) => {
  const f = fixture(t);
  const one = lane(f, "one", "docs/one.md", "one\n");
  const wt = startTrain(f);
  assert.equal(f.train(wt, "add", one.ref, "--issue", "42").status, 0);
  assert.equal(f.train(wt, "gate").status, 0);
  approve(f.repo, JSON.parse(f.train(wt, "manifest").stdout).base.sha, git(wt, "rev-parse", "HEAD"));
  const land = f.train(wt, "land");
  assert.equal(land.status, 0, land.stderr);
  const log = fs.readFileSync(f.ghLog, "utf8");
  assert.match(log, /^pr comment 7 /m);
  assert.doesNotMatch(log, /--add-label merge-ready/);
});

// B2: the base actually moved when a real merge advances origin/dev/build past D; the card expires and landing stops
// with the action the operator can take.
test("a moved base marks the card stale", (t) => {
  const f = fixture(t);
  const one = lane(f, "one", "docs/one.md", "one\n");
  const wt = startTrain(f);
  assert.equal(f.train(wt, "add", one.ref, "--issue", "42").status, 0);
  assert.equal(f.train(wt, "gate").status, 0);
  approve(f.repo, JSON.parse(f.train(wt, "manifest").stdout).base.sha, git(wt, "rev-parse", "HEAD"));
  git(f.repo, "checkout", "-q", "-b", "feat/later", "dev/build");
  commit(f.repo, "docs/later.md", "later\n", "docs: later");
  git(f.repo, "checkout", "-q", "dev/build");
  git(f.repo, "merge", "--no-ff", "-q", "-m", "docs: land later", "feat/later");
  const moved = git(f.repo, "rev-parse", "HEAD");
  git(f.repo, "push", "-q", "origin", "dev/build");
  const manifest = JSON.parse(f.train(wt, "manifest").stdout);
  assert.equal(manifest.stale, moved);
  const r = cardOf(f, wt, attestation(f));
  assert.match(r.stdout, /^Recommendation: BLOCKED$/m);
  assert.match(r.stdout, new RegExp("^Stale: base moved to " + moved + "$", "m"));
  const land = f.train(wt, "land", "--attestation", attestation(f));
  assert.equal(land.status, 2, land.stderr);
  assert.match(land.stderr, /expired/);
  assert.match(land.stderr, /not an ancestor|reach origin/, "the remedy names making the base reach origin/dev/build");
  assert.equal(git(wt, "ls-remote", "origin", "refs/heads/integ/train-T1"), "");
});

// B2: origin/dev/build behind the recorded base is not a moved base. start takes the local dev/build, the card is
// not stale, and land names the push that makes the base reach origin rather than the wrong rebuild remedy.
test("B2: origin behind the recorded base is not stale, and land names the reach-origin action", (t) => {
  const f = fixture(t);
  const later = commit(f.repo, "docs/later.md", "later\n", "docs: later");
  const one = lane(f, "one", "docs/one.md", "one\n");
  const wt = startTrain(f);
  const manifest = JSON.parse(f.train(wt, "manifest").stdout);
  assert.equal(manifest.base.sha, later, "start records the local dev/build it branched from");
  assert.equal(manifest.stale, false);
  assert.equal(f.train(wt, "add", one.ref, "--issue", "42").status, 0);
  assert.equal(f.train(wt, "gate").status, 0);
  approve(f.repo, later, git(wt, "rev-parse", "HEAD"));
  assert.equal(f.train(wt, "review").status, 0);
  const r = f.train(wt, "land", "--attestation", attestation(f));
  assert.equal(r.status, 2, r.stderr);
  assert.match(r.stderr, /base must reach origin\/dev\/build/);
  assert.doesNotMatch(r.stderr, /expired|rebuild/, "an ancestor origin is not a moved base");
});

test("close verifies the merged tree and closes the issues", (t) => {
  const f = fixture(t);
  const one = lane(f, "one", "docs/one.md", "one\n");
  const wt = startTrain(f);
  assert.equal(f.train(wt, "add", one.ref, "--issue", "42").status, 0);
  assert.equal(f.train(wt, "gate").status, 0);
  approve(f.repo, JSON.parse(f.train(wt, "manifest").stdout).base.sha, git(wt, "rev-parse", "HEAD"));
  assert.equal(f.train(wt, "land").status, 0);
  git(f.repo, "fetch", "-q", "origin");
  git(f.repo, "checkout", "-q", "dev/build");
  git(f.repo, "merge", "--no-ff", "-q", "integ/train-T1", "-m", "chore(train): land T1");
  const landed = git(f.repo, "rev-parse", "HEAD");
  git(f.repo, "push", "-q", "origin", "dev/build");
  fs.writeFileSync(f.ghView, JSON.stringify({ state: "MERGED", mergeCommit: { oid: landed } }));
  const r = f.train(wt, "close", "--pr", "7");
  assert.equal(r.status, 0, r.stderr);
  assert.match(fs.readFileSync(f.ghLog, "utf8"), /^issue close 42$/m);
});

test("close refuses a merge whose tree is not the gated tree", (t) => {
  const f = fixture(t);
  const one = lane(f, "one", "docs/one.md", "one\n");
  const wt = startTrain(f);
  assert.equal(f.train(wt, "add", one.ref, "--issue", "42").status, 0);
  assert.equal(f.train(wt, "gate").status, 0);
  approve(f.repo, JSON.parse(f.train(wt, "manifest").stdout).base.sha, git(wt, "rev-parse", "HEAD"));
  assert.equal(f.train(wt, "land").status, 0);
  fs.writeFileSync(f.ghView, JSON.stringify({ state: "MERGED", mergeCommit: { oid: git(f.repo, "rev-parse", "origin/dev/build") } }));
  const r = f.train(wt, "close", "--pr", "7");
  assert.equal(r.status, 1, r.stderr);
  assert.match(r.stderr, /tree/);
});

test("HOLD blocks add, gate, review, land and close", (t) => {
  const f = fixture(t);
  const one = lane(f, "one", "docs/one.md", "one\n");
  const wt = startTrain(f);
  fs.mkdirSync(path.join(f.dir, "autopilot"), { recursive: true });
  fs.writeFileSync(path.join(f.dir, "autopilot", "HOLD"), "stop\n");
  for (const argv of [["add", one.ref, "--issue", "42"], ["gate"], ["review"], ["land"], ["close", "--pr", "7"]]) {
    const r = f.train(wt, ...argv);
    assert.equal(r.status, 3, argv[0] + ": " + r.stderr);
    assert.match(r.stderr, /HOLD/);
  }
  const start = f.train(f.repo, "start", "--id", "T2");
  assert.equal(start.status, 3, start.stderr);
  assert.match(start.stderr, /HOLD/);
  assert.equal(git(wt, "rev-parse", "HEAD"), git(wt, "rev-parse", "integ/train-T1"));
});

test("add refuses a receipt whose range starts above the train base", (t) => {
  const f = fixture(t);
  const base = git(f.repo, "rev-parse", "dev/build");
  git(f.repo, "checkout", "-q", "-b", "feat/two", "dev/build");
  const first = commit(f.repo, "docs/one.md", "one\n", "feat: one");
  const second = commit(f.repo, "docs/two.md", "two\n", "feat: two");
  git(f.repo, "checkout", "-q", "dev/build");
  approve(f.repo, first, second);
  const wt = startTrain(f);
  const r = f.train(wt, "add", "feat/two", "--issue", "42");
  assert.equal(r.status, 3, r.stderr);
  assert.match(r.stderr, /receipt/);
  assert.equal(git(wt, "rev-parse", "HEAD"), base);
});

test("an independent REQUEST_CHANGES at the head is not bypassed by a self APPROVE", (t) => {
  const f = fixture(t);
  const base = git(f.repo, "rev-parse", "dev/build");
  const one = lane(f, "one", "docs/one.md", "one\n", { receipt: false });
  approve(f.repo, base, one.head, { kind: "independent", verdict: "REQUEST_CHANGES" });
  approve(f.repo, base, one.head, { kind: "self" });
  const wt = startTrain(f);
  const r = f.train(wt, "add", one.ref, "--issue", "42");
  assert.equal(r.status, 3, r.stderr);
  assert.match(r.stderr, /REQUEST_CHANGES/);
});

test("land reuses the open PR on a second run and creates no second one", (t) => {
  const f = fixture(t);
  const one = lane(f, "one", "docs/one.md", "one\n");
  const wt = startTrain(f);
  assert.equal(f.train(wt, "add", one.ref, "--issue", "42").status, 0);
  assert.equal(f.train(wt, "gate").status, 0);
  approve(f.repo, JSON.parse(f.train(wt, "manifest").stdout).base.sha, git(wt, "rev-parse", "HEAD"));
  const file = attestation(f);
  assert.equal(f.train(wt, "land", "--attestation", file).status, 0);
  const second = f.train(wt, "land", "--attestation", file);
  assert.equal(second.status, 0, second.stderr);
  const log = fs.readFileSync(f.ghLog, "utf8");
  assert.equal(log.match(/^pr create /gm).length, 1);
  assert.equal(log.match(/^pr comment 7 /gm).length, 2);
  assert.match(fs.readFileSync(f.pushLog, "utf8"), /^-u origin HEAD$/m);
  assert.doesNotMatch(fs.readFileSync(f.pushLog, "utf8"), /refs\/gates/);
});

test("a short gate stamp names its base and a plain ref is not a stamp", (t) => {
  const f = fixture(t);
  const one = lane(f, "one", "docs/one.md", "one\n");
  const wt = startTrain(f);
  assert.equal(f.train(wt, "add", one.ref, "--issue", "42").status, 0);
  const tree = git(wt, "rev-parse", "HEAD^{tree}");
  const base = JSON.parse(f.train(wt, "manifest").stdout).base.sha;
  gateStamp.write(wt, "refs/gates/t0/" + tree + "/" + base, "HEAD");
  const stamped = JSON.parse(f.train(wt, "manifest").stdout);
  assert.deepEqual(stamped.gate.stamps, ["refs/gates/t0/" + tree + "/" + base]);
  assert.equal(stamped.state, "gated");
  git(wt, "update-ref", "refs/gates/t0/" + tree + "/" + base, "HEAD");
  const foreign = JSON.parse(f.train(wt, "manifest").stdout);
  assert.deepEqual(foreign.gate.stamps, []);
  assert.equal(foreign.state, "collecting");
});

test("close refuses a merged commit that is not on origin/dev/build", (t) => {
  const f = fixture(t);
  const one = lane(f, "one", "docs/one.md", "one\n");
  const wt = startTrain(f);
  assert.equal(f.train(wt, "add", one.ref, "--issue", "42").status, 0);
  assert.equal(f.train(wt, "gate").status, 0);
  approve(f.repo, JSON.parse(f.train(wt, "manifest").stdout).base.sha, git(wt, "rev-parse", "HEAD"));
  assert.equal(f.train(wt, "land").status, 0);
  git(f.repo, "fetch", "-q", "origin");
  const orphan = git(f.repo, "commit-tree", git(wt, "rev-parse", "HEAD^{tree}"), "-p", git(f.repo, "rev-parse", "origin/dev/build"), "-m", "chore: same tree off the line");
  fs.writeFileSync(f.ghView, JSON.stringify({ state: "MERGED", mergeCommit: { oid: orphan } }));
  const r = f.train(wt, "close", "--pr", "7");
  assert.equal(r.status, 1, r.stderr);
  assert.match(r.stderr, /ancestor/);
});

test("the train's covering table is the tier tool's COVERS", () => {
  const { COVERS } = require("./risk-tier.js");
  const { covers } = require("./lib/train-manifest.js");
  const gates = ["t0", "t1", "t2", "design", "full", "calendar", "harness"];
  for (const [kind, covered] of Object.entries(COVERS)) {
    for (const gate of gates) assert.equal(covers(gate, ["refs/gates/" + kind + "/tree"]), covered.includes(gate), kind + " against " + gate);
  }
  assert.equal(covers("harness", ["refs/gates/harness/tree"]), true);
  assert.equal(covers("full", ["refs/gates/harness/tree"]), false);
});

test("add refuses a lane that is already in the train", (t) => {
  const f = fixture(t);
  const one = lane(f, "one", "docs/one.md", "one\n");
  const wt = startTrain(f);
  assert.equal(f.train(wt, "add", one.ref, "--issue", "42").status, 0);
  const again = f.train(wt, "add", one.ref, "--issue", "42");
  assert.equal(again.status, 2, again.stderr);
  assert.match(again.stderr, /already in the train/);
});

test("the train card names the stamp's kind, so a raised docs gate passes the guard", () => {
  const { card } = require("./lib/train-manifest.js");
  const { parseCard, gateStampOk } = require("../autopilot/merge-guard.js");
  const BASE = "1".repeat(40), HEAD = "2".repeat(40), TREE = "3".repeat(40);
  const manifest = { branch: "integ/train-x", base: { sha: BASE }, head: { sha: HEAD, tree: TREE }, state: "reviewed", stale: false, lanes: [], gate: { required: "t0", stamps: ["refs/gates/full/" + TREE] }, receipt: { path: "reviews/7.md", reviewer: "human:r", verdict: "APPROVE" } };
  const attestation = { angles: { "correctness/domain": "pass", "security/data": "pass", "tests/evidence": "pass", "ui/ux/a11y": "pass", "design/docs": "pass" }, independentTest: { session: "s", cmd: "c", output: "o" }, liveProof: "p" };
  const text = card(manifest, attestation, 7);
  const parsed = parseCard(text);
  assert.ok(parsed, "the card parses");
  assert.equal(parsed.gate.kind, "full");
  assert.equal(gateStampOk(parsed), true);
});

// Nit: the card named stamps[0], which can be a kind that does not cover the required gate even when another stamp
// does. Name the covering stamp, and derive the Card-Id from the same stamp the card writes.
test("the card names the stamp that covers the required gate, not the first stamp", () => {
  const { card } = require("./lib/train-manifest.js");
  const { parseCard } = require("../autopilot/merge-guard.js");
  const { cardId } = require("../autopilot/lib/verdict-card.js");
  const BASE = "1".repeat(40), HEAD = "2".repeat(40), TREE = "3".repeat(40);
  const covering = "refs/gates/full/" + TREE;
  const manifest = { branch: "integ/train-x", base: { sha: BASE }, head: { sha: HEAD, tree: TREE }, state: "reviewed", stale: false, lanes: [], gate: { required: "full", stamps: ["refs/gates/t0/" + TREE + "/" + BASE, covering] }, receipt: { path: "reviews/7.md", reviewer: "human:r", verdict: "APPROVE" } };
  const attestation = { angles: { "correctness/domain": "pass", "security/data": "pass", "tests/evidence": "pass", "ui/ux/a11y": "pass", "design/docs": "pass" }, independentTest: { session: "s", cmd: "c", output: "o" }, liveProof: "p" };
  const parsed = parseCard(card(manifest, attestation, 7));
  assert.equal(parsed.gate.stamp, covering);
  assert.equal(parsed.cardId, cardId({ pr: 7, base: BASE, head: HEAD, tree: TREE, gate: covering, receipt: "reviews/7.md" }));
});

// Issue #165: a receipt path with a space split the Card-Id between the train card and the guard.
test("a train card with a spaced receipt path passes the guard's card id check", () => {
  const { card } = require("./lib/train-manifest.js");
  const { parseCard, preflight, OWNER } = require("../autopilot/merge-guard.js");
  const BASE = "1".repeat(40), HEAD = "2".repeat(40), TREE = "3".repeat(40);
  const manifest = { branch: "integ/train-x", base: { sha: BASE }, head: { sha: HEAD, tree: TREE }, state: "reviewed", stale: false, lanes: [], gate: { required: "full", stamps: ["refs/gates/full/" + TREE] }, receipt: { path: "reviews/a b.md", reviewer: "human:r", verdict: "APPROVE" } };
  const attestation = { angles: { "correctness/domain": "pass", "security/data": "pass", "tests/evidence": "pass", "ui/ux/a11y": "pass", "design/docs": "pass" }, independentTest: { session: "s", cmd: "c", output: "o" }, liveProof: "p" };
  const parsed = parseCard(card(manifest, attestation, 7));
  assert.ok(parsed, "the train card parses");
  assert.equal(parsed.receipt.path, "reviews/a b.md");
  assert.equal(parsed.receipt.verdict, "APPROVE");
  const result = preflight({
    pr: 7, as: OWNER, card: parsed, current: { base: BASE, head: HEAD },
    tree: TREE, gateKnown: true, receiptVerified: true, hold: false, allowedActors: [OWNER],
  });
  assert.equal(result.verdict, "MERGE-READY", result.reasons.join("; "));
});
