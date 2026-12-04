"use strict";
// The gate record's track and range: the base tool names the track (A when an older tool names none), and a harness
// record is range-bound and tagged B. Kept apart from merge-gate.test.js so each file stays inside the scripts-js budget.
const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const test = require("node:test");
const { planOf, recordStamp } = require("./merge-gate");
const gateStamp = require("./lib/gate-stamp");
const { git, GATE, repoWithLane } = require("./lib/merge-gate-harness");

function trackStub(t, track) {
  const file = path.join(fs.mkdtempSync(path.join(os.tmpdir(), "track-stub-")), "risk-tier.js");
  t.after(() => fs.rmSync(path.dirname(file), { recursive: true, force: true }));
  const lines = ["TIER=T3", "TOKENS=scripts"];
  if (track) lines.push("TRACK=" + track);
  lines.push("REASON=a script", "GATE=full", "ACCEPTS=full,calendar", "RECEIPT=independent");
  fs.writeFileSync(file, "console.log(" + JSON.stringify(lines.join("\n")) + ");\n");
  return file;
}

test("planOf reads the base tool's TRACK and defaults to A when it names none", (t) => {
  const named = repoWithLane(["scripts/x.sh"], { ...GATE, "scripts/verify/risk-tier.js": trackStub(t, "B") });
  git(named, "checkout", "-q", "lane");
  assert.equal(planOf(named, git(named, "rev-parse", "dev/build"), "HEAD").track, "B");
  const legacy = repoWithLane(["scripts/x.sh"], { ...GATE, "scripts/verify/risk-tier.js": trackStub(t, null) });
  git(legacy, "checkout", "-q", "lane");
  const plan = planOf(legacy, git(legacy, "rev-parse", "dev/build"), "HEAD");
  assert.equal(plan.track, "A");
  assert.equal(plan.gate, "full", "an old base still sizes the gate as it did");
});

test("recordStamp writes a range-bound harness ref with track B and a manifest; a harness record without one is refused", () => {
  const repo = repoWithLane(["functions/src/index.js"]);
  git(repo, "checkout", "-q", "lane");
  const base = git(repo, "rev-parse", "dev/build");
  const tree = git(repo, "rev-parse", "HEAD^{tree}");
  const manifest = planOf(repo, base, "HEAD", { manifest: true }).manifest;
  const ref = recordStamp(repo, "harness", base, manifest);
  assert.equal(ref, "refs/gates/harness/" + tree + "/" + base);
  assert.equal(gateStamp.state(repo, ref), "stamp");
  assert.match(git(repo, "cat-file", "tag", git(repo, "rev-parse", ref)), /^track=B$/m);
  assert.match(git(repo, "cat-file", "tag", git(repo, "rev-parse", ref)), /^impact=[0-9a-f]{64}$/m);
  assert.equal(gateStamp.expectedTrack(ref), "B");
  assert.throws(() => recordStamp(repo, "harness", base), /needs an impact manifest/);
  const full = recordStamp(repo, "full", base);
  assert.equal(full, "refs/gates/full/" + tree);
  assert.equal(gateStamp.state(repo, full), "stamp");
  assert.match(git(repo, "cat-file", "tag", git(repo, "rev-parse", full)), /^track=A$/m);
  assert.throws(() => recordStamp(repo, "harness2", base), /not a gate kind/);
});
