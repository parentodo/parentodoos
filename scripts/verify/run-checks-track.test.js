"use strict";
// run-checks.sh --track: the per-check track line selects one track plus the shared checks. Kept apart from
// run-checks.test.js so each file stays inside the scripts-js budget.
const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const test = require("node:test");

const env = { ...process.env, GIT_CONFIG_GLOBAL: "/dev/null", GIT_CONFIG_NOSYSTEM: "1", GIT_AUTHOR_NAME: "Test", GIT_AUTHOR_EMAIL: "test@example.test", GIT_COMMITTER_NAME: "Test", GIT_COMMITTER_EMAIL: "test@example.test", PARENTODO_CHECK_JOBS: "1" };
for (const name of ["GIT_DIR", "GIT_INDEX_FILE", "GIT_WORK_TREE", "GIT_PREFIX", "PARENTODO_CHECK_ROOT"]) delete env[name];

// A git repo with a copy of the runner, a checks.d of its own, and the checks given. A check reports through $RAN.
function sandbox(t, checks) {
  const root = fs.realpathSync(fs.mkdtempSync(path.join(os.tmpdir(), "parentodo-track-")));
  t.after(() => fs.rmSync(root, { recursive: true, force: true }));
  const repo = path.join(root, "repo");
  const ran = path.join(root, "ran.txt");
  const verify = path.join(repo, "scripts", "verify");
  fs.mkdirSync(path.join(verify, "checks.d"), { recursive: true });
  fs.mkdirSync(path.join(verify, "lib"), { recursive: true });
  for (const file of ["run-checks.sh", "lib/run-check.sh", "lib/changed-paths.js", "lib/tree-bytes.js", "lib/track-select.sh"]) fs.copyFileSync(path.join(__dirname, file), path.join(verify, file));
  fs.writeFileSync(path.join(verify, "checks.d", "README"), "contract\n");
  fs.writeFileSync(path.join(repo, "data.txt"), "clean\n");
  for (const [name, { body, mode = 0o755 }] of Object.entries(checks)) fs.writeFileSync(path.join(verify, "checks.d", name), "#!/usr/bin/env bash\n" + body + "\n", { mode });
  const git = (...args) => assert.equal(spawnSync("git", args, { cwd: repo, encoding: "utf8", env }).status, 0, args.join(" "));
  git("init", "-q", "-b", "lane");
  git("add", "-A");
  git("commit", "-q", "-m", "chore: seed");
  const run = (...args) => spawnSync("bash", [path.join(verify, "run-checks.sh"), ...args], { cwd: repo, encoding: "utf8", env: { ...env, RAN: ran } });
  const lines = () => (fs.existsSync(ran) ? fs.readFileSync(ran, "utf8").trim().split("\n") : []);
  return { repo, run, lines };
}

const tracked = (name, track, body = 'echo "' + name + '" >> "$RAN"') => "# run-checks: track " + track + "\n" + body;

test("--track runs the checks of that track and both, and composes with --only", (t) => {
  const { run, lines } = sandbox(t, {
    "10-app.sh": { body: tracked("app", "A") },
    "20-harness.sh": { body: tracked("harness", "B") },
    "30-shared.sh": { body: tracked("shared", "both") },
  });
  const a = run("--all", "--track", "A");
  assert.equal(a.status, 0, a.stderr);
  assert.match(a.stdout, /run-checks: 2 checks passed/);
  assert.deepEqual(lines(), ["app", "shared"]);
  const b = run("--all", "--track", "B");
  assert.equal(b.status, 0, b.stderr);
  assert.deepEqual(lines().slice(2), ["harness", "shared"]);
  const only = run("--all", "--track", "A", "--only", "10-app");
  assert.equal(only.status, 0, only.stderr);
  assert.deepEqual(lines().slice(4), ["app"]);
});

test("--track fails closed when a check has no single valid track line", (t) => {
  const cases = {
    missing: "exit 0",
    invalid: "# run-checks: track C\nexit 0",
    duplicate: "# run-checks: track A\n# run-checks: track B\nexit 0",
    late: "exit 0\n\n\n\n\n\n\n\n\n\n# run-checks: track A",
  };
  for (const [name, body] of Object.entries(cases)) {
    const { run } = sandbox(t, { "10-check.sh": { body }, "20-ok.sh": { body: tracked("ok", "both") } });
    const result = run("--all", "--track", "A");
    assert.equal(result.status, 1, name);
    assert.match(result.stderr, /RUN-CHECKS: 10-check\.sh has no single valid "# run-checks: track <A\|B\|both>" line.*Fix: /, name);
  }
});

test("--track with no matching check refuses, and is refused with --commit-msg", (t) => {
  const none = sandbox(t, { "10-b.sh": { body: tracked("b", "B") } });
  const result = none.run("--all", "--track", "A");
  assert.equal(result.status, 1);
  assert.match(result.stderr, /RUN-CHECKS: no check ran/);
  const message = sandbox(t, { "80-msg.sh": { body: "# run-checks: commit-msg\n# run-checks: track both\nexit 0" } });
  fs.writeFileSync(path.join(message.repo, "msg.txt"), "feat: a\n");
  assert.equal(message.run("--commit-msg", "msg.txt", "--track", "A").status, 2);
});

test("without --track a check needs no track line", (t) => {
  const { run, lines } = sandbox(t, { "10-plain.sh": { body: "exit 0" } });
  const result = run("--all");
  assert.equal(result.status, 0, result.stderr);
  assert.match(result.stdout, /run-checks: 1 checks passed/);
  assert.deepEqual(lines(), []);
});

test("--all --track A leaves a tree check of track B out of the delegated HEAD run and the summary", (t) => {
  const { run, lines } = sandbox(t, {
    "10-app.sh": { body: '# run-checks: track A\n# run-checks: tree\necho app >> "$RAN"' },
    "20-harness.sh": { body: '# run-checks: track B\n# run-checks: tree\necho harness >> "$RAN"' },
  });
  const result = run("--all", "--track", "A");
  assert.equal(result.status, 0, result.stderr);
  assert.deepEqual(lines(), ["app"], "a B tree check ran under --track A");
  assert.match(result.stdout, /run-checks: 1 checks passed/);
});
