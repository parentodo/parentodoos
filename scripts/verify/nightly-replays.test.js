// nightly-replays.sh on a made-up repository with a stub buildslot: it creates or moves its own worktree to the head
// of dev/build, runs local-build there with the replay cache off, and writes one result line.
const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { sealedEnv } = require("../build/lib/test-env");
const { execFileSync, spawnSync } = require("node:child_process");
const test = require("node:test");

const PLIST = "parentodo-ios/Parentodo/Resources/GoogleService-Info.plist";
const SUMMARY = "[local-build] 03:20:00 Replay runs passed: 3 run, 0 not run (recorded pass)";

function makeRepo(t) {
  const root = fs.realpathSync(fs.mkdtempSync(path.join(os.tmpdir(), "parentodo-nightly-")));
  t.after(() => fs.rmSync(root, { recursive: true, force: true }));
  const repo = path.join(root, "repo");
  const git = (...args) => execFileSync("git", ["-C", repo, ...args], { encoding: "utf8" }).trim();
  for (const file of ["scripts/verify/nightly-replays.sh", "scripts/build/build-paths.sh"]) {
    fs.mkdirSync(path.dirname(path.join(repo, file)), { recursive: true });
    fs.copyFileSync(path.join(__dirname, "..", "..", file), path.join(repo, file));
  }
  fs.writeFileSync(path.join(repo, ".gitignore"), "GoogleService-Info.plist\n");
  execFileSync("git", ["init", "-q", "-b", "dev/build", repo]);
  git("add", "-A");
  git("-c", "user.name=t", "-c", "user.email=t@example.invalid", "commit", "-q", "-m", "first");
  fs.mkdirSync(path.dirname(path.join(repo, PLIST)), { recursive: true });
  fs.writeFileSync(path.join(repo, PLIST), "primary plist\n");
  const bin = path.join(root, "bin");
  fs.mkdirSync(bin);
  // Logs where it ran, with what, and prints BUILDSLOT_PRINTS as the build's output.
  fs.writeFileSync(path.join(bin, "buildslot"), [
    "#!/bin/bash",
    'echo "cwd=$PWD head=$(git rev-parse HEAD) args=$* tier=${PARENTODO_REPLAY_TIER:-} nocache=${PARENTODO_REPLAY_NO_CACHE:-} only=${PARENTODO_REPLAY_ONLY:-}" >> "$BUILDSLOT_LOG"',
    'printf "%s\\n" "$BUILDSLOT_PRINTS"',
    'exit "${BUILDSLOT_RC:-0}"',
    "",
  ].join("\n"), { mode: 0o755 });
  // Stands in for bash -c <oracle command>: logs where it ran and what, and fails a command that holds ORACLE_FAILS.
  fs.writeFileSync(path.join(bin, "oracle"), [
    "#!/bin/bash",
    'echo "cwd=$PWD head=$(git rev-parse HEAD) cmd=$2" >> "$ORACLE_LOG"',
    'if [ -n "${ORACLE_FAILS:-}" ] && [[ "$2" == *"$ORACLE_FAILS"* ]]; then exit 1; fi',
    "",
  ].join("\n"), { mode: 0o755 });
  fs.writeFileSync(path.join(bin, "df"), '#!/bin/bash\necho "Filesystem 1024-blocks Used Available Capacity Mounted on"\necho "/dev/disk1 500000000 1 ${DF_FREE_KB:-90000000} 1% /"\n', { mode: 0o755 });
  const out = path.join(root, "out");
  const worktree = path.join(root, "worktrees", "nightly-replays");
  const buildslotLog = path.join(root, "buildslot.log");
  const oracleLog = path.join(root, "oracle.log");
  const run = (environment = {}) => spawnSync("bash", [path.join(repo, "scripts", "verify", "nightly-replays.sh")], {
    encoding: "utf8",
    env: sealedEnv({
      PATH: bin + path.delimiter + process.env.PATH, PARENTODO_NIGHTLY_WORKTREE: worktree, PARENTODO_NIGHTLY_DIR: out,
      PARENTODO_NIGHTLY_BUILDSLOT: path.join(bin, "buildslot"), PARENTODO_NIGHTLY_BRANCH: "dev/build",
      BUILDSLOT_LOG: buildslotLog, BUILDSLOT_PRINTS: SUMMARY, PARENTODO_NIGHTLY_ORACLE_CMD: path.join(bin, "oracle"), ORACLE_LOG: oracleLog,
      ...environment,
    }),
  });
  const commit = (message) => {
    fs.writeFileSync(path.join(repo, "change.txt"), message + "\n");
    git("add", "change.txt");
    git("-c", "user.name=t", "-c", "user.email=t@example.invalid", "commit", "-q", "-m", message);
    return git("rev-parse", "HEAD");
  };
  const calls = () => (fs.existsSync(buildslotLog) ? fs.readFileSync(buildslotLog, "utf8").trim().split("\n") : []);
  const oracleCalls = () => (fs.existsSync(oracleLog) ? fs.readFileSync(oracleLog, "utf8").trim().split("\n") : []);
  const result = () => fs.readFileSync(path.join(out, "last-result.txt"), "utf8").trim();
  return { root, repo, git, out, worktree, run, commit, calls, oracleCalls, result };
}

test("the first run creates its worktree at the head of dev/build and runs every replay suite there with the cache off", (t) => {
  const fixture = makeRepo(t);
  const head = fixture.git("rev-parse", "dev/build");
  const first = fixture.run();
  assert.equal(first.status, 0, first.stdout + first.stderr);
  assert.deepEqual(fixture.calls(), [`cwd=${fixture.worktree} head=${head} args=scripts/build/local-build.sh --phase unit tier=nightly nocache=1 only=1`]);
  assert.equal(fs.readFileSync(path.join(fixture.worktree, PLIST), "utf8"), "primary plist\n", "the gitignored plist comes from the primary checkout");
  assert.match(fixture.result(), new RegExp(`^\\d{4}-\\d\\d-\\d\\dT\\d\\d:\\d\\d:\\d\\d PASS ${head} \\d+s Replay runs passed: 3 run, 0 not run; calendar oracle tier B and calendar-oracle\\.py --check passed log=${fixture.out}/\\d{8}-\\d{6}\\.log$`));
  assert.match(fs.readFileSync(fixture.result().split("log=")[1], "utf8"), /Replay runs passed: 3 run, 0 not run/);
  assert.equal(fixture.git("status", "--porcelain"), "", "the checkout that holds the script is untouched");
  assert.equal(fixture.git("rev-parse", "--abbrev-ref", "HEAD"), "dev/build");
});

test("a later run moves the worktree to the new head, and every result is kept in results.txt", (t) => {
  const fixture = makeRepo(t);
  assert.equal(fixture.run().status, 0);
  const head = fixture.commit("second");
  const second = fixture.run();
  assert.equal(second.status, 0, second.stdout + second.stderr);
  assert.match(fixture.calls()[1], new RegExp(`^cwd=${fixture.worktree} head=${head} `));
  assert.equal(fs.readFileSync(path.join(fixture.out, "results.txt"), "utf8").trim().split("\n").length, 2);
  assert.ok(!fs.existsSync(path.join(fixture.out, "lock")), "the lock is gone after a run");
});

test("a failed build, or a build that ran no replay suite or skipped one, is a FAIL line and exit 1", (t) => {
  const fixture = makeRepo(t);
  for (const [environment, reason] of [
    [{ BUILDSLOT_RC: "1" }, /FAIL \S+ \d+s local-build exit 1 log=/],
    [{ BUILDSLOT_PRINTS: "build ok" }, /FAIL \S+ \d+s local-build exit 0, but no replay suite ran \(no replay summary in the log\) log=/],
    [{ BUILDSLOT_PRINTS: SUMMARY.replace("3 run, 0 not run", "0 run, 0 not run") }, /FAIL \S+ \d+s local-build exit 0, but no replay suite ran/],
    [{ BUILDSLOT_PRINTS: SUMMARY.replace("0 not run", "1 not run") }, /FAIL \S+ \d+s local-build exit 0, but a replay suite was not run \(Replay runs passed: 3 run, 1 not run\) log=/],
  ]) {
    const failed = fixture.run(environment);
    assert.equal(failed.status, 1, failed.stdout + failed.stderr);
    assert.match(fixture.result(), reason);
  }
});

test("a path that is not its own clean worktree is refused: nothing is changed and no build starts", (t) => {
  const lane = makeRepo(t);
  lane.git("worktree", "add", "-q", "-b", "fix/lane", lane.worktree, "dev/build");
  const onBranch = lane.run();
  assert.equal(onBranch.status, 2, onBranch.stdout + onBranch.stderr);
  assert.match(lane.result(), /FAIL \S+ \d+s \S+ is on branch fix\/lane, so it is a lane's worktree, not the nightly one; nothing was changed/);
  assert.equal(execFileSync("git", ["-C", lane.worktree, "rev-parse", "--abbrev-ref", "HEAD"], { encoding: "utf8" }).trim(), "fix/lane");

  const dirty = makeRepo(t);
  assert.equal(dirty.run().status, 0);
  const before = execFileSync("git", ["-C", dirty.worktree, "rev-parse", "HEAD"], { encoding: "utf8" });
  fs.writeFileSync(path.join(dirty.worktree, "scratch.txt"), "someone's work\n");
  dirty.commit("second");
  assert.equal(dirty.run().status, 2);
  assert.match(dirty.result(), /has local changes; nothing was changed/);
  assert.equal(execFileSync("git", ["-C", dirty.worktree, "rev-parse", "HEAD"], { encoding: "utf8" }), before);
  assert.ok(fs.existsSync(path.join(dirty.worktree, "scratch.txt")));

  const foreign = makeRepo(t);
  fs.mkdirSync(foreign.worktree, { recursive: true });
  fs.writeFileSync(path.join(foreign.worktree, "notes.txt"), "not a worktree\n");
  assert.equal(foreign.run().status, 2);
  assert.match(foreign.result(), /exists and is not a worktree of this repository; nothing was changed/);

  for (const fixture of [lane, foreign]) assert.deepEqual(fixture.calls(), []);
  assert.equal(dirty.calls().length, 1);
});

test("a second run while one is live, a missing branch and a full disk stop before the build", (t) => {
  const fixture = makeRepo(t);
  fs.mkdirSync(path.join(fixture.out, "lock"), { recursive: true });
  fs.writeFileSync(path.join(fixture.out, "lock", "pid"), String(process.pid));
  assert.equal(fixture.run().status, 2);
  assert.match(fixture.result(), new RegExp(`another nightly run \\(pid ${process.pid}\\) is still running`));
  assert.ok(fs.existsSync(path.join(fixture.out, "lock", "pid")), "the live run keeps its lock");

  fs.writeFileSync(path.join(fixture.out, "lock", "pid"), "999999");
  assert.equal(fixture.run({ PARENTODO_NIGHTLY_BRANCH: "no/such" }).status, 2, "a dead run's lock is taken over");
  assert.match(fixture.result(), /FAIL - \d+s no branch no\/such in /);

  assert.equal(fixture.run({ DF_FREE_KB: "5000000" }).status, 2);
  assert.match(fixture.result(), /only 4 GB free on \/; a build needs 10 GB/);
  assert.deepEqual(fixture.calls(), []);
});

test("after a clean replay pass, both calendar oracles run in the nightly worktree at the tested head", (t) => {
  const fixture = makeRepo(t);
  const head = fixture.git("rev-parse", "dev/build");
  const run = fixture.run();
  assert.equal(run.status, 0, run.stdout + run.stderr);
  assert.deepEqual(fixture.oracleCalls(), [
    `cwd=${fixture.worktree} head=${head} cmd=cd functions && node test/calendar-oracle/tier-b.js`,
    `cwd=${fixture.worktree} head=${head} cmd=python3 -I scripts/tools/calendar-oracle/calendar-oracle.py --check`,
  ]);
  assert.match(fixture.result(), / PASS \S+ \d+s Replay runs passed: 3 run, 0 not run; calendar oracle tier B and calendar-oracle\.py --check passed log=/);
});

test("a failing calendar oracle makes the night FAIL with exit 1, naming which, even with clean replays", (t) => {
  const fixture = makeRepo(t);
  for (const [fails, reason] of [
    ["tier-b.js", /FAIL \S+ \d+s Replay runs passed: 3 run, 0 not run, but calendar oracle tier B failed \(exit 1\) log=/],
    ["--check", /FAIL \S+ \d+s Replay runs passed: 3 run, 0 not run, but calendar-oracle\.py --check failed \(exit 1\) log=/],
  ]) {
    const failed = fixture.run({ ORACLE_FAILS: fails });
    assert.equal(failed.status, 1, failed.stdout + failed.stderr);
    assert.match(fixture.result(), reason);
  }
});

test("a failed replay pass does not start the calendar oracles", (t) => {
  const fixture = makeRepo(t);
  assert.equal(fixture.run({ BUILDSLOT_RC: "1" }).status, 1);
  assert.deepEqual(fixture.oracleCalls(), []);
});
