// A local-build.sh run of a test must not outlive the test, however the test ends: an assertion that throws while
// the run is still going, a SIGTERM of node --test (the test file's process ends without its t.after hooks), or a
// SIGKILL of the test file's process. Each case runs a child node --test whose one test starts a run that hangs in
// its unit pass, ends that child one of these ways, and then looks for any process of that run's fixture.
const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { spawn, execFileSync } = require("node:child_process");
const { sealedEnv } = require("./lib/test-env");
const { once } = require("node:events");
const test = require("node:test");

const fixtureModule = path.join(__dirname, "local-build.fixture.js");

const childTest = `const test = require("node:test");
const fs = require("node:fs");
const path = require("node:path");
const { makeFixture, runLocalBuild, writeExecutable } = require(${JSON.stringify(fixtureModule)});
test("a run that hangs in its unit pass", async (t) => {
  const fixture = makeFixture(t);
  const running = path.join(fixture.root, "unit-running");
  writeExecutable(path.join(fixture.binDir, "xcodebuild-fixture"), fs.readFileSync(path.join(fixture.binDir, "xcodebuild"), "utf8"));
  writeExecutable(path.join(fixture.binDir, "xcodebuild"), [
    "#!/bin/bash",
    'for arg in "$@"; do case "$arg" in *Parentodo-unit.xcresult) : > "$UNIT_RUNNING"; while :; do /bin/sleep 0.05; done ;; esac; done',
    'exec "$(dirname "$0")/xcodebuild-fixture" "$@"',
    "",
  ].join("\\n"));
  // Neither the unit pass timeout nor its stall watchdog (900 s by default, and the hang writes nothing) may end the hung
  // run while the parent waits for the reaper (up to 900 s): either would end it in time and a broken reaper would pass.
  runLocalBuild(fixture, { args: ["--skip-preflight", "--phase", "unit"], environment: { UNIT_RUNNING: running, TEST_TIMEOUT: "3600", PARENTODO_TEST_STALL_SECONDS: "7200" } }).catch(() => {});
  while (!fs.existsSync(running)) await new Promise((resolve) => setTimeout(resolve, 50));
  fs.writeFileSync(process.env.READY_FILE + ".tmp", JSON.stringify({ root: fixture.root, pid: process.pid }));
  fs.renameSync(process.env.READY_FILE + ".tmp", process.env.READY_FILE);
  // The parent checks the run is going before this test ends; the go file says it has looked.
  while (!fs.existsSync(process.env.GO_FILE)) await new Promise((resolve) => setTimeout(resolve, 50));
  if (process.env.END_BY === "throw") throw new Error("an assertion failed while local-build.sh still ran");
  await new Promise(() => {});
});
`;

// Waits by the clock, not by a count of rounds: each round also runs ps, so a count of rounds ran about twice its time.
// The bounds are 900 s, above the old effective ~800 s of 3000 rounds of a 100 ms sleep plus one ps (review r1: never
// shorten). They only matter when the reaper is broken; the preflight runner then sweeps the case's processes itself.
async function waitUntil(done, seconds) {
  const end = Date.now() + seconds * 1000;
  while (!done() && Date.now() < end) await new Promise((resolve) => setTimeout(resolve, 100));
  return done();
}

const processesOf = (root) => execFileSync("ps", ["-axo", "pid=,ppid=,pgid=,command="], { encoding: "utf8" })
  .split("\n").filter((line) => line.includes(root)).join("\n");

for (const [name, endBy] of [
  ["an assertion that throws while the run hangs", "throw"],
  ["a SIGTERM of node --test while the run hangs", "runner-term"],
  ["a SIGKILL of the test file's process while the run hangs", "file-kill"],
]) {
  test(`${name} leaves no process of the fixture behind`, async (t) => {
    const dir = fs.mkdtempSync(path.join(os.tmpdir(), "parentodo-fixture-leak-"));
    const ready = path.join(dir, "ready.json");
    const go = path.join(dir, "go");
    fs.writeFileSync(path.join(dir, "hang.test.js"), childTest);
    // The child is a node --test of its own, not a subtest of this file's runner. Its fixture lives under dir (TMPDIR), so
    // the cleanup below can find every process of the case by dir, also when the case fails before the ready file.
    const env = sealedEnv({ READY_FILE: ready, GO_FILE: go, END_BY: endBy, TMPDIR: dir });
    // The cleanup is in place before the child starts, so no failure of this case can leave it running.
    let runner = null;
    t.after(() => {
      try { runner?.kill("SIGKILL"); } catch {}
      try { execFileSync("pkill", ["-KILL", "-f", dir]); } catch {}
      fs.rmSync(dir, { recursive: true, force: true });
    });
    runner = spawn(process.execPath, ["--test", path.join(dir, "hang.test.js")], { env, stdio: "ignore" });
    const runnerExit = once(runner, "exit");
    // The child writes the ready file by rename, so it appears whole; a read that still fails to parse is retried
    // (train 1 preflight read it half-written: "Unexpected end of JSON input"). The bound only ends a child that never gets there.
    let started = null;
    await waitUntil(() => {
      try { started = JSON.parse(fs.readFileSync(ready, "utf8")); } catch {}
      return started !== null;
    }, 900);
    assert.ok(started, "the child test never reached its unit pass");
    const root = started.root;
    assert.notEqual(processesOf(root), "", "the run was not running when the child test ended");
    fs.writeFileSync(go, "");
    if (endBy === "runner-term") runner.kill("SIGTERM");
    if (endBy === "file-kill") process.kill(started.pid, "SIGKILL");
    await waitUntil(() => processesOf(root) === "", 900);
    assert.equal(processesOf(root), "", "processes of the fixture outlived the test that started them");
    if (endBy !== "file-kill") await runnerExit;
  });
}
