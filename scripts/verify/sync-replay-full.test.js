// scripts/verify/sync-replay-full.sh: the full tier of the Swift sync graph replay, split into parts over the
// simulators of one Mac, resumable. Proven in a sandbox git repo with a stub buildslot and a stub xcodebuild-test.sh.
const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { spawnSync, execFileSync } = require("node:child_process");

const SCRIPT = path.join(__dirname, "sync-replay-full.sh");

function sandbox(t) {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), "sync-replay-full-"));
  t.after(() => fs.rmSync(root, { recursive: true, force: true }));
  const git = (...args) => execFileSync("git", args, { cwd: root, encoding: "utf8" }).trim();
  git("init", "-q");
  fs.mkdirSync(path.join(root, "parentodo-ios", "Parentodo.xcodeproj"), { recursive: true });
  fs.writeFileSync(path.join(root, "README"), "x\n");
  fs.writeFileSync(path.join(root, ".gitignore"), "/.stub/\n/.out/\n/parentodo-ios/Parentodo.xcodeproj/\n");
  git("add", "README", ".gitignore");
  git("-c", "user.name=t", "-c", "user.email=t@example.com", "commit", "-q", "-m", "init");
  const bin = path.join(root, ".stub");
  fs.mkdirSync(bin);
  const calls = path.join(bin, "calls.log");
  fs.writeFileSync(path.join(bin, "buildslot"), "#!/bin/bash\n"
    + "n=$(mktemp -d " + bin + "/slot.XXXXXX); n=${n##*.}\n"
    + "PARENTODO_SIMULATOR_ID=SIM-$n XCODEBUILD_DERIVED_DATA_PATH=" + bin + "/dd-$n exec \"$@\"\n", { mode: 0o755 });
  fs.writeFileSync(path.join(bin, "xcodebuild-test.sh"), "#!/bin/bash\n"
    + "echo \"$1 ${TEST_RUNNER_FORMAL_SYNC_REPLAY_PART:-} $PARENTODO_SIMULATOR_ID\" >> " + calls + "\n"
    + "[ \"$1\" = build ] && { [ \"${STUB_BUILD_FAIL:-}\" = 1 ] && exit 65; exit 0; }\n"
    + "[ \"${TEST_RUNNER_FORMAL_SYNC_GRAPH_REPLAY:-}\" = 1 ] || { echo wrong tier; exit 9; }\n"
    + "[ \"$TEST_RUNNER_FORMAL_SYNC_REPLAY_PART\" = \"${STUB_EMPTY_PART:-none}\" ] && exit 0\n"
    + "[ \"$TEST_RUNNER_FORMAL_SYNC_REPLAY_PART\" = \"${STUB_HANG_PART:-none}\" ] && { echo started; sleep 600; }\n"
    + "echo \"SYNC-GRAPH-SWIFT ToggleOnly 1/2600 edges 9 steps 9 failing 0 seconds 1.0\"\n"
    + "sleep 0.2\n"
    + "[ \"$TEST_RUNNER_FORMAL_SYNC_REPLAY_PART\" = \"${STUB_FAIL_PART:-none}\" ] && { echo stub shard failed; exit 65; }\n"
    + "exit 0\n", { mode: 0o755 });
  fs.writeFileSync(path.join(bin, "scutil"), "#!/bin/bash\necho test-host\n", { mode: 0o755 });
  const out = path.join(root, ".out");
  const run = (args, env = {}) => spawnSync("bash", [SCRIPT, "--out", out, ...args], { cwd: root, encoding: "utf8", env: {
    ...process.env, PATH: bin + ":" + process.env.PATH, PARENTODO_SYNC_FULL_BUILDSLOT: path.join(bin, "buildslot"),
    PARENTODO_SYNC_FULL_XCODEBUILD_TEST: path.join(bin, "xcodebuild-test.sh"), ...env } });
  const tests = () => (fs.existsSync(calls) ? fs.readFileSync(calls, "utf8").trim().split("\n") : []).filter((l) => l.startsWith("test "));
  const head = git("rev-parse", "HEAD");
  return { root, out, run, tests, head, resetCalls: () => fs.rmSync(calls, { force: true }) };
}

test("every part runs once over the workers; each log is headed by command, head and exit; the summary counts them", (t) => {
  const s = sandbox(t);
  const r = s.run(["--parts", "4", "--workers", "2"]);
  assert.equal(r.status, 0, r.stdout + r.stderr);
  assert.deepEqual(s.tests().map((l) => l.split(" ")[1]).sort(), ["1/4", "2/4", "3/4", "4/4"]);
  assert.equal(new Set(s.tests().map((l) => l.split(" ")[2])).size, 2, "two simulators share the parts");
  for (let k = 1; k <= 4; k += 1) {
    const lines = fs.readFileSync(path.join(s.out, s.head, "part-" + k + "-of-4.log"), "utf8").split("\n");
    assert.match(lines[0], /^command: TEST_RUNNER_FORMAL_SYNC_GRAPH_REPLAY=1 TEST_RUNNER_FORMAL_SYNC_REPLAY_PART=\d\/4 .*xcodebuild-test\.sh test .*-only-testing:ParentodoTests\/FormalSyncGraphReplayTests/);
    assert.equal(lines[1], "head: " + s.head);
    assert.equal(lines[2], "exit: 0");
  }
  assert.match(r.stdout, new RegExp("sync-replay-full: 4 of 4 parts passed at " + s.head));
});

test("a failed part fails the run; the same command then runs only the parts without a pass", (t) => {
  const s = sandbox(t);
  const failed = s.run(["--parts", "3", "--workers", "3"], { STUB_FAIL_PART: "2/3" });
  assert.equal(failed.status, 1, failed.stdout + failed.stderr);
  assert.match(failed.stdout, /2 of 3 parts passed/);
  assert.match(fs.readFileSync(path.join(s.out, s.head, "part-2-of-3.log"), "utf8"), /^command: .*\nhead: [0-9a-f]{40}\nexit: 65\n/);
  s.resetCalls();
  const resumed = s.run(["--parts", "3", "--workers", "3"]);
  assert.equal(resumed.status, 0, resumed.stdout + resumed.stderr);
  assert.deepEqual(s.tests().map((l) => l.split(" ")[1]), ["2/3"], "only the failed part runs again");
});

test("a part that drives no shard is a failure, not a pass", (t) => {
  const s = sandbox(t);
  const r = s.run(["--parts", "2", "--workers", "1"], { STUB_EMPTY_PART: "1/2" });
  assert.equal(r.status, 1, r.stdout + r.stderr);
  assert.match(fs.readFileSync(path.join(s.out, s.head, "part-1-of-2.log"), "utf8"), /^command: .*\nhead: .*\nexit: 1\n[\s\S]*no SYNC-GRAPH-SWIFT shard line/);
});

test("a part whose output stops growing is stopped as stalled and fails; the other parts still run", (t) => {
  const s = sandbox(t);
  const r = s.run(["--parts", "2", "--workers", "1"], { STUB_HANG_PART: "1/2", PARENTODO_SYNC_FULL_STALL_SECONDS: "2" });
  assert.equal(r.status, 1, r.stdout + r.stderr);
  const log = fs.readFileSync(path.join(s.out, s.head, "part-1-of-2.log"), "utf8");
  assert.match(log, /^command: .*\nhead: .*\nexit: 124\n[\s\S]*stopped as stalled/);
  assert.match(fs.readFileSync(path.join(s.out, s.head, "part-2-of-2.log"), "utf8"), /^command: .*\nhead: .*\nexit: 0\n/);
});

test("a tree with changes, a failed build or bad arguments do not start parts", (t) => {
  const s = sandbox(t);
  assert.equal(s.run(["--parts", "0"]).status, 2);
  assert.equal(s.run(["--workers", "x"]).status, 2);
  const build = s.run(["--parts", "2", "--workers", "1"], { STUB_BUILD_FAIL: "1" });
  assert.equal(build.status, 1, build.stdout + build.stderr);
  assert.deepEqual(s.tests(), []);
  fs.writeFileSync(path.join(s.root, "README"), "changed\n");
  const dirty = s.run(["--parts", "2"]);
  assert.equal(dirty.status, 2);
  assert.match(dirty.stdout + dirty.stderr, /local changes/);
});
