"use strict";
// The base supervisor: the base commit's own classifier and pin tests run against the head tree, and TRACK-SELF refuses
// a head that names a cheaper track than its base. A harness stamp is range-bound, track B, and carries the manifest.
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
const ENV = sealedEnv({ GIT_CONFIG_GLOBAL: "/dev/null", GIT_CONFIG_NOSYSTEM: "1", GIT_AUTHOR_NAME: "t", GIT_AUTHOR_EMAIL: "t@example.test", GIT_COMMITTER_NAME: "t", GIT_COMMITTER_EMAIL: "t@example.test" });
for (const name of ["GIT_DIR", "GIT_INDEX_FILE", "GIT_WORK_TREE", "GIT_PREFIX", "MERGE_GATE"]) delete ENV[name];

const PLAN = (track) => 'console.log("TIER=T3\\nTOKENS=scripts\\n' + (track ? "TRACK=" + track + "\\n" : "") + 'REASON=a script\\nGATE=full\\nACCEPTS=full,calendar\\nRECEIPT=independent\\nSTEP=scripts/verify/run-checks.sh --all");\n';
const PIN = (name) => 'const fs = require("node:fs"); const path = require("node:path"); const test = require("node:test");\ntest("pin", () => { if (!fs.existsSync(path.join(process.cwd(), "' + name + '"))) throw new Error("missing ' + name + '"); });\n';
const SELECTOR = 'console.log("some\\nfunctions/test/a.test.js");\n';

function fixture(t, options = {}) {
  const { baseTrack = "B", headTrack = "B", baseHasTool = true, pinned = true, headPinFails = false, missingPin = null } = options;
  const dir = fs.realpathSync(fs.mkdtempSync(path.join(os.tmpdir(), "two-track-")));
  t.after(() => fs.rmSync(dir, { recursive: true, force: true }));
  const git = (...args) => {
    const result = spawnSync("git", args, { cwd: dir, env: ENV, encoding: "utf8" });
    assert.equal(result.status, 0, "git " + args.join(" ") + ": " + result.stderr);
    return result.stdout.trim();
  };
  git("init", "-q", "-b", "dev/build");
  for (const rel of tool.FROZEN_RUNNERS) {
    if (rel === "scripts/verify/risk-tier.js" && !baseHasTool) continue;
    if (rel === missingPin) continue;
    fs.mkdirSync(path.dirname(path.join(dir, rel)), { recursive: true });
    fs.writeFileSync(path.join(dir, rel), "// stub\n");
  }
  for (const rel of tool.BASE_PINS) {
    if (rel === missingPin) continue;
    fs.mkdirSync(path.dirname(path.join(dir, rel)), { recursive: true });
    fs.writeFileSync(path.join(dir, rel), PIN("pinned.txt"));
  }
  if (baseHasTool) fs.writeFileSync(path.join(dir, "scripts/verify/risk-tier.js"), PLAN(baseTrack));
  fs.mkdirSync(path.join(dir, "scripts/verify/checks.d"), { recursive: true });
  fs.writeFileSync(path.join(dir, "scripts/verify/checks.d/10-swiftlint.sh"), "");
  fs.writeFileSync(path.join(dir, "scripts/verify/checks.d/50-functions-tests.sh"), "");
  fs.writeFileSync(path.join(dir, "scripts/verify/functions-test-deps.js"), SELECTOR);
  fs.writeFileSync(path.join(dir, "pinned.txt"), "pinned\n");
  git("add", "-A");
  git("commit", "-q", "-m", "base");
  const base = git("rev-parse", "HEAD");
  fs.writeFileSync(path.join(dir, "scripts/verify/risk-tier.js"), PLAN(headTrack));
  if (pinned) fs.writeFileSync(path.join(dir, "pinned.txt"), "pinned again\n");
  else fs.rmSync(path.join(dir, "pinned.txt"));
  if (headPinFails) fs.writeFileSync(path.join(dir, "scripts/verify/track.test.js"), 'require("node:test")("fails", () => { throw new Error("head edit"); });\n');
  git("add", "-A");
  git("commit", "-q", "-m", "head");
  const head = git("rev-parse", "HEAD");
  return { dir, git, base, head };
}

const run = (dir, ...args) => spawnSync(process.execPath, [TOOL, ...args], { cwd: dir, env: ENV, encoding: "utf8" });

test("FROZEN_RUNNERS and BASE_PINS are the exact frozen sets", () => {
  assert.deepEqual(tool.FROZEN_RUNNERS, [
    "scripts/verify/risk-tier.js", "scripts/verify/merge-gate.js", "scripts/verify/diff-risk.js", "scripts/verify/gate-runner.js",
    "scripts/verify/run-merge-gate.sh", "scripts/verify/land-ff.sh", "scripts/verify/lib/changed-paths.js", "scripts/verify/lib/gate-stamp.js",
    "scripts/verify/check-stamps.js", "scripts/build/git-hooks/pre-commit", "scripts/build/git-hooks/commit-msg", "scripts/build/git-hooks/pre-merge-commit",
    "scripts/build/git-hooks/pre-push", "scripts/build/git-hooks/post-merge", "scripts/build/git-hooks/branch-policy.sh", "scripts/build/push-std.sh",
    "scripts/verify/two-track-gate.js",
  ]);
  assert.deepEqual(tool.BASE_PINS, [
    "scripts/verify/risk-tier.test.js", "scripts/verify/risk-tier-differential.test.js", "scripts/verify/track.test.js",
    "scripts/verify/track-split.test.js", "scripts/verify/lib/changed-paths.test.js",
  ]);
  for (const rel of tool.FROZEN_RUNNERS) assert.ok(fs.existsSync(path.join(REPO, rel)), rel + " exists in this tree");
});

test("--plan passes base B with head B and refuses base B with head A", (t) => {
  const good = fixture(t);
  const pass = run(good.dir, "--plan", good.base, good.head);
  assert.equal(pass.status, 0, pass.stderr);
  assert.match(pass.stdout, /^BASE_TRACK=B\nHEAD_TRACK=B\nTRACK_SELF=pass$/m);

  const bad = fixture(t, { headTrack: "A" });
  const fail = run(bad.dir, "--plan", bad.base, bad.head);
  assert.equal(fail.status, 1);
  assert.match(fail.stdout, /^BASE_TRACK=B\nHEAD_TRACK=A\nTRACK_SELF=fail$/m);
  assert.match(fail.stderr, /^TRACK-SELF: .+ at two-track-gate\.js:1\. Fix: /m);
});

test("--plan refuses a base tool without TRACK, and a base without the tool, closed", (t) => {
  const noTrack = fixture(t, { baseTrack: null });
  const missing = run(noTrack.dir, "--plan", noTrack.base, noTrack.head);
  assert.equal(missing.status, 1);
  assert.match(missing.stderr, /the base tool names no track/);

  const noTool = fixture(t, { baseHasTool: false });
  const absent = run(noTool.dir, "--plan", noTool.base, noTool.head);
  assert.equal(absent.status, 1);
  assert.match(absent.stderr, /scripts\/verify\/risk-tier\.js/);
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
  assert.deepEqual(record.pins, [...tool.BASE_PINS].sort());
  assert.match(lines[1], /^IMPACT=[0-9a-f]{64}$/);
  assert.equal(record.tree, both.git("rev-parse", "HEAD^{tree}"));
  assert.deepEqual(both.git("for-each-ref", "refs/gates"), "");
  assert.equal(fs.existsSync(path.join(both.dir, ".git", "parentodo-gate-manifests")), false);
});

test("--stamp writes the range-bound harness ref with track B and the impact, and an A tag reads foreign", (t) => {
  const good = fixture(t);
  const stamped = run(good.dir, "--stamp", good.base);
  assert.equal(stamped.status, 0, stamped.stderr);
  const tree = good.git("rev-parse", "HEAD^{tree}");
  const ref = "refs/gates/harness/" + tree + "/" + good.base;
  assert.match(stamped.stdout, new RegExp("^" + ref.replace(/[/.]/g, "\\$&") + "$", "m"));
  assert.equal(gateStamp.state(good.dir, ref), "stamp");
  const body = good.git("cat-file", "tag", good.git("rev-parse", ref));
  assert.match(body, /^track=B$/m);
  const sha = /^impact=([0-9a-f]{64})$/m.exec(body)[1];
  const file = impact.manifestPath(good.dir, "harness", tree, good.base);
  assert.ok(fs.existsSync(file), "the manifest file is missing");
  assert.equal(impact.digest(JSON.parse(fs.readFileSync(file, "utf8"))), sha);
  assert.match(stamped.stdout, new RegExp("^IMPACT=" + sha + "$", "m"));
  assert.ok(gateStamp.write(good.dir, "refs/gates/harness/" + tree + "/" + "a".repeat(40), "HEAD", { track: "A" }));
  assert.equal(gateStamp.state(good.dir, "refs/gates/harness/" + tree + "/" + "a".repeat(40)), "foreign");
});

test("--stamp refuses a base that is not an ancestor, and a failing check writes nothing", (t) => {
  const apart = fixture(t);
  apart.git("checkout", "-q", "-b", "side", apart.base);
  fs.writeFileSync(path.join(apart.dir, "side.txt"), "side\n");
  apart.git("add", "side.txt");
  apart.git("commit", "-q", "-m", "side");
  const side = apart.git("rev-parse", "HEAD");
  apart.git("checkout", "-q", "dev/build");
  const refused = run(apart.dir, "--stamp", side);
  assert.equal(refused.status, 1);
  assert.match(refused.stderr, /not an ancestor of HEAD/);

  const red = fixture(t, { headTrack: "A" });
  const failed = run(red.dir, "--stamp", red.base);
  assert.equal(failed.status, 1);
  assert.deepEqual(red.git("for-each-ref", "refs/gates"), "");
});
