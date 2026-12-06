"use strict";
const { it } = require("node:test");
const assert = require("node:assert/strict");
const { spawn, spawnSync, execFileSync } = require("node:child_process");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { until, alive } = require("./opti-fixture.js");

const FIXTURE = path.join(__dirname, "opti-fixture.js");
const BOUND_MS = 30_000;

const processLines = () => execFileSync("ps", ["-axww", "-o", "pid=,command="], { encoding: "utf8" }).split("\n");
const holding = (roots) => processLines().filter((l) => roots.some((r) => l.includes(r)));
const processTable = () => execFileSync("ps", ["-axo", "pid=,ppid=,pgid="], { encoding: "utf8" }).trim().split("\n").map((l) => l.trim().split(/\s+/).map(Number));

function groupsStartedBy(runnerPid) {
  const table = processTable();
  const own = table.find(([pid]) => pid === runnerPid)[2];
  const seen = new Set([runnerPid]);
  for (let grew = true; grew;) {
    grew = false;
    for (const [pid, ppid] of table) if (seen.has(ppid) && !seen.has(pid)) { seen.add(pid); grew = true; }
  }
  return [...new Set(table.filter(([pid]) => seen.has(pid)).map(([, , pgid]) => pgid))].filter((g) => g !== own);
}
const liveGroups = (groups) => processTable().filter(([, , pgid]) => groups.includes(pgid));

function killLeftovers(roots, pids, groups = []) {
  for (const g of groups) {
    try { process.kill(-g, "SIGKILL"); } catch {}
  }
  for (const l of holding(roots)) {
    try { process.kill(Number(l.trim().split(/\s+/)[0]), "SIGKILL"); } catch {}
  }
  for (const pid of pids) {
    try { process.kill(pid, "SIGKILL"); } catch {}
  }
}

const RUNNER = `
const fs = require("node:fs");
const { fixture, startJob, startOldJob, optiRun, until, hasSleepPid, sleepPid } = require(${JSON.stringify(FIXTURE)});
(async () => {
  const [straggler, old, sleeper] = [fixture(), fixture(), fixture()];
  startJob(straggler, "straggler-0a0b0c", "straggler");
  startOldJob(old, "oldlive-0a0b0c");
  startJob(sleeper, "sleep-0a0b0c", "sleep");
  await until(() => hasSleepPid(straggler) && hasSleepPid(sleeper) && fs.existsSync(old.jobLog("oldlive-0a0b0c")), 300_000, "every job started");
  optiRun(sleeper, ["--wait", "sleep-0a0b0c"]);
  await until(() => fs.existsSync(sleeper.jobLog("sleep-0a0b0c")) && fs.readFileSync(sleeper.opti + "/hc-argv", "utf8").includes("exec "), 300_000, "--wait polled once");
  console.log(JSON.stringify({ roots: [straggler.root, old.root, sleeper.root], pids: [sleepPid(straggler), sleepPid(sleeper)] }));
  setInterval(() => {}, 1 << 30);
})();
`;

it("fixture processes and folders are gone within 30 s after the test runner is SIGKILLed", async () => {
  const tmp = fs.mkdtempSync(path.join(os.tmpdir(), "opti-reap-"));
  let left = { roots: [], pids: [] };
  let groups = [];
  try {
    const runner = spawn(process.execPath, ["-e", RUNNER], { env: { ...process.env, TMPDIR: tmp }, stdio: ["ignore", "pipe", "inherit"] });
    let out = "";
    runner.stdout.on("data", (d) => { out += d; });
    const died = new Promise((_, reject) => runner.on("exit", (code, signal) => reject(new Error(`the runner exited early: ${code ?? signal}`))));
    died.catch(() => {});
    await Promise.race([until(() => out.includes("\n"), 300_000, "the runner started its jobs"), died]);
    left = JSON.parse(out);
    groups = groupsStartedBy(runner.pid);
    assert.equal(holding(left.roots).length > 0, true, "fixture: processes run under the fixture roots");
    runner.kill("SIGKILL");
    await until(
      () => liveGroups(groups).length === 0 && holding(left.roots).length === 0 && left.pids.every((p) => !alive(p)) && left.roots.every((r) => !fs.existsSync(r)),
      BOUND_MS,
      "fixture processes and folders gone",
    ).catch((e) => { throw new Error(`${e.message}; still: ${JSON.stringify([holding(left.roots), liveGroups(groups)])}`); });
  } finally {
    killLeftovers(left.roots, left.pids, groups);
    fs.rmSync(tmp, { recursive: true, force: true });
  }
});

it("a new run removes the folder and processes that a dead earlier runner left", async () => {
  const tmp = fs.mkdtempSync(path.join(os.tmpdir(), "opti-reap-"));
  const dead = spawnSync("/usr/bin/true").pid;
  const root = path.join(tmp, `opti-test-${dead}-AbCdEf`);
  fs.mkdirSync(root);
  fs.writeFileSync(path.join(root, "linger"), "while :; do sleep 0.2; done\n", { mode: 0o755 });
  const linger = spawn("/bin/sh", [path.join(root, "linger")], { detached: true, stdio: "ignore" });
  try {
    await until(() => holding([root]).length > 0, 300_000, "fixture: the earlier run's process lingers");
    execFileSync(process.execPath, ["-e", `const { fixture, cleanup } = require(${JSON.stringify(FIXTURE)}); cleanup(fixture());`], { env: { ...process.env, TMPDIR: tmp } });
    await until(() => !alive(linger.pid) && !fs.existsSync(root), BOUND_MS, "the earlier run's process and folder are gone")
      .catch((e) => { throw new Error(`${e.message}; still: ${JSON.stringify(holding([root]))}`); });
  } finally {
    killLeftovers([root], [linger.pid]);
    fs.rmSync(tmp, { recursive: true, force: true });
  }
});
