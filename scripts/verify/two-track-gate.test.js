"use strict";
// The base supervisor: the base commit's own classifier and pin tests run against the head tree, the base plan is the
// floor, and a harness record is range-bound, track B, with the manifest's sha and the run-time skipped set.
const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const test = require("node:test");
const { sealedEnv } = require("../build/lib/test-env");
const gateStamp = require("./lib/gate-stamp");
const impact = require("./lib/impact-manifest");
const tool = require("./two-track-gate");

const REPO = path.resolve(__dirname, "../..");
const TOOL = path.join(__dirname, "two-track-gate.js");
const BASE_CHECK = path.join(__dirname, "two-track-base-check.js");
const ENV = sealedEnv({ GIT_CONFIG_GLOBAL: "/dev/null", GIT_CONFIG_NOSYSTEM: "1", GIT_AUTHOR_NAME: "t", GIT_AUTHOR_EMAIL: "t@example.test", GIT_COMMITTER_NAME: "t", GIT_COMMITTER_EMAIL: "t@example.test" });
for (const name of ["GIT_DIR", "GIT_INDEX_FILE", "GIT_WORK_TREE", "GIT_PREFIX", "MERGE_GATE"]) delete ENV[name];

// A real full gate prints no STEP from risk-tier; the rows live in merge-gate.js, so the default plan has none.
const PLAN = (track, { tier = "T3", gate = "full", steps = [] } = {}) =>
  'console.log("TIER=' + tier + '\\nTOKENS=scripts\\n' + (track ? "TRACK=" + track + "\\n" : "") + 'REASON=a script\\nGATE=' + gate + '\\nACCEPTS=full,calendar\\nRECEIPT=independent' + steps.map((step) => "\\nSTEP=" + step).join("") + '");\n';
const MG_PLAN = (tier, gate, steps) => 'console.log(' + JSON.stringify(["TIER=" + tier, "GATE=" + gate, ...steps.map((step) => "STEP=" + step)].join("\n")) + ');\n';
const PIN = (name) => 'const fs = require("node:fs"); const path = require("node:path"); const test = require("node:test");\ntest("pin", () => { const root = process.env.PARENTODO_PIN_ROOT ? path.resolve(process.env.PARENTODO_PIN_ROOT) : process.cwd(); if (!fs.existsSync(path.join(root, "' + name + '"))) throw new Error("missing ' + name + '"); });\n';
const SELECTOR = 'console.log("some\\nfunctions/test/a.test.js");\n';

function fixture(t, options = {}) {
  const { basePlan = { track: "B" }, headPlan = { track: "B" }, baseMerge = { tier: "T3", gate: "full", steps: ["scripts/verify/run-checks.sh --all"] }, headMerge = baseMerge, baseHasTool = true, pinned = true, headPinFails = false, missingPin = null, linkRiskTier = false, dirty = false, registry = null, baseSupervisor = null, headSupervisor = null } = options;
  const dir = fs.realpathSync(fs.mkdtempSync(path.join(os.tmpdir(), "two-track-")));
  t.after(() => fs.rmSync(dir, { recursive: true, force: true }));
  const git = (...args) => {
    const result = spawnSync("git", args, { cwd: dir, env: ENV, encoding: "utf8" });
    assert.equal(result.status, 0, "git " + args.join(" ") + ": " + result.stderr);
    return result.stdout.trim();
  };
  const write = (rel, body) => {
    fs.mkdirSync(path.dirname(path.join(dir, rel)), { recursive: true });
    fs.writeFileSync(path.join(dir, rel), body);
  };
  git("init", "-q", "-b", "dev/build");
  for (const rel of tool.FROZEN_RUNNERS) {
    if (rel === "scripts/verify/risk-tier.js" && !baseHasTool) continue;
    // The supervisor runs the BASE copy of the quarantine parser on the head registry; the fixture carries the real one.
    write(rel, rel === "scripts/verify/lib/flaky-quarantine.js" ? fs.readFileSync(path.join(REPO, rel), "utf8") : "// stub\n");
  }
  for (const rel of tool.BASE_PINS) {
    if (rel === missingPin) continue;
    // One pin reads build-paths.sh from the head root, so a pin can reach the file the archive must carry.
    write(rel, PIN(rel === "scripts/verify/track-split.test.js" ? "scripts/build/build-paths.sh" : "pinned.txt"));
  }
  write("scripts/build/build-paths.sh", "#!/usr/bin/env bash\n");
  // The supervisor and its entry point share the base-copy module; the fixture's archive must carry it.
  write("scripts/verify/lib/base-copy.js", fs.readFileSync(path.join(REPO, "scripts/verify/lib/base-copy.js"), "utf8"));
  if (baseHasTool) {
    if (linkRiskTier) {
      write("scripts/verify/risk-tier-target.js", PLAN(basePlan.track, basePlan));
      fs.rmSync(path.join(dir, "scripts/verify/risk-tier.js"));
      fs.symlinkSync("risk-tier-target.js", path.join(dir, "scripts/verify/risk-tier.js"));
    } else write("scripts/verify/risk-tier.js", PLAN(basePlan.track, basePlan));
  }
  write("scripts/verify/merge-gate.js", MG_PLAN(baseMerge.tier, baseMerge.gate, baseMerge.steps));
  // The base copy of the supervisor: the real one, or a stand-in for a base that predates the harness gate.
  write("scripts/verify/two-track-gate.js", baseSupervisor === null ? fs.readFileSync(TOOL, "utf8") : baseSupervisor);
  write("scripts/verify/checks.d/10-swiftlint.sh", "");
  write("scripts/verify/checks.d/50-functions-tests.sh", "");
  write("scripts/verify/functions-test-deps.js", SELECTOR);
  if (registry !== null) {
    write("scripts/a.test.js", "// test\n");
    write("scripts/verify/flaky-quarantine.txt", registry);
  }
  fs.writeFileSync(path.join(dir, "pinned.txt"), "pinned\n");
  git("add", "-A");
  git("commit", "-q", "-m", "base");
  const base = git("rev-parse", "HEAD");
  if (baseSupervisor !== null) fs.writeFileSync(path.join(dir, "scripts/verify/two-track-gate.js"), fs.readFileSync(TOOL, "utf8"));
  if (headSupervisor !== null) fs.writeFileSync(path.join(dir, "scripts/verify/two-track-gate.js"), headSupervisor);
  fs.writeFileSync(path.join(dir, "scripts/verify/risk-tier.js"), PLAN(headPlan.track, headPlan));
  fs.writeFileSync(path.join(dir, "scripts/verify/merge-gate.js"), MG_PLAN(headMerge.tier, headMerge.gate, headMerge.steps));
  if (pinned) fs.writeFileSync(path.join(dir, "pinned.txt"), "pinned again\n");
  else fs.rmSync(path.join(dir, "pinned.txt"));
  if (headPinFails) fs.writeFileSync(path.join(dir, "scripts/verify/track.test.js"), 'require("node:test")("fails", () => { throw new Error("head edit"); });\n');
  git("add", "-A");
  git("commit", "-q", "-m", "head");
  const head = git("rev-parse", "HEAD");
  if (dirty) fs.writeFileSync(path.join(dir, "untracked.txt"), "dirty\n");
  return { dir, git, base, head };
}

const run = (dir, ...args) => spawnSync(process.execPath, [TOOL, ...args], { cwd: dir, env: ENV, encoding: "utf8" });

test("FROZEN_RUNNERS and BASE_PINS are the exact frozen sets", () => {
  assert.deepEqual(tool.FROZEN_RUNNERS, [
    "scripts/verify/risk-tier.js", "scripts/verify/merge-gate.js", "scripts/verify/diff-risk.js", "scripts/verify/gate-runner.js",
    "scripts/verify/run-merge-gate.sh", "scripts/verify/land-ff.sh", "scripts/verify/lib/changed-paths.js", "scripts/verify/lib/gate-stamp.js",
    "scripts/verify/check-stamps.js", "scripts/verify/lib/flaky-quarantine.js", "scripts/verify/lib/impact-manifest.js", "scripts/verify/lib/track-select.sh",
    "scripts/build/git-hooks/pre-commit", "scripts/build/git-hooks/commit-msg", "scripts/build/git-hooks/pre-merge-commit",
    "scripts/build/git-hooks/pre-push", "scripts/build/git-hooks/post-merge", "scripts/build/git-hooks/branch-policy.sh", "scripts/build/push-std.sh",
  ]);
  assert.deepEqual(tool.BASE_PINS, [
    "scripts/verify/risk-tier.test.js", "scripts/verify/risk-tier-differential.test.js", "scripts/verify/track.test.js",
    "scripts/verify/track-split.test.js", "scripts/verify/lib/changed-paths.test.js",
  ]);
  assert.ok(tool.ARCHIVE_PATHS.includes("scripts/build/build-paths.sh"), "the base copy must carry build-paths.sh for the changed-paths pin");
  for (const rel of tool.FROZEN_RUNNERS) assert.ok(fs.existsSync(path.join(REPO, rel)), rel + " exists in this tree");
});

test("--plan passes base B with head B and refuses base B with head A", (t) => {
  const good = fixture(t);
  const pass = run(good.dir, "--plan", good.base, good.head);
  assert.equal(pass.status, 0, pass.stderr);
  assert.match(pass.stdout, /^BASE_TRACK=B\nHEAD_TRACK=B\nTRACK_SELF=pass$/m);

  const bad = fixture(t, { headPlan: { track: "A" } });
  const fail = run(bad.dir, "--plan", bad.base, bad.head);
  assert.equal(fail.status, 1);
  assert.match(fail.stdout, /^BASE_TRACK=B\nHEAD_TRACK=A\nTRACK_SELF=fail$/m);
  assert.match(fail.stderr, /^TRACK-SELF: .+ at two-track-gate\.js:1\. Fix: /m);
});

test("--plan refuses a head that lowers the tier or gate, or drops a base row; adding a row passes", (t) => {
  const lowerGate = fixture(t, { basePlan: { track: "B", gate: "full" }, headPlan: { track: "B", gate: "design" } });
  const gate = run(lowerGate.dir, "--plan", lowerGate.base, lowerGate.head);
  assert.equal(gate.status, 1);
  assert.match(gate.stderr, /TRACK-SELF: .*head plans the design gate for a range the base plans the full gate/);

  const lowerTier = fixture(t, { basePlan: { track: "B", tier: "T3" }, headPlan: { track: "B", tier: "T2" } });
  assert.equal(run(lowerTier.dir, "--plan", lowerTier.base, lowerTier.head).status, 1);

  const dropped = fixture(t, { baseMerge: { tier: "T3", gate: "full", steps: ["a", "b"] }, headMerge: { tier: "T3", gate: "full", steps: ["a"] } });
  const drop = run(dropped.dir, "--plan", dropped.base, dropped.head);
  assert.equal(drop.status, 1);
  assert.match(drop.stderr, /TRACK-SELF: .*drops base merge-gate row\(s\): b/);

  const row = "scripts/verify/run-checks.sh --all";
  const added = fixture(t, { baseMerge: { tier: "T3", gate: "full", steps: [row] }, headMerge: { tier: "T3", gate: "full", steps: [row, "scripts/verify/verify-arch.sh"] } });
  const add = run(added.dir, "--plan", added.base, added.head);
  assert.equal(add.status, 0, add.stderr);
  const manifest = run(added.dir, "--manifest", added.base, added.head);
  assert.equal(manifest.status, 0, manifest.stderr);
  const record = JSON.parse(manifest.stdout.split("\n")[0]);
  assert.deepEqual(record.rows, [row], "the manifest is built from the base merge-gate rows, not the head's");
  assert.deepEqual(record.checks, ["10-swiftlint", "50-functions-tests"], "the full-gate rows now reach their checks");

  const lowerMergeGate = fixture(t, { baseMerge: { tier: "T3", gate: "full", steps: [row] }, headMerge: { tier: "T3", gate: "design", steps: [row] } });
  const mergeGate = run(lowerMergeGate.dir, "--plan", lowerMergeGate.base, lowerMergeGate.head);
  assert.equal(mergeGate.status, 1);
  assert.match(mergeGate.stderr, /the head plans the design gate for a range the base merge-gate plans the full gate/);
});

test("a docs-raised base takes the manifest tier and gate from merge-gate", (t) => {
  const row = "scripts/verify/run-checks.sh --all";
  const raised = fixture(t, {
    basePlan: { track: "B", tier: "T0", gate: "t0" },
    headPlan: { track: "B", tier: "T0", gate: "t0" },
    baseMerge: { tier: "T3", gate: "full", steps: [row] },
    headMerge: { tier: "T3", gate: "full", steps: [row] },
  });
  const manifest = run(raised.dir, "--manifest", raised.base, raised.head);
  assert.equal(manifest.status, 0, manifest.stderr);
  const record = JSON.parse(manifest.stdout.split("\n")[0]);
  assert.equal(record.tier, "T3", "the base risk-tier T0 was used instead of merge-gate's raised T3");
  assert.equal(record.gate, "full", "the base risk-tier t0 gate was used instead of merge-gate's raised full gate");
});

test("--plan refuses a base tool without TRACK, and a base without the tool, closed", (t) => {
  const noTrack = fixture(t, { basePlan: { track: null } });
  const missing = run(noTrack.dir, "--plan", noTrack.base, noTrack.head);
  assert.equal(missing.status, 1);
  assert.match(missing.stderr, /the base tool names no track/);

  const noTool = fixture(t, { baseHasTool: false });
  const absent = run(noTool.dir, "--plan", noTool.base, noTool.head);
  assert.equal(absent.status, 1);
  assert.match(absent.stderr, /scripts\/verify\/risk-tier\.js/);
});

test("--plan refuses a symlink in the base copy before any tool runs", (t) => {
  const linked = fixture(t, { linkRiskTier: true });
  const refused = run(linked.dir, "--plan", linked.base, linked.head);
  assert.equal(refused.status, 1);
  assert.match(refused.stderr, /scripts\/verify\/risk-tier\.js, which is not a regular file/);
});

test("--pins runs the base pin files against the head tree, and the head's edit of a pin does not change the verdict", (t) => {
  const green = fixture(t);
  const pass = run(green.dir, "--pins", green.base, green.head);
  assert.equal(pass.status, 0, pass.stderr);
  assert.match(pass.stdout, /^PINS=pass$/m);

  const red = fixture(t, { pinned: false });
  const fail = run(red.dir, "--pins", red.base, red.head);
  assert.equal(fail.status, 1);
  assert.match(fail.stderr, /the base pin scripts\/verify\/risk-tier\.test\.js failed on the head tree/);

  const edited = fixture(t, { headPinFails: true });
  const still = run(edited.dir, "--pins", edited.base, edited.head);
  assert.equal(still.status, 0, "the head's copy of a pin was run instead of the base copy: " + still.stderr);
  assert.match(still.stdout, /^PINS=pass$/m);
});

test("--pins does not need a passing plan: a MIXED range still runs the base pins", (t) => {
  const mixed = fixture(t, { basePlan: { track: "MIXED" }, headPlan: { track: "MIXED" } });
  const result = run(mixed.dir, "--pins", mixed.base, mixed.head);
  assert.equal(result.status, 0, result.stderr);
  assert.match(result.stdout, /^PINS=pass$/m);
});

test("--pins refuses a missing base pin, --check runs both, and --manifest writes nothing", (t) => {
  const missing = fixture(t, { missingPin: "scripts/verify/track.test.js" });
  const absent = run(missing.dir, "--pins", missing.base, missing.head);
  assert.equal(absent.status, 1);
  assert.match(absent.stderr, /the base has no scripts\/verify\/track\.test\.js/);

  const both = fixture(t);
  assert.equal(run(both.dir, "--check", both.base, both.head).status, 0);

  const manifest = run(both.dir, "--manifest", both.base, both.head);
  assert.equal(manifest.status, 0, manifest.stderr);
  const lines = manifest.stdout.split("\n");
  const record = JSON.parse(lines[0]);
  assert.equal(record.track, "B");
  assert.deepEqual(record.quarantine, []);
  assert.deepEqual(record.pins, [...tool.BASE_PINS].sort());
  assert.match(lines[1], /^IMPACT=[0-9a-f]{64}$/);
  assert.equal(record.tree, both.git("rev-parse", "HEAD^{tree}"));
  assert.deepEqual(both.git("for-each-ref", "refs/gates"), "");
  assert.equal(fs.existsSync(path.join(both.dir, ".git", "parentodo-gate-manifests")), false);
});

test("--manifest refuses a head that is not HEAD and a dirty tree", (t) => {
  const notHead = fixture(t);
  const refused = run(notHead.dir, "--manifest", notHead.base, notHead.base);
  assert.equal(refused.status, 1);
  assert.match(refused.stderr, /is not HEAD/);

  const dirty = fixture(t, { dirty: true });
  const untracked = run(dirty.dir, "--manifest", dirty.base, dirty.head);
  assert.equal(untracked.status, 1);
  assert.match(untracked.stderr, /uncommitted or untracked files/);
});

test("--stamp writes the range-bound harness ref with track B, the impact and the skipped set", (t) => {
  const good = fixture(t, { registry: "scripts/a.test.js\thuman:test\t2099-12-31\tknown flaky\n" });
  const stamped = run(good.dir, "--stamp", good.base);
  assert.equal(stamped.status, 0, stamped.stderr);
  const tree = good.git("rev-parse", "HEAD^{tree}");
  const ref = "refs/gates/harness/" + tree + "/" + good.base;
  assert.match(stamped.stdout, new RegExp("^" + ref.replace(/[/.]/g, "\\$&") + "$", "m"));
  assert.match(stamped.stdout, /^SKIPPED=scripts\/a\.test\.js$/m);
  assert.equal(gateStamp.state(good.dir, ref), "stamp");
  const body = good.git("cat-file", "tag", good.git("rev-parse", ref));
  assert.match(body, /^track=B$/m);
  assert.match(body, /^skipped=scripts\/a\.test\.js$/m);
  const sha = /^impact=([0-9a-f]{64})$/m.exec(body)[1];
  const file = impact.manifestPath(good.dir, "harness", tree, good.base);
  assert.ok(fs.existsSync(file), "the manifest file is missing");
  assert.equal(impact.digest(JSON.parse(fs.readFileSync(file, "utf8"))), sha);
  assert.match(stamped.stdout, new RegExp("^IMPACT=" + sha + "$", "m"));
  const manifest = run(good.dir, "--manifest", good.base, good.head);
  assert.equal(manifest.status, 0, manifest.stderr);
  assert.deepEqual(JSON.parse(manifest.stdout.split("\n")[0]).quarantine, [["scripts/a.test.js", "human:test", "2099-12-31"]], "the base copy did not read the head registry");

  // The same registry at a later date changes only the run-time skipped line; the manifest stays byte-identical.
  const before = fs.readFileSync(file, "utf8");
  const later = spawnSync(process.execPath, [TOOL, "--stamp", good.base], { cwd: good.dir, env: { ...ENV, PARENTODO_QUARANTINE_TODAY: "2100-01-01" }, encoding: "utf8" });
  assert.equal(later.status, 0, later.stderr);
  assert.match(later.stdout, /^SKIPPED=none$/m);
  assert.match(good.git("cat-file", "tag", good.git("rev-parse", ref)), /^skipped=$/m);
  assert.equal(fs.readFileSync(file, "utf8"), before, "the manifest changed with the run date");
  assert.ok(gateStamp.write(good.dir, "refs/gates/harness/" + tree + "/" + "a".repeat(40), "HEAD", { track: "A", impact: sha }));
  assert.equal(gateStamp.state(good.dir, "refs/gates/harness/" + tree + "/" + "a".repeat(40)), "foreign");
});

test("--stamp refuses A/A but stamps A/B, and refuses a dirty tree, a non-ancestor and a failing check", (t) => {
  const aa = fixture(t, { basePlan: { track: "A" }, headPlan: { track: "A" } });
  const refused = run(aa.dir, "--stamp", aa.base);
  assert.equal(refused.status, 1);
  assert.match(refused.stderr, /a harness record needs the head plan to be track B/);
  assert.deepEqual(aa.git("for-each-ref", "refs/gates"), "");

  // A -> B is the stricter tightening, so the harness record may be written.
  const ab = fixture(t, { basePlan: { track: "A" }, headPlan: { track: "B" } });
  const stamped = run(ab.dir, "--stamp", ab.base);
  assert.equal(stamped.status, 0, stamped.stderr);
  const abTree = ab.git("rev-parse", "HEAD^{tree}");
  const abRef = "refs/gates/harness/" + abTree + "/" + ab.base;
  assert.equal(gateStamp.state(ab.dir, abRef), "stamp");
  assert.match(ab.git("cat-file", "tag", ab.git("rev-parse", abRef)), /^track=B$/m);
  assert.equal(JSON.parse(fs.readFileSync(impact.manifestPath(ab.dir, "harness", abTree, ab.base), "utf8")).track, "B", "the manifest track is the landing track");

  const dirty = fixture(t, { dirty: true });
  const untracked = run(dirty.dir, "--stamp", dirty.base);
  assert.equal(untracked.status, 1);
  assert.match(untracked.stderr, /uncommitted or untracked files/);

  const apart = fixture(t);
  apart.git("checkout", "-q", "-b", "side", apart.base);
  fs.writeFileSync(path.join(apart.dir, "side.txt"), "side\n");
  apart.git("add", "side.txt");
  apart.git("commit", "-q", "-m", "side");
  const side = apart.git("rev-parse", "HEAD");
  apart.git("checkout", "-q", "dev/build");
  const notAncestor = run(apart.dir, "--stamp", side);
  assert.equal(notAncestor.status, 1);
  assert.match(notAncestor.stderr, /not an ancestor of HEAD/);

  const red = fixture(t, { headPlan: { track: "A" } });
  const failed = run(red.dir, "--stamp", red.base);
  assert.equal(failed.status, 1);
  assert.deepEqual(red.git("for-each-ref", "refs/gates"), "");
});

const runBootstrap = (dir, ...args) => spawnSync(process.execPath, [BASE_CHECK, ...args], { cwd: dir, env: ENV, encoding: "utf8" });

test("the harness row runs the base supervisor, and a base that knows harness is final", (t) => {
  const harnessRow = "node scripts/verify/two-track-base-check.js BASE HEAD";
  // The base predates the harness gate: its merge-gate names a product gate, so the head's rules judge this landing once.
  const stale = fixture(t, {
    baseMerge: { tier: "T3", gate: "full", steps: ["scripts/verify/run-checks.sh --all"] },
    headMerge: { tier: "T3", gate: "harness", steps: [harnessRow] },
    // A supervisor from before the flip: its plan refuses the harness rows, and it knows no harness gate.
    baseSupervisor: 'if (process.argv.includes("--pins")) { console.log("PINS=pass"); process.exit(0); }\nconsole.error("TRACK-SELF: the old supervisor refuses a harness plan"); process.exit(1);\n',
  });
  const bootstrap = runBootstrap(stale.dir, stale.base, stale.head);
  assert.equal(bootstrap.status, 0, bootstrap.stdout + bootstrap.stderr);
  assert.match(bootstrap.stdout, /^PINS=pass$/m);
  assert.match(bootstrap.stdout, /^TRACK_SELF=pass$/m);
  assert.match(bootstrap.stdout, /^BOOTSTRAP=the base [0-9a-f]{12} predates the harness gate; this landing is judged by the head supervisor once$/m);

  const known = fixture(t, {
    baseMerge: { tier: "T3", gate: "harness", steps: [harnessRow] },
    headMerge: { tier: "T3", gate: "harness", steps: [harnessRow] },
  });
  const authoritative = runBootstrap(known.dir, known.base, known.head);
  assert.equal(authoritative.status, 0, authoritative.stdout + authoritative.stderr);
  assert.doesNotMatch(authoritative.stdout, /^BOOTSTRAP=/m);
});

// The entry point must not load another head gate module for its extraction, or a one-file edit there could reopen the
// row. Its only head require is the lazy head-rules path.
test("the base check loads no head gate module except the lazy head-rules path", () => {
  const source = fs.readFileSync(BASE_CHECK, "utf8");
  assert.doesNotMatch(source, /require\("\.\/lib\/base-copy\.js"\)/, "the entry point loads the head base-copy module");
  assert.equal([...source.matchAll(/require\("\.\/two-track-gate\.js"\)/g)].length, 1, "the head supervisor is loaded other than once");
});

// Pre-review finding 1: the row must not load the head's supervisor at all. The base supervisor's own plan lines prove
// the base copy ran even when the head's supervisor exits on load.
test("the base check never loads the head supervisor", (t) => {
  const harnessRow = "node scripts/verify/two-track-base-check.js BASE HEAD";
  const repo = fixture(t, {
    baseMerge: { tier: "T3", gate: "harness", steps: [harnessRow] },
    headMerge: { tier: "T3", gate: "harness", steps: [harnessRow] },
    headSupervisor: 'process.exit(0);\n',
  });
  const passed = runBootstrap(repo.dir, repo.base, repo.head);
  assert.equal(passed.status, 0, passed.stdout + passed.stderr);
  assert.match(passed.stdout, /^TRACK_SELF=pass$/m, "the base supervisor did not run: " + passed.stdout);
  assert.doesNotMatch(passed.stdout, /^BOOTSTRAP=/m);
});

// Pre-review finding 1: a head that stubs the supervisor to exit 0 must not hide a base that knows harness and refused a
// dropped harness row.
test("a stubbed head supervisor cannot hide the base's refusal of a dropped harness row", (t) => {
  const harnessRow = "node scripts/verify/two-track-base-check.js BASE HEAD";
  const repo = fixture(t, {
    baseMerge: { tier: "T3", gate: "harness", steps: [harnessRow] },
    headMerge: { tier: "T3", gate: "harness", steps: [] },
    headSupervisor: 'process.exit(0);\n',
  });
  const refused = runBootstrap(repo.dir, repo.base, repo.head);
  assert.equal(refused.status, 1, refused.stdout + refused.stderr);
  assert.match(refused.stderr, /knows the harness gate and refused this range/);
  assert.doesNotMatch(refused.stdout, /^BOOTSTRAP=/m);
});

