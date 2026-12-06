// run-checks.sh and gate-runner.js print the nightly status line (nightly-status.sh) when the last night was red.
const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { execFileSync, spawnSync } = require("node:child_process");
const { sealedEnv } = require("../build/lib/test-env");
const test = require("node:test");

const VERIFY = __dirname;
const LINE = "2026-11-26T03:30:00 FAIL " + "b".repeat(40) + " 9s local-build exit 1 log=/tmp/wired.log";

function latest(t) {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "nightly-wiring-"));
  t.after(() => fs.rmSync(dir, { recursive: true, force: true }));
  fs.writeFileSync(path.join(dir, "latest.txt"), LINE + "\n");
  fs.writeFileSync(path.join(dir, "last-verdict.txt"), LINE + "\n");
  return dir;
}

test("run-checks.sh prints NIGHTLY-RED before it looks for checks", (t) => {
  const repo = fs.realpathSync(fs.mkdtempSync(path.join(os.tmpdir(), "nightly-runchecks-")));
  t.after(() => fs.rmSync(repo, { recursive: true, force: true }));
  fs.mkdirSync(path.join(repo, "scripts", "verify", "lib"), { recursive: true });
  for (const f of ["run-checks.sh", "nightly-status.sh", "lib/run-check.sh"]) fs.copyFileSync(path.join(VERIFY, f), path.join(repo, "scripts", "verify", f));
  execFileSync("git", ["init", "-q", repo]);
  const r = spawnSync("bash", [path.join(repo, "scripts", "verify", "run-checks.sh"), "--all"], {
    cwd: repo, encoding: "utf8", env: sealedEnv({ PARENTODO_NIGHTLY_LATEST_DIR: latest(t) }),
  });
  assert.notEqual(r.status, 0, "no checks.d, so the run refuses");
  assert.match(r.stderr, /NIGHTLY-RED: .*log=\/tmp\/wired\.log/);
  assert.equal(r.stderr.match(/NIGHTLY-RED/g).length, 1);
});

test("gate-runner.js prints NIGHTLY-RED at the start of a gate", (t) => {
  const cwd = fs.mkdtempSync(path.join(os.tmpdir(), "nightly-gate-"));
  t.after(() => fs.rmSync(cwd, { recursive: true, force: true }));
  const r = spawnSync("node", [path.join(VERIFY, "gate-runner.js"), "--base", "no-such-branch"], {
    cwd, encoding: "utf8", env: sealedEnv({ PARENTODO_NIGHTLY_LATEST_DIR: latest(t) }),
  });
  assert.notEqual(r.status, 0);
  assert.match(r.stderr, /NIGHTLY-RED: .*log=\/tmp\/wired\.log/);
});
