"use strict";
const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const test = require("node:test");

const script = path.join(__dirname, "../../parentodo-ios/ci_scripts/ci_pre_xcodebuild.sh");

// Fixture checkout + stub tools that log every call, so no real node test or npm install runs.
function fixture(t, { runner, runnerExit = 0, nodeExit = 0 } = {}) {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), "ci-pre-"));
  t.after(() => fs.rmSync(root, { recursive: true, force: true }));
  const repo = path.join(root, "repo");
  const bin = path.join(root, "bin");
  const log = path.join(root, "calls.log");
  fs.mkdirSync(path.join(repo, "scripts/verify"), { recursive: true });
  fs.mkdirSync(path.join(repo, "parentodo-ios/scripts"), { recursive: true });
  fs.mkdirSync(path.join(repo, "functions"), { recursive: true });
  fs.mkdirSync(bin);
  fs.writeFileSync(path.join(repo, "scripts/verify/a.test.js"), "");
  if (runner) fs.writeFileSync(path.join(repo, "scripts/verify/run-checks.sh"), `echo "run-checks $*" >> "${log}"\nexit ${runnerExit}\n`);
  const stub = (name, body) => fs.writeFileSync(path.join(bin, name), `#!/bin/sh\n${body}\n`, { mode: 0o755 });
  stub("node", `echo "node $*" >> "${log}"; exit ${nodeExit}`);
  stub("npm", `echo "npm $*" >> "${log}"`);
  stub("git", "exit 0");
  stub("brew", `echo "brew $*" >> "${log}"`);
  const run = () =>
    spawnSync("sh", [script], { encoding: "utf8", env: { PATH: `${bin}:/usr/bin:/bin`, CI_PRIMARY_REPOSITORY_PATH: repo } });
  const calls = () => (fs.existsSync(log) ? fs.readFileSync(log, "utf8") : "");
  return { run, calls };
}

test("runs the repo checks, every script test and the functions tests", (t) => {
  const f = fixture(t, { runner: true });
  const r = f.run();
  assert.equal(r.status, 0, r.stdout + r.stderr);
  const calls = f.calls();
  assert.match(calls, /run-checks --all/);
  assert.match(calls, /node --test scripts\/verify\/a\.test\.js/);
  assert.match(calls, /npm ci/);
  assert.match(calls, /npm test/);
});

test("a failing repo check fails the build before any test runs", (t) => {
  const f = fixture(t, { runner: true, runnerExit: 1 });
  const r = f.run();
  assert.notEqual(r.status, 0);
  assert.doesNotMatch(f.calls(), /node --test/);
});

test("a failing script test fails the build", (t) => {
  const f = fixture(t, { runner: true, nodeExit: 1 });
  assert.notEqual(f.run().status, 0);
});

test("a missing runner fails the build with a plain message and runs no tests", (t) => {
  const f = fixture(t, { runner: false });
  const r = f.run();
  assert.equal(r.status, 1, r.stdout + r.stderr);
  assert.match(r.stdout, /FAIL: scripts\/verify\/run-checks\.sh is missing.*Fix: restore/);
  assert.doesNotMatch(r.stdout, /SKIPPED/);
  assert.doesNotMatch(f.calls(), /node --test|npm/);
});

test("without CI_PRIMARY_REPOSITORY_PATH it refuses", () => {
  const r = spawnSync("sh", [script], { encoding: "utf8", env: { PATH: "/usr/bin:/bin" } });
  assert.notEqual(r.status, 0);
  assert.match(r.stderr, /CI_PRIMARY_REPOSITORY_PATH/);
});
