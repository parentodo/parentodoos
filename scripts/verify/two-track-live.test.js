"use strict";
// The two-track gate is live: a product range keeps its product gate, a harness range takes the harness rows, a mixed
// range runs both (the product rows of the gate its product paths alone need), and a track the base plan cannot name
// refuses. The harness record carries the landing track, and a harness run never skips the script tests on a lane stamp.
const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const test = require("node:test");
const { sealedEnv } = require("../build/lib/test-env");
const { GATES, neededRows, HARNESS_BUILD_ROW } = require("./diff-risk");
const { planOf, recordStamp } = require("./merge-gate");
const { planTrackProblem } = require("./gate-runner");
const gateStamp = require("./lib/gate-stamp");
const { git, GATE, repoWithLane } = require("./lib/merge-gate-harness");

const baseSha = (repo) => git(repo, "rev-parse", "dev/build");
const harnessRows = (base) => GATES.harness.map((row) => row.replace("{base}", base));

function stubRiskTier(t, track) {
  const file = path.join(fs.mkdtempSync(path.join(os.tmpdir(), "track-live-stub-")), "risk-tier.js");
  t.after(() => fs.rmSync(path.dirname(file), { recursive: true, force: true }));
  const lines = ["TIER=T3", "TOKENS=scripts", "TRACK=" + track, "REASON=a script", "GATE=full", "ACCEPTS=full,calendar", "RECEIPT=independent"];
  fs.writeFileSync(file, "console.log(" + JSON.stringify(lines.join("\n")) + ");\n");
  return file;
}

test("an A range plans the product gate and none of the harness rows", () => {
  const repo = repoWithLane(["parentodo-ios/Parentodo/Sources/Views/HomeView.swift"]);
  git(repo, "checkout", "-q", "lane");
  const plan = planOf(repo, baseSha(repo), "HEAD");
  assert.equal(plan.track, "A");
  assert.equal(plan.gate, "design");
  assert.deepEqual(plan.accepts, ["design", "full", "calendar"]);
  assert.deepEqual(plan.steps, GATES.design);
  assert.deepEqual(plan.steps.filter((row) => GATES.harness.includes(row)), []);
});

test("a B range plans the harness gate, every harness row with the base sha, and no product row", () => {
  const repo = repoWithLane(["scripts/verify/example.js"]);
  git(repo, "checkout", "-q", "lane");
  const base = baseSha(repo);
  const plan = planOf(repo, base, "HEAD");
  assert.equal(plan.track, "B");
  assert.equal(plan.gate, "harness");
  assert.deepEqual(plan.accepts, ["harness"]);
  assert.deepEqual(plan.steps, harnessRows(base));
  assert.ok(plan.steps.includes("node scripts/verify/two-track-base-check.js " + base + " HEAD"), plan.steps.join("\n"));
  assert.deepEqual(plan.steps.filter((row) => GATES.full.includes(row)), []);
  assert.ok(plan.lines.includes("GATE=harness"), plan.lines.join("\n"));
  assert.ok(plan.lines.includes("TRACK=B"), plan.lines.join("\n"));
  assert.deepEqual(plan.lines.filter((line) => line.startsWith("STEP=")), [], "a stale short-gate STEP line survived");
});

test("a B range that changes the build orchestration also runs the unit build", () => {
  const repo = repoWithLane(["scripts/build/local-build.sh"]);
  git(repo, "checkout", "-q", "lane");
  const plan = planOf(repo, baseSha(repo), "HEAD");
  assert.equal(plan.track, "B");
  assert.equal(plan.gate, "harness");
  assert.ok(plan.steps.includes(HARNESS_BUILD_ROW), plan.steps.join("\n"));
  assert.match(HARNESS_BUILD_ROW, /\s--gate(\s|$)/);
});

test("a MIXED range runs the harness rows first, then the product rows, deduplicated", () => {
  const repo = repoWithLane(["scripts/verify/example.js", "functions/src/x.js"]);
  git(repo, "checkout", "-q", "lane");
  const base = baseSha(repo);
  const plan = planOf(repo, base, "HEAD");
  const product = neededRows(GATES.full, ["scripts/verify/example.js", "functions/src/x.js"]);
  assert.equal(plan.track, "MIXED");
  assert.equal(plan.gate, "harness");
  assert.deepEqual(plan.steps, [...new Set([...harnessRows(base), ...product])]);
  assert.deepEqual(plan.steps.slice(0, harnessRows(base).length), harnessRows(base), "the harness rows did not come first");
  assert.equal(new Set(plan.steps).size, plan.steps.length, "the plan repeats a row");
  assert.ok(plan.steps.some((row) => /verify-arch\.sh/.test(row)), plan.steps.join("\n"));
  assert.ok(!plan.steps.some((row) => /check-formal-model\.js --gate/.test(row)), "a row the range cannot affect stayed");
});

// The base fixture: the gate tools plus one test of the given path that names docs/plans/x.md by its basename.
function readerBase(t, rel) {
  const file = path.join(fs.mkdtempSync(path.join(os.tmpdir(), "track-live-reader-")), path.basename(rel));
  t.after(() => fs.rmSync(path.dirname(file), { recursive: true, force: true }));
  fs.writeFileSync(file, "// reads x.md\n");
  return { ...GATE, [rel]: file };
}

const mixedPlan = (files, base) => {
  const repo = repoWithLane(files, base);
  git(repo, "checkout", "-q", "lane");
  const sha = baseSha(repo);
  return { sha, plan: planOf(repo, sha, "HEAD") };
};

const harnessLiteral = (sha) => [
  "node scripts/verify/two-track-base-check.js " + sha + " HEAD",
  "PARENTODO_GATE_ROW=1 scripts/verify/run-checks.sh --all",
  "PARENTODO_HARNESS_GATE=1 scripts/verify/preflight-doctor.sh --script-tests",
];
const FULL_PRODUCT = [
  "scripts/verify/verify-arch.sh",
  "scripts/verify/run-checks.sh --commit HEAD --except 10-swiftlint,11-architecture,14-symlinks,15-ios-source-scans,50-functions-tests",
  "FSCHED_GRAPH_SHARDS=all ~/.local/bin/buildslot scripts/local-build.sh --gate --phase rules,functions,unit,integration,app --formal-checked-by-gate",
];

test("a MIXED range whose product side is one doc runs only the harness rows, even when a script test reads the doc", (t) => {
  const { sha, plan } = mixedPlan(["scripts/verify/example.js", "docs/plans/x.md"], readerBase(t, "scripts/verify/reader.test.js"));
  assert.equal(plan.track, "MIXED");
  assert.equal(plan.gate, "harness");
  assert.deepEqual(plan.accepts, ["harness"]);
  assert.ok(plan.lines.includes("PRODUCT_GATE=t0"), plan.lines.join("\n"));
  assert.deepEqual(plan.steps, harnessLiteral(sha));
});

test("a MIXED range whose doc an app test reads runs the full product rows after the harness rows", (t) => {
  const { sha, plan } = mixedPlan(["scripts/verify/example.js", "docs/plans/x.md"], readerBase(t, "parentodo-ios/ParentodoTests/ReaderTests.swift"));
  assert.equal(plan.track, "MIXED");
  assert.deepEqual(plan.steps, [...harnessLiteral(sha), ...FULL_PRODUCT]);
});

test("a MIXED range with app source runs the harness rows, then the full product rows", () => {
  const { sha, plan } = mixedPlan(["scripts/verify/example.js", "parentodo-ios/Parentodo/Sources/App/X.swift"]);
  assert.equal(plan.track, "MIXED");
  assert.ok(plan.lines.includes("PRODUCT_GATE=full"), plan.lines.join("\n"));
  assert.deepEqual(plan.steps, [...harnessLiteral(sha), ...FULL_PRODUCT]);
});

test("a MIXED plan from a base tool that prints no PRODUCT_GATE keeps the whole range's product rows", (t) => {
  const { sha, plan } = mixedPlan(["scripts/verify/example.js", "docs/plans/x.md"], { ...GATE, "scripts/verify/risk-tier.js": stubRiskTier(t, "MIXED") });
  assert.deepEqual(plan.steps, [...harnessLiteral(sha), ...FULL_PRODUCT]);
});

test("a malformed or unknown TRACK line sets plan.invalid, and merge-gate.js --plan exits 2", (t) => {
  for (const track of ["", "X"]) {
    const repo = repoWithLane(["scripts/example.js"], { ...GATE, "scripts/verify/risk-tier.js": stubRiskTier(t, track) });
    git(repo, "checkout", "-q", "lane");
    const plan = planOf(repo, baseSha(repo), "HEAD");
    assert.ok(plan.invalid, "track '" + track + "' did not refuse");
    assert.match(plan.invalid, /^MERGE-GATE: .* at scripts\/verify\/merge-gate\.js:1\. Fix: /);
    const cli = spawnSync("node", ["scripts/verify/merge-gate.js", "--plan", "dev/build"], { cwd: repo, encoding: "utf8" });
    assert.equal(cli.status, 2, cli.stdout + cli.stderr);
    assert.match(cli.stderr, /^MERGE-GATE: .* at scripts\/verify\/merge-gate\.js:1\. Fix: /m);
  }
});

test("planTrackProblem: A/full ok, legacy null ok, X refuses, A/harness refuses, B/full refuses, MIXED/harness ok", () => {
  assert.equal(planTrackProblem({ gate: "full", track: "A" }), null);
  assert.equal(planTrackProblem({ gate: "full", track: null }), null);
  assert.match(planTrackProblem({ gate: "full", track: "X" }), /not A, B or MIXED/);
  assert.match(planTrackProblem({ gate: "harness", track: "A" }), /harness gate/);
  assert.match(planTrackProblem({ gate: "full", track: "B" }), /track B or MIXED/);
  assert.equal(planTrackProblem({ gate: "harness", track: "MIXED" }), null);
});

test("a harness record carries track MIXED, and a harness tag that says A is foreign", () => {
  const repo = repoWithLane(["functions/src/index.js"]);
  git(repo, "checkout", "-q", "lane");
  const base = baseSha(repo);
  const plan = planOf(repo, base, "HEAD", { manifest: true });
  const tree = git(repo, "rev-parse", "HEAD^{tree}");
  const ref = recordStamp(repo, "harness", base, plan.manifest, undefined, "MIXED");
  assert.equal(ref, "refs/gates/harness/" + tree + "/" + base);
  assert.equal(gateStamp.state(repo, ref), "stamp");
  assert.match(git(repo, "cat-file", "tag", git(repo, "rev-parse", ref)), /^track=MIXED$/m);
  assert.throws(() => recordStamp(repo, "full", base, null, undefined, "MIXED"), /track A/);
  const other = "refs/gates/harness/" + tree + "/" + "a".repeat(40);
  assert.ok(gateStamp.write(repo, other, "HEAD", { track: "A", impact: plan.impact }));
  assert.equal(gateStamp.state(repo, other), "foreign");
});

test("a harness run cannot use a lane stamp to skip the script tests", (t) => {
  const root = fs.realpathSync(fs.mkdtempSync(path.join(os.tmpdir(), "parentodo-harness-suite-")));
  t.after(() => fs.rmSync(root, { recursive: true, force: true }));
  spawnSync("git", ["init", "-q"], { cwd: root });
  fs.mkdirSync(path.join(root, "scripts"));
  const runs = path.join(root, ".git", "runs");
  fs.writeFileSync(
    path.join(root, "scripts", "counted.test.js"),
    'require("node:fs").appendFileSync(process.env.RUNS_FILE, "run\\n"); require("node:test")("ok", () => {});\n',
  );
  const script = [
    "set -euo pipefail",
    'info() { :; }; ok() { :; }; warn() { :; }; err() { :; }',
    'record() { echo "record: $*"; }',
    'source "' + path.join(__dirname, "preflight", "checks-scripts.sh") + '"',
    "check_script_tests",
  ].join("\n");
  const run = (extra = {}) => {
    const result = spawnSync("bash", ["-c", script], { encoding: "utf8", timeout: 300000, env: sealedEnv({ REPO_TOPLEVEL: root, RUNS_FILE: runs, ...extra }) });
    assert.equal(result.status, 0, result.stdout + result.stderr);
    return result.stdout;
  };
  const count = () => fs.readFileSync(runs, "utf8").split("\n").filter(Boolean).length;

  run();
  assert.equal(count(), 1);
  assert.ok(fs.existsSync(path.join(root, ".git", "parentodo-script-tests.closure")), "the first pass wrote no closure record");
  const lane = run({ MERGE_GATE: "true" });
  assert.equal(count(), 1, "the lane stamp did not stop a second run: " + lane);
  assert.match(lane, /record: script_tests info true false skipped: inputs unchanged since the last pass none/);
  // Remove the closure record, so only the bare stamp could excuse a run. The harness row must ignore it.
  fs.rmSync(path.join(root, ".git", "parentodo-script-tests.closure"));
  const bareStampHarness = run({ PARENTODO_HARNESS_GATE: "1" });
  assert.equal(count(), 2, "the harness gate trusted the bare stamp: " + bareStampHarness);
  // Remove the bare stamp, so only the closure record could excuse a run. The harness row must ignore it too.
  fs.rmSync(path.join(root, ".git", "parentodo-script-tests.stamp"));
  const closureOnly = run({ PARENTODO_HARNESS_GATE: "1" });
  assert.equal(count(), 3, "the harness gate trusted the closure record: " + closureOnly);
  const harness = run({ MERGE_GATE: "true", PARENTODO_HARNESS_GATE: "1" });
  assert.equal(count(), 4, "the harness gate skipped the suite on a lane record: " + harness);
  assert.match(harness, /record: script_tests warn true false 1 script test files pass none/);
});

test("preflight-doctor --script-tests runs the suite and refuses a failing one", (t) => {
  const root = fs.realpathSync(fs.mkdtempSync(path.join(os.tmpdir(), "parentodo-doctor-suite-")));
  t.after(() => fs.rmSync(root, { recursive: true, force: true }));
  spawnSync("git", ["init", "-q"], { cwd: root });
  fs.mkdirSync(path.join(root, "scripts"));
  const runs = path.join(root, ".git", "runs");
  fs.writeFileSync(path.join(root, "scripts", "pass.test.js"), 'require("node:fs").appendFileSync(process.env.RUNS_FILE, "run\\n"); require("node:test")("ok", () => {});\n');
  const doctor = () => spawnSync("bash", [path.join(__dirname, "preflight-doctor.sh"), "--script-tests"], {
    cwd: root,
    encoding: "utf8",
    timeout: 300000,
    env: sealedEnv({ RUNS_FILE: runs, PREFLIGHT_JSON_PATH: path.join(root, "preflight.json"), PARENTODO_SCRIPT_TESTS_STAMP: path.join(root, ".git", "stamp") }),
  });

  const good = doctor();
  assert.equal(good.status, 0, good.stdout + good.stderr);
  assert.match(good.stdout, /script tests pass \(1 files\)/);
  assert.equal(fs.readFileSync(runs, "utf8").trim().split("\n").length, 1);

  fs.writeFileSync(path.join(root, "scripts", "fail.test.js"), 'require("node:test")("bad", () => { throw new Error("x"); });\n');
  const bad = doctor();
  assert.equal(bad.status, 2, bad.stdout + bad.stderr);
  assert.match(bad.stdout, /status=refused/);
  assert.match(bad.stdout, /script tests/);
});
