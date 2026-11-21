const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const test = require("node:test");

// A copy of the runner beside a checks.d of its own: the runner finds its checks next to itself.
function sandbox(t, checks) {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), "parentodo-run-checks-"));
  t.after(() => fs.rmSync(root, { recursive: true, force: true }));
  const verify = path.join(root, "scripts", "verify");
  fs.mkdirSync(path.join(verify, "checks.d"), { recursive: true });
  fs.copyFileSync(path.join(__dirname, "run-checks.sh"), path.join(verify, "run-checks.sh"));
  fs.writeFileSync(path.join(verify, "checks.d", "README"), "contract\n");
  for (const [name, { body, mode = 0o755 }] of Object.entries(checks)) {
    fs.writeFileSync(path.join(verify, "checks.d", name), `#!/usr/bin/env bash\n${body}\n`, { mode });
  }
  return (...args) => spawnSync("bash", [path.join(verify, "run-checks.sh"), ...args], { cwd: root, encoding: "utf8" });
}

test("every check runs with the mode, and the count of checks is printed", (t) => {
  const run = sandbox(t, {
    "10-first.sh": { body: 'echo "first $1" >> "$(dirname "$0")/../ran.txt"' },
    "20-second.sh": { body: 'echo "second $1" >> "$(dirname "$0")/../ran.txt"' },
  });
  const result = run("--staged");
  assert.equal(result.status, 0, result.stderr);
  assert.match(result.stdout, /run-checks: 2 checks passed \(--staged\)/);
  const all = run("--all");
  assert.equal(all.status, 0, all.stderr);
});

test("a violation blocks, shows the check's message, and later checks still run", (t) => {
  const run = sandbox(t, {
    "10-bad.sh": { body: 'echo "DEMO: wrong thing at a/b.txt:3. Fix: do the right thing."; exit 1' },
    "20-also-bad.sh": { body: 'echo "DEMO2: second at c.txt:1. Fix: x."; exit 1' },
    "30-good.sh": { body: "exit 0" },
  });
  const result = run("--all");
  assert.equal(result.status, 1);
  assert.match(result.stderr, /DEMO: wrong thing at a\/b\.txt:3\. Fix: do the right thing\./);
  assert.match(result.stderr, /DEMO2: second/);
  assert.match(result.stderr, /FAILED 10-bad\.sh 20-also-bad\.sh \(3 checks ran, --all\)/);
});

test("a passing check stays quiet", (t) => {
  const run = sandbox(t, { "10-chatty.sh": { body: 'echo "all good here"' } });
  const result = run("--all");
  assert.equal(result.status, 0);
  assert.doesNotMatch(result.stdout + result.stderr, /all good here/);
});

test("zero checks is a failure, not a green run", (t) => {
  const run = sandbox(t, {});
  const result = run("--all");
  assert.equal(result.status, 1);
  assert.match(result.stderr, /RUN-CHECKS: no check ran/);
});

test("a check without the executable bit fails the run", (t) => {
  const run = sandbox(t, { "10-noexec.sh": { body: "exit 0", mode: 0o644 } });
  const result = run("--staged");
  assert.equal(result.status, 1);
  assert.match(result.stderr, /10-noexec\.sh is not executable.*Fix: chmod \+x scripts\/verify\/checks\.d\/10-noexec\.sh/);
});

test("a misnamed check fails the run instead of being skipped", (t) => {
  const run = sandbox(t, { "10-ok.sh": { body: "exit 0" }, "helper.sh": { body: "exit 0" } });
  const result = run("--all");
  assert.equal(result.status, 1);
  assert.match(result.stderr, /helper\.sh is not named <NN>-<name>\.sh/);
});

test("a check that crashes (exit other than 0 or 1) fails the run and is named as broken", (t) => {
  const run = sandbox(t, { "10-crash.sh": { body: "exit 2" } });
  const result = run("--all");
  assert.equal(result.status, 1);
  assert.match(result.stderr, /10-crash\.sh ended with exit 2, which is a broken check/);
});

test("a missing or unknown mode is a usage error", (t) => {
  const run = sandbox(t, { "10-ok.sh": { body: "exit 0" } });
  assert.equal(run().status, 2);
  assert.equal(run("--everything").status, 2);
  assert.equal(run("--all", "--staged").status, 2);
});

test("every check in the real checks.d is executable in git and named <NN>-<name>.sh", () => {
  const root = path.join(__dirname, "..", "..");
  const listed = spawnSync("git", ["ls-files", "-s", "scripts/verify/checks.d"], { cwd: root, encoding: "utf8" });
  assert.equal(listed.status, 0, listed.stderr);
  const entries = listed.stdout.trim().split("\n").map((line) => ({ mode: line.split(" ")[0], name: path.basename(line.split("\t")[1]) }));
  const checks = entries.filter((entry) => entry.name.endsWith(".sh"));
  assert.ok(checks.length > 0, "checks.d holds no check");
  for (const { mode, name } of checks) {
    assert.match(name, /^[0-9][0-9]-[a-z0-9-]+\.sh$/);
    assert.equal(mode, "100755", `${name} is committed without the executable bit`);
  }
});
