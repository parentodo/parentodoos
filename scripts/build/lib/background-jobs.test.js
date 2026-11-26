"use strict";
const assert = require("node:assert/strict");
const { spawn } = require("node:child_process");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const test = require("node:test");
const { sealedEnv } = require("./test-env");

const LIB = path.join(__dirname, "background-jobs.sh");
const GATE_RUNNER = path.join(__dirname, "..", "..", "verify", "gate-runner.js");
const EMULATOR_LIB = path.join(__dirname, "..", "..", "dev", "emulator-lib.sh");

function constant(file, pattern, what) {
  const match = fs.readFileSync(file, "utf8").match(pattern);
  assert.ok(match, `${path.basename(file)} no longer declares ${what} as ${pattern}; update this contract test with it`);
  return Number(match[1]);
}

const killGraceMs = () => constant(GATE_RUNNER, /^const KILL_GRACE_MS = (\d+);$/m, "KILL_GRACE_MS");
const stopSeconds = () => constant(LIB, /^BG_STOP_SECONDS="\$\{PARENTODO_BG_STOP_SECONDS:-(\d+)\}"(?: +#.*)?$/m, "the default of BG_STOP_SECONDS");
const reapSeconds = () => constant(LIB, /^BG_KILL_REAP_SECONDS=(\d+)$/m, "BG_KILL_REAP_SECONDS");
const emulatorStopSeconds = () => constant(EMULATOR_LIB, /^stop_emulator_pid\(\) \{[\s\S]*?\$\(seq 1 (\d+)\)/m, "stop_emulator_pid's wait");

// build-slot.sh release takes the slot lock, which a loaded Mac can hold for seconds.
const RELEASE_MS = 40000;

// gate-runner TERMs a failing gate's other rows and KILLs them KILL_GRACE_MS later. local-build.sh's EXIT trap stops the
// run (bg_stop_all), then releases the replay simulator, then stops the emulators. A KILL before the release leaves the
// second simulator leased to a dead run.
test("gate-runner's KILL grace covers local-build's exit stop, the replay release and the emulator stop", () => {
  const needMs = (stopSeconds() + reapSeconds()) * 1000 + RELEASE_MS + emulatorStopSeconds() * 1000;
  assert.ok(needMs <= killGraceMs(),
    `local-build's exit trap can take ${needMs} ms, but gate-runner.js KILLs it after KILL_GRACE_MS = ${killGraceMs()} ms`);
});

// Under two whole script suites at once one scan took 16.6 s: it forked a pgrep and a ps per process of the run, and
// each fork waited on the loaded machine. A shim makes each process-table read that slow here.
const PROCESSES = 20;
const READ_DELAY_SECONDS = "0.3";

const HARNESS = `
set -u
log() { echo "$*"; }
source "$LIB"
run_pid_dir
_EMU_I_STARTED=true
EMU_PID_FILE="$WORK/emulator.pid"
/bin/sleep 3600 &
echo "$!" > "$EMU_PID_FILE"
for i in $(seq 1 "$PROCESSES"); do /bin/sleep 3600 & echo "$!" >> "$WORK/run.pids"; done
bg_start job "$WORK/job.log" bash -c '/bin/sleep 3600 & echo "$!" >> "$WORK/run.pids"; /bin/sleep 3600 & echo "$!" >> "$WORK/run.pids"; wait'
( /bin/sleep 3600 & : > "$RUN_PID_DIR/$!"; echo "$!" >> "$WORK/run.pids" )
while [ "$(wc -l < "$WORK/run.pids")" -lt $((PROCESSES + 3)) ]; do /bin/sleep 0.05; done
echo STOP
echo "-- bg_stop_all" >> "$WORK/reads"
bg_stop_all
echo STOPPED
`;

function shim(dir, name, real) {
  fs.writeFileSync(path.join(dir, name), `#!/bin/bash\necho "${name} $*" >> "$WORK/reads"\n/bin/sleep "$SLOW_READ_SECONDS"\nexec ${real} "$@"\n`, { mode: 0o755 });
}

const alive = (pid) => { try { process.kill(pid, 0); return true; } catch { return false; } };

test("the exit stop ends within BG_STOP_SECONDS when every process-table read is slow, and stops the same processes", async (t) => {
  const work = fs.mkdtempSync(path.join(os.tmpdir(), "background-jobs-test-"));
  const shims = path.join(work, "bin");
  fs.mkdirSync(shims);
  shim(shims, "ps", "/bin/ps");
  shim(shims, "pgrep", "/usr/bin/pgrep");
  const env = sealedEnv({ LIB, WORK: work, PROCESSES: String(PROCESSES), SLOW_READ_SECONDS: READ_DELAY_SECONDS, PATH: `${shims}:${process.env.PATH}` });
  delete env.PARENTODO_BG_STOP_SECONDS;
  const pids = () => (fs.existsSync(path.join(work, "run.pids")) ? fs.readFileSync(path.join(work, "run.pids"), "utf8") : "").split("\n").filter(Boolean).map(Number);
  const emulator = () => Number(fs.readFileSync(path.join(work, "emulator.pid"), "utf8"));
  t.after(() => {
    for (const pid of [...pids(), emulator()]) if (alive(pid)) process.kill(pid, "SIGKILL");
    fs.rmSync(work, { recursive: true, force: true });
  });
  const harness = spawn("/bin/bash", ["-c", HARNESS], { env, stdio: ["ignore", "pipe", "pipe"] });
  let out = "";
  harness.stderr.on("data", () => {});
  harness.stdout.on("data", (chunk) => { out += chunk; });
  const [code] = await new Promise((resolve) => harness.on("exit", (...args) => resolve(args)));
  assert.equal(code, 0, out);
  assert.ok(out.includes("STOP\n") && out.includes("STOPPED\n"), out);
  // The stop's time is its process-table reads, so the case counts them instead of timing them (owner order
  // 2026-11-26: no wall-clock bound). The scan reads the whole table once; the TERM wait polls every pid of the run in
  // one ps (_bg_live), as often as the machine needs. A pgrep or ps per process, the 16.6 s regression, adds reads.
  const reads = fs.readFileSync(path.join(work, "reads"), "utf8").split("-- bg_stop_all\n")[1].split("\n").filter(Boolean);
  const polls = reads.filter((line) => /^ps -o pid=,stat= -p \d+(,\d+)+$/.test(line));
  assert.deepEqual(reads.filter((line) => !polls.includes(line)), ["ps -axo pid=,ppid=,stat="],
    "bg_stop_all must read the process table once and poll the run's pids together, not per process");
  assert.doesNotMatch(out, /killing/, "a process that honors TERM was KILLed");
  assert.equal(pids().length, PROCESSES + 3);
  assert.deepEqual(pids().filter(alive), [], "bg_stop_all left processes of the run running");
  assert.ok(alive(emulator()), "bg_stop_all stopped the emulator, which cleanup_emulators stops");
});
