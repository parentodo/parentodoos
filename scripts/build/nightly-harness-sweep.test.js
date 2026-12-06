// nightly-harness-sweep.sh on a made-up repository whose committed run-checks.sh and preflight-doctor.sh are fakes: it tests
// one commit in a fresh detached worktree, runs both commands there whatever the first one does, and removes the worktree.
const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { execFileSync, spawnSync } = require("node:child_process");
const test = require("node:test");
const { sealedEnv } = require("./lib/test-env");

function makeRepo(t) {
  const root = fs.realpathSync(fs.mkdtempSync(path.join(os.tmpdir(), "nightly-sweep-")));
  t.after(() => fs.rmSync(root, { recursive: true, force: true }));
  const repo = path.join(root, "repo");
  const git = (...args) => execFileSync("git", ["-C", repo, "-c", "user.name=t", "-c", "user.email=t@example.invalid", ...args], { encoding: "utf8" }).trim();
  const put = (file, body, mode = 0o644) => {
    fs.mkdirSync(path.dirname(path.join(repo, file)), { recursive: true });
    fs.writeFileSync(path.join(repo, file), body, { mode });
  };
  for (const file of ["scripts/build/nightly-harness-sweep.sh", "scripts/build/build-paths.sh"]) put(file, fs.readFileSync(path.join(__dirname, "..", "..", file), "utf8"), 0o755);
  const fake = (name, rcVar) => [
    "#!/bin/bash",
    `echo "${name} cwd=$PWD head=$(git rev-parse HEAD) args=$* nocache=\${PARENTODO_GATE_NO_CACHE:-} harness=\${PARENTODO_HARNESS_GATE:-}" >> "$SWEEP_LOG"`,
    `echo "${name} output line"`,
    `[ -z "\${MAKE_SNAPSHOT:-}" ] || git worktree add -q --detach "$(git rev-parse --absolute-git-dir)/parentodo-check-snapshot" HEAD`,
    `exit "\${${rcVar}:-0}"`, "",
  ].join("\n");
  put("scripts/verify/run-checks.sh", fake("run-checks", "RUN_CHECKS_RC"), 0o755);
  put("scripts/verify/preflight-doctor.sh", fake("preflight", "PREFLIGHT_RC"), 0o755);
  execFileSync("git", ["init", "-q", "-b", "dev/build", repo]);
  git("add", "-A");
  git("commit", "-q", "-m", "first");
  const sha = git("rev-parse", "HEAD");
  const worktree = path.join(root, "worktrees", "nightly-harness-sweep");
  const sweepLog = path.join(root, "sweep.log");
  const run = (environment = {}) => spawnSync("bash", [path.join(repo, "scripts", "build", "nightly-harness-sweep.sh")], {
    encoding: "utf8",
    env: sealedEnv({ PARENTODO_NIGHTLY_SWEEP_WORKTREE: worktree, SWEEP_LOG: sweepLog, ...environment }),
  });
  const calls = () => (fs.existsSync(sweepLog) ? fs.readFileSync(sweepLog, "utf8").trim().split("\n") : []);
  return { root, repo, git, sha, worktree, run, calls };
}

test("both commands pass: exit 0, each ran in the worktree on the branch head with its switch, and a summary line per command", (t) => {
  const r = makeRepo(t);
  const out = r.run();
  assert.equal(out.status, 0, out.stdout + out.stderr);
  assert.deepEqual(r.calls(), [
    `run-checks cwd=${r.worktree} head=${r.sha} args=--all nocache=1 harness=`,
    `preflight cwd=${r.worktree} head=${r.sha} args=--script-tests nocache= harness=1`,
  ]);
  assert.match(out.stdout, /run-checks\.sh --all: PASS \(exit 0, \d+s\)/);
  assert.match(out.stdout, /preflight-doctor\.sh --script-tests: PASS \(exit 0, \d+s\)/);
  assert.match(out.stdout, /run-checks output line/);
});

test("run-checks red: preflight still runs, the summary names the red one, exit 1", (t) => {
  const r = makeRepo(t);
  const out = r.run({ RUN_CHECKS_RC: "1" });
  assert.equal(out.status, 1);
  assert.equal(r.calls().length, 2);
  assert.match(out.stdout, /run-checks\.sh --all: FAIL \(exit 1, \d+s\)/);
  assert.match(out.stdout, /preflight-doctor\.sh --script-tests: PASS/);
});

test("preflight exit 1 (fixes applied) passes; exit 2 and 3 fail", (t) => {
  const r = makeRepo(t);
  const one = r.run({ PREFLIGHT_RC: "1" });
  assert.equal(one.status, 0, one.stdout);
  assert.match(one.stdout, /preflight-doctor\.sh --script-tests: PASS \(exit 1,/);
  for (const rc of ["2", "3"]) {
    const bad = r.run({ PREFLIGHT_RC: rc });
    assert.equal(bad.status, 1, "preflight exit " + rc);
    assert.match(bad.stdout, new RegExp(`preflight-doctor\\.sh --script-tests: FAIL \\(exit ${rc},`));
  }
});

test("the worktree is gone afterwards, green or red, and git no longer lists it", (t) => {
  const r = makeRepo(t);
  for (const environment of [{}, { RUN_CHECKS_RC: "1" }]) {
    r.run(environment);
    assert.ok(!fs.existsSync(r.worktree));
    assert.equal(r.git("worktree", "list", "--porcelain").split("\n").filter((l) => l.startsWith("worktree ")).length, 1);
  }
});

test("the check snapshot worktree run-checks.sh keeps in the sweep worktree's git dir is removed with it, so git keeps no stale entry", (t) => {
  const r = makeRepo(t);
  const out = r.run({ MAKE_SNAPSHOT: "1" });
  assert.equal(out.status, 0, out.stdout + out.stderr);
  assert.equal(r.git("worktree", "list", "--porcelain").split("\n").filter((l) => l.startsWith("worktree ")).length, 1);
  assert.equal(r.git("worktree", "prune", "--dry-run", "-v"), "");
});

test("a PARENTODO_NIGHTLY_BRANCH that is a sha tests that commit, not the branch head", (t) => {
  const r = makeRepo(t);
  r.git("commit", "-q", "--allow-empty", "-m", "second");
  const out = r.run({ PARENTODO_NIGHTLY_BRANCH: r.sha });
  assert.equal(out.status, 0, out.stdout);
  assert.ok(r.calls().every((l) => l.includes(`head=${r.sha}`)));
});

test("a leftover detached worktree of this repository is replaced by a fresh one", (t) => {
  const r = makeRepo(t);
  r.git("worktree", "add", "--detach", r.worktree, "HEAD");
  fs.writeFileSync(path.join(r.worktree, "stale.txt"), "left over\n");
  r.git("commit", "-q", "--allow-empty", "-m", "second");
  const head = r.git("rev-parse", "HEAD");
  const out = r.run();
  assert.equal(out.status, 0, out.stdout);
  assert.ok(r.calls()[0].includes(`head=${head}`));
  assert.ok(!fs.existsSync(r.worktree));
});

test("a path that is not a worktree of this repository is refused and left alone", (t) => {
  const r = makeRepo(t);
  fs.mkdirSync(r.worktree, { recursive: true });
  fs.writeFileSync(path.join(r.worktree, "precious.txt"), "mine\n");
  const out = r.run();
  assert.equal(out.status, 2);
  assert.match(out.stdout + out.stderr, /is not a detached worktree of this repository; nothing was changed/);
  assert.equal(fs.readFileSync(path.join(r.worktree, "precious.txt"), "utf8"), "mine\n");
  assert.deepEqual(r.calls(), []);
});

test("a lane's worktree on a branch is refused and left alone", (t) => {
  const r = makeRepo(t);
  r.git("worktree", "add", "-b", "lane", r.worktree);
  const out = r.run();
  assert.equal(out.status, 2);
  assert.match(out.stdout + out.stderr, /is not a detached worktree of this repository; nothing was changed/);
  assert.ok(fs.existsSync(r.worktree));
  assert.deepEqual(r.calls(), []);
});

test("a branch that does not exist gives exit 2 and runs nothing", (t) => {
  const r = makeRepo(t);
  const out = r.run({ PARENTODO_NIGHTLY_BRANCH: "no/such" });
  assert.equal(out.status, 2);
  assert.match(out.stdout + out.stderr, /no commit no\/such in /);
  assert.deepEqual(r.calls(), []);
});

test("a worktree path that is gone from disk but still registered in git does not stop the run", (t) => {
  const r = makeRepo(t);
  r.git("worktree", "add", "--detach", r.worktree, "HEAD");
  fs.rmSync(r.worktree, { recursive: true });
  const out = r.run();
  assert.equal(out.status, 0, out.stdout + out.stderr);
  assert.equal(r.calls().length, 2);
  assert.ok(!fs.existsSync(r.worktree));
});
