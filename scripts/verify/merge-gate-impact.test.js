"use strict";
// The impact target manifest on a real gate plan: reproducible bytes, only the rows and functions tests the range can
// affect, and a manifest file plus impact= in the gate record.
const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const test = require("node:test");
const { planOf, recordStamp } = require("./merge-gate");
const impact = require("./lib/impact-manifest");
const gateStamp = require("./lib/gate-stamp");
const { git, GATE, repoWithLane } = require("./lib/merge-gate-harness");

const IDS = ["10-swiftlint", "11-architecture", "14-symlinks", "15-ios-source-scans", "41-tokens", "50-functions-tests", "74-merge-gate"];

function base(t) {
  const dir = fs.realpathSync(fs.mkdtempSync(path.join(os.tmpdir(), "impact-base-")));
  t.after(() => fs.rmSync(dir, { recursive: true, force: true }));
  const files = {
    ...GATE,
    // merge-gate.js requires these; the base has to carry them or the CLI cannot load.
    "scripts/verify/lib/impact-manifest.js": path.join(__dirname, "lib", "impact-manifest.js"),
    "scripts/verify/lib/flaky-quarantine.js": path.join(__dirname, "lib", "flaky-quarantine.js"),
  };
  for (const id of IDS) {
    const file = path.join(dir, id + ".sh");
    fs.writeFileSync(file, "");
    files["scripts/verify/checks.d/" + id + ".sh"] = file;
  }
  const selector = path.join(dir, "functions-test-deps.js");
  fs.writeFileSync(selector, 'const fs = require("node:fs");\nif (process.env.IMPACT_SEEN) fs.writeFileSync(process.env.IMPACT_SEEN, fs.readFileSync(0, "utf8"));\nconsole.log("some\\nfunctions/test/a.test.js");\n');
  files["scripts/verify/functions-test-deps.js"] = selector;
  return files;
}

function lane(t, files) {
  const repo = repoWithLane(files, base(t));
  git(repo, "checkout", "-q", "lane");
  return { repo, base: git(repo, "rev-parse", "dev/build") };
}

test("a views-only range plans a reproducible impact with no emulator or formal row, and IMPACT follows TRACK", (t) => {
  const seen = path.join(os.tmpdir(), "impact-seen-" + process.pid + ".txt");
  const saved = process.env.IMPACT_SEEN;
  process.env.IMPACT_SEEN = seen;
  t.after(() => { fs.rmSync(seen, { force: true }); if (saved === undefined) delete process.env.IMPACT_SEEN; else process.env.IMPACT_SEEN = saved; });
  const { repo, base: at } = lane(t, ["parentodo-ios/Parentodo/Sources/Views/HomeView.swift"]);
  const first = planOf(repo, at, "HEAD", { manifest: true });
  const second = planOf(repo, at, "HEAD", { manifest: true });
  assert.match(first.impact, /^[0-9a-f]{64}$/);
  assert.equal(first.impact, second.impact, "the same base and head gave another sha");
  assert.deepEqual(first.manifest.checks, [...IDS].sort());
  assert.deepEqual(first.manifest.functionsTests, ["functions/test/a.test.js"]);
  assert.deepEqual(first.manifest.quarantine, []);
  assert.match(fs.readFileSync(seen, "utf8"), /parentodo-ios\/Parentodo\/Sources\/Views\/HomeView\.swift/, "the selector saw no changed path");
  assert.deepEqual(first.manifest.rows.filter((row) => /run-functions-emulator-suite|check-formal-model\.js --gate/.test(row)), [], "a design range kept a row it cannot affect");

  const cli = spawnSync("node", ["scripts/verify/merge-gate.js", "--plan", "dev/build"], { cwd: repo, encoding: "utf8" });
  assert.equal(cli.status, 0, cli.stderr);
  const lines = cli.stdout.split("\n");
  assert.equal(lines.indexOf("IMPACT=" + first.impact), lines.findIndex((line) => line.startsWith("TRACK=")) + 1, cli.stdout);
});

test("a functions range keeps the emulator row and selects the functions tests", (t) => {
  const seen = path.join(os.tmpdir(), "impact-seen-fn-" + process.pid + ".txt");
  const saved = process.env.IMPACT_SEEN;
  process.env.IMPACT_SEEN = seen;
  t.after(() => { fs.rmSync(seen, { force: true }); if (saved === undefined) delete process.env.IMPACT_SEEN; else process.env.IMPACT_SEEN = saved; });
  const { repo, base: at } = lane(t, ["functions/src/x.js"]);
  const plan = planOf(repo, at, "HEAD", { manifest: true });
  assert.equal(plan.gate, "full");
  assert.ok(plan.manifest.rows.some((row) => /run-functions-emulator-suite/.test(row)), "the emulator row was dropped for a functions change");
  assert.ok(!plan.manifest.rows.some((row) => /check-formal-model\.js --gate/.test(row)), "the formal row has no input in functions/src/x.js");
  assert.deepEqual(plan.manifest.functionsTests, ["functions/test/a.test.js"]);
  assert.match(fs.readFileSync(seen, "utf8"), /functions\/src\/x\.js/);
});

test("admission (planOf without the manifest flag) builds no impact and runs no selector", (t) => {
  const seen = path.join(os.tmpdir(), "impact-admission-" + process.pid + ".txt");
  const saved = process.env.IMPACT_SEEN;
  process.env.IMPACT_SEEN = seen;
  t.after(() => { fs.rmSync(seen, { force: true }); if (saved === undefined) delete process.env.IMPACT_SEEN; else process.env.IMPACT_SEEN = saved; });
  const { repo, base: at } = lane(t, ["functions/src/x.js"]);
  const plan = planOf(repo, at, "HEAD");
  assert.equal(plan.impact, undefined);
  assert.equal(plan.manifest, undefined);
  assert.equal(fs.existsSync(seen), false, "the admission path ran the functions selector");
});

test("recordStamp writes the manifest under the gate record and the tag carries impact and track", (t) => {
  const { repo, base: at } = lane(t, ["functions/src/x.js"]);
  const plan = planOf(repo, at, "HEAD", { manifest: true });
  const tree = git(repo, "rev-parse", "HEAD^{tree}");
  const ref = recordStamp(repo, "harness", at, plan.manifest);
  assert.equal(ref, "refs/gates/harness/" + tree + "/" + at);
  assert.equal(gateStamp.state(repo, ref), "stamp");
  const tag = git(repo, "cat-file", "tag", git(repo, "rev-parse", ref));
  assert.match(tag, /^track=B$/m);
  assert.match(tag, new RegExp("^impact=" + plan.impact + "$", "m"));
  const file = impact.manifestPath(repo, "harness", tree, at);
  assert.equal(fs.readFileSync(file, "utf8"), impact.canonical(plan.manifest));
  assert.equal(impact.digest(plan.manifest), plan.impact);
  assert.equal(fs.existsSync(file + ".tmp." + process.pid), false);

  const full = recordStamp(repo, "full", at, plan.manifest);
  assert.equal(full, "refs/gates/full/" + tree);
  assert.match(git(repo, "cat-file", "tag", git(repo, "rev-parse", full)), new RegExp("^impact=" + plan.impact + "$", "m"));
});
