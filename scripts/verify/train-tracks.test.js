const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const test = require("node:test");

const { fixture, lane, startTrain, approve, run, git, commit, cardOf } = require("./train.fixture.js");

// #200: a train is a batch. App and harness lanes ride one train, and the gate the train runs follows the tracks its
// range touches: the app gate for track A, the harness gate for B, both for MIXED.

function fakeMergeGate(f, track) {
  const file = path.join(f.dir, "harness-gate.sh");
  fs.writeFileSync(file, [
    "#!/bin/sh",
    "set -e",
    'printf "%s\\n" "$*" >> "$GATE_LOG"',
    'tree="$(git rev-parse "HEAD^{tree}")"',
    'ref="refs/gates/harness/$tree/$2"',
    'GATE_STAMP="$GATE_STAMP" node -e "const g = require(process.env.GATE_STAMP); if (!g.write(process.cwd(), process.argv[1], \'HEAD\', { track: process.argv[2], base: process.argv[3], impact: \'0\'.repeat(64) })) process.exit(1)" "$ref" "' + track + '" "$2"',
    'git push -q origin "$ref"',
    "",
  ].join("\n"), { mode: 0o755 });
  return file;
}

const trainWith = (f, gate) => (cwd, ...argv) => run(cwd, argv, { ...f.env(), PARENTODO_TRAIN_GATE: gate });
const manifestOf = (f, wt) => JSON.parse(f.train(wt, "manifest").stdout);

test("#200: two harness lanes ride one train", (t) => {
  const f = fixture(t);
  const one = lane(f, "one", "scripts/one.sh", "#!/bin/sh\n", { message: "chore: one" });
  const two = lane(f, "two", "scripts/two.sh", "#!/bin/sh\n", { message: "chore: two" });
  const wt = startTrain(f);
  const first = f.train(wt, "add", one.ref, "--issue", "41");
  assert.equal(first.status, 0, first.stderr);
  const second = f.train(wt, "add", two.ref, "--issue", "42");
  assert.equal(second.status, 0, second.stderr);
  assert.deepEqual(manifestOf(f, wt).lanes.map((l) => l.issue), [41, 42]);
});

test("#200: an app lane and a harness lane ride one train", (t) => {
  const f = fixture(t);
  const app = lane(f, "app", "parentodo-ios/Parentodo/Sources/A.swift", "struct A {}\n");
  const tool = lane(f, "tool", "scripts/tool.sh", "#!/bin/sh\n", { message: "chore: tool" });
  const wt = startTrain(f);
  assert.equal(f.train(wt, "add", app.ref, "--issue", "41").status, 0);
  const r = f.train(wt, "add", tool.ref, "--issue", "42");
  assert.equal(r.status, 0, r.stderr);
  assert.deepEqual(manifestOf(f, wt).lanes.map((l) => l.issue), [41, 42]);
});

test("#200: the gate plan is the harness gate, the app gate, or both", (t) => {
  const f = fixture(t);
  const docs = lane(f, "docs", "docs/one.md", "one\n");
  const app = lane(f, "app", "parentodo-ios/Parentodo/Sources/A.swift", "struct A {}\n");
  const tool = lane(f, "tool", "scripts/tool.sh", "#!/bin/sh\n", { message: "chore: tool" });
  const plans = [["H", [tool], { track: "B", required: ["harness"] }], ["D", [docs], { track: "A", required: ["t0"] }], ["A", [app], { track: "A", required: ["full"] }], ["M", [app, tool], { track: "MIXED", required: ["full", "harness"] }]];
  for (const [id, lanes, want] of plans) {
    const wt = startTrain(f, id);
    lanes.forEach((l, i) => assert.equal(f.train(wt, "add", l.ref, "--issue", String(41 + i)).status, 0, id));
    const gate = manifestOf(f, wt).gate;
    assert.deepEqual({ track: gate.track, required: gate.required }, want, id);
  }
});

test("#200: a mixed train with only the app stamp is not gated, and review and land refuse", (t) => {
  const f = fixture(t);
  const app = lane(f, "app", "parentodo-ios/Parentodo/Sources/A.swift", "struct A {}\n");
  const tool = lane(f, "tool", "scripts/tool.sh", "#!/bin/sh\n", { message: "chore: tool" });
  const wt = startTrain(f);
  assert.equal(f.train(wt, "add", app.ref, "--issue", "41").status, 0);
  assert.equal(f.train(wt, "add", tool.ref, "--issue", "42").status, 0);
  const gate = f.train(wt, "gate");
  assert.equal(gate.status, 1, gate.stderr);
  assert.match(gate.stderr, /not gated/);
  const manifest = manifestOf(f, wt);
  assert.deepEqual(manifest.gate.stamps, ["refs/gates/full/" + manifest.head.tree]);
  assert.equal(manifest.state, "collecting");
  approve(f.repo, manifest.base.sha, manifest.head.sha);
  assert.match(cardOf(f, wt).stdout, new RegExp("^Gate: full fail stamp=refs/gates/full/" + manifest.head.tree + "$", "m"));
  const review = f.train(wt, "review", "--kind", "interrogate");
  assert.equal(review.status, 3, review.stderr);
  assert.match(review.stderr, /not gated/);
  const land = f.train(wt, "land");
  assert.equal(land.status, 3, land.stderr);
  assert.equal(git(wt, "ls-remote", "origin", "refs/heads/integ/train-T1"), "");
});

test("#200: the mixed gate run covers both gates, and the train reviews and lands", (t) => {
  const f = fixture(t);
  const app = lane(f, "app", "parentodo-ios/Parentodo/Sources/A.swift", "struct A {}\n");
  const tool = lane(f, "tool", "scripts/tool.sh", "#!/bin/sh\n", { message: "chore: tool" });
  const wt = startTrain(f);
  assert.equal(f.train(wt, "add", app.ref, "--issue", "41").status, 0);
  assert.equal(f.train(wt, "add", tool.ref, "--issue", "42").status, 0);
  const train = trainWith(f, fakeMergeGate(f, "MIXED"));
  const gate = train(wt, "gate");
  assert.equal(gate.status, 0, gate.stderr);
  assert.match(gate.stdout, /full\+harness/);
  const manifest = manifestOf(f, wt);
  assert.equal(manifest.state, "gated");
  approve(f.repo, manifest.base.sha, manifest.head.sha);
  const review = train(wt, "review", "--kind", "interrogate");
  assert.equal(review.status, 0, review.stderr);
  assert.equal(manifestOf(f, wt).state, "reviewed");
  assert.equal(train(wt, "land").status, 0);
  assert.match(fs.readFileSync(f.ghBody, "utf8"), new RegExp("^Gate: harness pass stamp=refs/gates/harness/" + manifest.head.tree + "/" + manifest.base.sha + "$", "m"));
});

test("#200: a stamp covers a gate by the tier tool's COVERS, and the mixed harness stamp covers both", () => {
  const { covers } = require("./lib/train-manifest.js");
  const full = "refs/gates/full/tree";
  const harness = "refs/gates/harness/tree/base";
  const mixed = { track: "MIXED", required: ["full", "harness"] };
  assert.equal(covers(mixed, [harness]), true);
  assert.equal(covers(mixed, [full]), false);
  assert.equal(covers(mixed, [full, harness]), true);
  assert.equal(covers({ track: "B", required: ["harness"] }, [full]), false);
  assert.equal(covers({ track: "A", required: ["full"] }, [harness]), false);
});

// Review round 1: a base tier tool that gives no plan, or a track merge-gate.js refuses, let any stamp gate the train.
const NO_PLAN = [
  ["the base tier tool exits 1", (f) => commit(f.repo, "scripts/verify/risk-tier.js", "process.exit(1);\n", "chore: broken tier tool")],
  ["the base has no tier tool", (f) => {
    git(f.repo, "rm", "-q", "scripts/verify/risk-tier.js");
    git(f.repo, "commit", "-q", "-m", "chore: drop tier tool");
  }],
  ["the base tier tool names an unknown track", (f) => commit(f.repo, "scripts/verify/risk-tier.js", 'console.log("TIER=T0\\nTOKENS=docs\\nTRACK=Q\\nGATE=t0\\nACCEPTS=t0,full\\nRECEIPT=independent\\nREASON=probe");\n', "chore: odd tier tool")],
];
for (const [name, breakBase] of NO_PLAN) {
  test("#200: no stamp gates a train when " + name, (t) => {
    const f = fixture(t);
    breakBase(f);
    git(f.repo, "push", "-q", "origin", "dev/build");
    const tool = lane(f, "tool", "scripts/tool.sh", "#!/bin/sh\n", { message: "chore: tool" });
    const wt = startTrain(f);
    assert.equal(f.train(wt, "add", tool.ref, "--issue", "42").status, 0);
    const gate = f.train(wt, "gate");
    assert.equal(gate.status, 1, gate.stderr);
    const manifest = manifestOf(f, wt);
    assert.deepEqual(manifest.gate.stamps, ["refs/gates/full/" + manifest.head.tree]);
    assert.equal(manifest.gate.required, null);
    assert.equal(manifest.state, "collecting");
    approve(f.repo, manifest.base.sha, manifest.head.sha);
    assert.match(cardOf(f, wt).stdout, new RegExp("^Gate: full fail stamp=refs/gates/full/" + manifest.head.tree + "$", "m"));
    assert.equal(f.train(wt, "review", "--kind", "interrogate").status, 3);
    assert.equal(f.train(wt, "land").status, 3);
    assert.equal(git(wt, "ls-remote", "origin", "refs/heads/integ/train-T1"), "");
  });
}
