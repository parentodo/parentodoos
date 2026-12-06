"use strict";
// Issue #209: the harness merge gate may run on imac and opti, and only the M4 runs the rest. machineProblem judges a
// plan by the rows of GATES.harness (diff-risk.js), and a harness stamp pushed from another Mac lands on the M4.
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const os = require("node:os");
const { spawnSync } = require("node:child_process");
const test = require("node:test");
const { sealedEnv } = require("../build/lib/test-env");
const { parsePlan, machineProblem } = require("./gate-runner.js");
const { GATE, repoWithLane, git, hookHelpers, here, put } = require("./lib/merge-gate-harness.js");
const gateStamp = require("./lib/gate-stamp.js");
const impact = require("./lib/impact-manifest.js");
const { recordStamp } = require("./merge-gate.js");
const { parseCard, preflight, gateStampState } = require("../autopilot/merge-guard.js");
const { cardId } = require("../autopilot/lib/verdict-card.js");

const TOOLS = { ...GATE, "scripts/verify/land-ff.sh": here("land-ff.sh"), "scripts/verify/fetch-gate-stamps.sh": here("fetch-gate-stamps.sh") };

function planOf(files) {
  const repo = repoWithLane(files, TOOLS);
  git(repo, "checkout", "-q", "lane");
  const r = spawnSync("node", ["scripts/verify/merge-gate.js", "--plan", "dev/build"], { cwd: repo, encoding: "utf8", env: sealedEnv() });
  assert.equal(r.status, 0, r.stderr);
  return { repo, plan: parsePlan(r.stdout.trim()) };
}

const HARNESS = planOf(["scripts/tool.sh"]).plan;
const WITH_BUILD = planOf(["scripts/build/tool.sh"]).plan;
const MIXED = planOf(["scripts/tool.sh", "functions/src/x.js"]).plan;
const FULL = planOf(["functions/src/x.js"]).plan;
const UNIT_BUILD_ROW = "~/.local/bin/buildslot scripts/local-build.sh --gate --phase unit";

test("the real planner gives the plans these cases use", () => {
  assert.deepEqual([HARNESS.gate, WITH_BUILD.gate, MIXED.gate, FULL.gate], ["harness", "harness", "harness", "full"]);
  assert.deepEqual([HARNESS.steps.length, WITH_BUILD.steps.length, MIXED.steps.length], [3, 4, 7]);
  assert.equal(WITH_BUILD.steps[3], UNIT_BUILD_ROW);
});

test("off the M4 a harness plan with exactly the harness rows is allowed", () => {
  assert.equal(machineProblem(HARNESS, false), null);
});

test("off the M4 a harness plan with the unit build row is refused, and the message names that row and the M4", () => {
  const message = machineProblem(WITH_BUILD, false);
  assert.match(message, /^run-merge-gate: .* at scripts\/verify\/gate-runner\.js:\d+\. Fix: /);
  assert.ok(message.includes(UNIT_BUILD_ROW), message);
  assert.match(message, /M4/);
});

test("off the M4 a MIXED harness plan with a product row is refused", () => {
  const message = machineProblem(MIXED, false);
  assert.match(message, /^run-merge-gate: /);
  assert.ok(message.includes("scripts/verify/verify-arch.sh"), message);
});

test("off the M4 a full gate plan is refused and names the gate", () => {
  const message = machineProblem(FULL, false);
  assert.match(message, /^run-merge-gate: .*the full gate/);
  assert.match(message, /M4/);
});

test("on the M4 every one of those plans is allowed", () => {
  for (const plan of [HARNESS, WITH_BUILD, MIXED, FULL]) assert.equal(machineProblem(plan, true), null);
});

test("the plan's base sha, not a placeholder, makes the first harness row match", () => {
  const stale = { ...HARNESS, steps: HARNESS.steps.map((row) => row.replace(HARNESS.base, "{base}")) };
  assert.match(machineProblem(stale, false), /\{base\}/);
});

// A harness stamp the real gate code wrote in one clone ("imac") and pushed to origin lands on another clone ("the
// M4") once fetch-gate-stamps.sh has fetched it, both for land-ff.sh and for the verdict card's gate condition.
test("a harness stamp pushed from imac lands on the M4 only after fetch-gate-stamps.sh", () => {
  const { repo: imac, plan } = planOf(["scripts/tool.sh"]);
  const tree = git(imac, "rev-parse", "HEAD^{tree}");
  const head = git(imac, "rev-parse", "HEAD");
  const manifest = impact.build({ root: imac, base: plan.base, head, tree, tier: plan.tier, gate: plan.gate, track: plan.track, rows: plan.steps, changed: ["scripts/tool.sh"] });
  const ref = recordStamp(imac, plan.gate, plan.base, manifest.manifest, [], plan.track);
  assert.equal(ref, "refs/gates/harness/" + tree + "/" + plan.base);
  git(imac, "push", "-q", "origin", "lane", ref);

  const m4 = path.join(fs.mkdtempSync(path.join(os.tmpdir(), "gate-machine-")), "m4");
  git(os.tmpdir(), "clone", "-q", "-b", "dev/build", git(imac, "remote", "get-url", "origin"), m4);
  git(m4, "config", "user.email", "t@example.com");
  git(m4, "config", "user.name", "T");
  const land = () => spawnSync("bash", ["scripts/verify/land-ff.sh", "origin/lane"], { cwd: m4, encoding: "utf8", env: sealedEnv() });
  const fetch = () => spawnSync("bash", ["scripts/verify/fetch-gate-stamps.sh"], { cwd: m4, encoding: "utf8", env: sealedEnv() });

  const card = parseCard(["Autopilot verdict", "Recommendation: MERGE-READY", "Card-Id: " + cardId({ pr: 9, base: plan.base, head, tree, gate: ref, receipt: "reviews/9.md" }),
    "Base D: " + plan.base, "Head H: " + head, "Merge tree T2: " + tree, "Card time: 2026-12-06T00:00:00Z", "Gate: harness pass stamp=" + ref,
    "Independent review: reviewer=human:r receipt=reviews/9.md range=a..b verdict=APPROVE", "Stale: no"].join("\n"));
  const guard = () => {
    const gateState = gateStampState(m4, ref);
    return preflight({ pr: 9, as: "owner", card, current: { base: plan.base, head }, tree, gateState, gateKnown: gateState === "stamp" && gateStamp.recordDeltaCovers(m4, ref, plan.base),
      receiptVerified: true, hold: false, allowedActors: ["owner"] }).reasons.filter((reason) => /^gate/.test(reason));
  };

  const before = land();
  assert.equal(before.status, 1, before.stdout + before.stderr);
  assert.match(before.stderr, /GATE=harness .*needs a passed harness gate/);
  assert.deepEqual(guard(), ["gate stamp is missing: " + ref]);

  const fetched = fetch();
  assert.equal(fetched.status, 0, fetched.stderr);
  const after = land();
  assert.equal(after.status, 0, after.stdout + after.stderr);
  assert.equal(git(m4, "rev-parse", "dev/build"), head);
  assert.deepEqual(guard(), []);
});
