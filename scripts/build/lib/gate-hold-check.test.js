const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { spawn, spawnSync } = require("node:child_process");
const { once } = require("node:events");
const test = require("node:test");
const { sealedEnv } = require("./test-env");
const formalModel = require("../../verify/check-formal-model");

const BUILD = path.join(__dirname, "..");
const VERIFY = path.join(BUILD, "..", "verify");
const CHECK = path.join(__dirname, "gate-hold-check.sh");
const LOCK_LIB = path.join(__dirname, "flock-unit.sh");
const GATE = "run-merge-gate.sh --base dev/build";

// A lock of this test's own in a folder of its own: a merge gate holds the real one while it runs this file.
function scratch(t) {
  const dir = fs.realpathSync(fs.mkdtempSync(path.join(os.tmpdir(), "parentodo-gate-hold-check-")));
  t.after(() => fs.rmSync(dir, { recursive: true, force: true }));
  return { dir, env: sealedEnv({ PARENTODO_DEV_LOCK_PATH: path.join(dir, "dev-build.lock"), PARENTODO_DEV_LOCK_WAIT_SECONDS: "0", PARENTODO_BUILD_SLOT_STATE_DIR: path.join(dir, "slots") }) };
}

// Takes the lock as a process that is no ancestor of the commands under test, and keeps it until the test ends.
async function hold(t, { dir, env }, kind, label) {
  const script = '. "$0"; lock_take "$1" "$2" || exit 1; [ "$1" != gate-session ] || printf "since=%s\\n" "$(date +%s)" >> "$(lock_path)"; echo held; exec sleep 600';
  const holder = spawn("bash", ["-c", script, LOCK_LIB, kind, label], { cwd: dir, env, stdio: ["ignore", "pipe", "inherit"] });
  t.after(() => holder.kill("SIGKILL"));
  await once(holder.stdout, "data");
  return holder;
}

const run = (env, command, ...args) => spawnSync("bash", ["-c", command, ...args], { env, encoding: "utf8" });
const check = (env) => run(env, 'bash "$0"', CHECK);
const refusal = (label, holder) =>
  new RegExp("^GATE-HOLD: a merge gate session " + label + " holds the M4 \\(holder " + holder + ", since \\d{4}-\\d\\d-\\d\\d \\d\\d:\\d\\d:\\d\\d\\); wait for GATE DONE\\. Fix: rerun after scripts/build/gate-running\\.sh exits 1\n$");
function assertRefused(result, label, holder) {
  assert.equal(result.status, 3, result.stdout + result.stderr);
  assert.match(result.stderr, refusal(label, holder));
}

test("a heavy job starts while the lock is free or a push holds it", async (t) => {
  const s = scratch(t);
  assert.equal(check(s.env).status, 0);
  await hold(t, s, "push", "git push origin lane");
  const beside = check(s.env);
  assert.equal(beside.status, 0, beside.stderr);
  assert.equal(beside.stderr, "");
});

test("a heavy job does not start beside a merge gate, and the one line names the gate and its worktree", async (t) => {
  const s = scratch(t);
  await hold(t, s, "gate", GATE);
  assertRefused(check(s.env), GATE, s.dir);
});

test("a heavy job does not start beside a gate session, also between two gate runs", async (t) => {
  const s = scratch(t);
  await hold(t, s, "gate-session", "train-c");
  const refused = check(s.env);
  assertRefused(refused, "train-c", s.dir);
  const since = new Date(/since (\S+ \S+)\)/.exec(refused.stderr)[1].replace(" ", "T")).getTime();
  assert.ok(Math.abs(Date.now() - since) < 3600e3, "since is the start of the session: " + refused.stderr);
});

test("the rows of the gate start: the holder is their ancestor, and they hold neither its lock nor its settings", (t) => {
  const s = scratch(t);
  const row = run(s.env, '. "$0"; lock_take gate "$2" && bash -c \'bash "$0"\' "$1" 195>&-', LOCK_LIB, CHECK, GATE);
  assert.equal(row.status, 0, row.stderr);
});

test("the gate runs and the landing push of a session start, and a command beside them does not", async (t) => {
  const s = scratch(t);
  await hold(t, s, "gate-session", "train-c");
  // push-std.sh --session: git push holds the member lock, and its pre-push hook drops the lock and the session name
  // before it runs the checks.
  const member = '. "$0"; _lock_member=train-c; lock_take push "git push origin lane" && bash -c \'exec 195>&-; unset PARENTODO_DEV_LOCK_SESSION; bash "$0" && sleep "$1"\' "$1" "$2"';
  const push = run({ ...s.env, PARENTODO_DEV_LOCK_SESSION: "train-c" }, member, LOCK_LIB, CHECK, "0");
  assert.equal(push.status, 0, push.stderr);
  const running = spawn("bash", ["-c", member, LOCK_LIB, CHECK, "600"], { env: s.env, stdio: "ignore" });
  t.after(() => running.kill("SIGKILL"));
  while (!fs.existsSync(s.env.PARENTODO_DEV_LOCK_PATH + ".session") || !fs.readFileSync(s.env.PARENTODO_DEV_LOCK_PATH + ".session", "utf8").includes("pid=" + running.pid)) await new Promise((r) => setTimeout(r, 50));
  assertRefused(check(s.env), "train-c", s.dir);
});

const ENTRY_POINT_ASK = 'PARENTODO_DEV_LOCK_HOLD_PASSED="$(bash "$1" --pass $$)" && export PARENTODO_DEV_LOCK_HOLD_PASSED';
// A script in a folder of its own under the name of an entry point or any other, run with the check as $1.
function script(dir, name, body) {
  const file = path.join(fs.mkdtempSync(path.join(dir, "job-")), name);
  fs.writeFileSync(file, body + "\n");
  return file;
}
// A job that asks, says what it got, waits for a line on stdin, and then starts a step.
async function jobThatAsksTwice(t, { dir, env }, ask, secondAsk = 'bash "$1"', name = "local-build.sh") {
  const child = spawn("bash", [script(dir, name, ask + '; echo "asked $? $PARENTODO_DEV_LOCK_HOLD_PASSED"; read -r _; ' + secondAsk), CHECK], { env, stdio: ["pipe", "pipe", "pipe"] });
  t.after(() => child.kill("SIGKILL"));
  let stderr = "";
  child.stderr.on("data", (chunk) => { stderr += chunk; });
  const [first] = await once(child.stdout, "data");
  const [, status, pass] = /^asked (\d+) (.*)\n$/.exec(String(first));
  const again = async () => {
    child.stdin.end("\n");
    const [code] = await once(child, "exit");
    return { status: code, stderr };
  };
  return { status: Number(status), pass, pid: child.pid, again };
}

test("a job that passed keeps starting its own steps after a gate took the lock", async (t) => {
  const s = scratch(t);
  const running = await jobThatAsksTwice(t, s, ENTRY_POINT_ASK);
  const inAnotherZone = await jobThatAsksTwice(t, s, ENTRY_POINT_ASK, 'TZ=Asia/Seoul LC_ALL=ko_KR.UTF-8 bash "$1"');
  // local-build.sh becomes build-slot.sh in the same process, and the build runs two processes below it.
  const slot = script(s.dir, "build-slot.sh", 'read -r _; bash -c \'bash -c "bash \\"\\$0\\"" "$0"\' "$1"');
  const chained = await jobThatAsksTwice(t, s, ENTRY_POINT_ASK + '; echo "asked $? $PARENTODO_DEV_LOCK_HOLD_PASSED"; exec bash ' + JSON.stringify(slot) + ' "$1"');
  assert.deepEqual([running.status, inAnotherZone.status, chained.status], [0, 0, 0]);
  await hold(t, s, "gate", GATE);
  for (const job of [running, inAnotherZone, chained]) {
    const step = await job.again();
    assert.equal(step.status, 0, step.stderr);
  }
});

// Attack r5, R5-B2: an agent asked for the pass of the process that runs its whole session, and every later command
// of that session then started beside a gate.
test("a pass counts only for the entry point that asked for it, not for another process above the asker", async (t) => {
  const s = scratch(t);
  const forPid = 'bash -c \'env -u PARENTODO_DEV_LOCK_HOLD_PASSED bash "$0" --pass "$1"\' "$1" $$';
  const forParentOfExec = 'bash -c \'exec bash "$0" --pass $PPID\' "$1"';
  const session = (mint) => jobThatAsksTwice(t, s, 'PARENTODO_DEV_LOCK_HOLD_PASSED="$(' + mint + ')"; export PARENTODO_DEV_LOCK_HOLD_PASSED', 'bash -c \'bash "$0"\' "$1"', "agent-session.sh");
  const byPid = await session(forPid);
  const byExec = await session(forParentOfExec);
  const byFile = await session("echo $$:" + "ab".repeat(8));
  fs.writeFileSync(s.env.PARENTODO_DEV_LOCK_PATH + ".hold." + byFile.pid, "ab".repeat(8) + " " + spawnSync("ps", ["-o", "lstart=", "-p", String(byFile.pid)], { env: { ...s.env, LC_ALL: "C", TZ: "UTC" }, encoding: "utf8" }).stdout);
  // A step of a job asks for the pass of the job above it: the job keeps the pass it has.
  const job = await jobThatAsksTwice(t, s, ENTRY_POINT_ASK + '; ' + forPid + ' > /dev/null');
  assert.deepEqual([byPid.pass, byExec.pass, job.status], ["", "", 0]);
  await hold(t, s, "gate", GATE);
  for (const forged of [byPid, byExec, byFile]) assertRefused(await forged.again(), GATE, s.dir);
  assert.equal((await job.again()).status, 0, "a step took the pass of its job away");
});

// Mutant M61: the process id of a job that ended goes to a new process, and the pass file of the old one is still there.
test("a pass does not count for another process that got the process id of the job", async (t) => {
  const s = scratch(t);
  const job = await jobThatAsksTwice(t, s, ENTRY_POINT_ASK);
  const passFile = s.env.PARENTODO_DEV_LOCK_PATH + ".hold." + job.pid;
  fs.writeFileSync(passFile, fs.readFileSync(passFile, "utf8").split(" ")[0] + " Thu Jan  1 00:00:00 1970\n");
  await hold(t, s, "gate", GATE);
  assertRefused(await job.again(), GATE, s.dir);
});

test("only the pass that the check gave a job lets its steps start beside a gate", async (t) => {
  const s = scratch(t);
  const passed = await jobThatAsksTwice(t, s, ENTRY_POINT_ASK);
  const askedByHand = await jobThatAsksTwice(t, s, 'bash "$1" --pass $$ > /dev/null');
  assert.deepEqual([passed.status, askedByHand.status, askedByHand.pass], [0, 0, ""]);
  assert.match(passed.pass, /^\d+:\w+$/);
  await hold(t, s, "gate", GATE);
  assertRefused(check({ ...s.env, PARENTODO_DEV_LOCK_HOLD_PASSED: "1" }), GATE, s.dir);
  assertRefused(run(s.env, 'export PARENTODO_DEV_LOCK_HOLD_PASSED="$$:1"; bash "$0"', CHECK), GATE, s.dir);
  assertRefused(check({ ...s.env, PARENTODO_DEV_LOCK_HOLD_PASSED: passed.pass }), GATE, s.dir);
  assertRefused(await askedByHand.again(), GATE, s.dir);
  assert.equal((await passed.again()).status, 0, "the job that passed lost its pass to the refused ones");
});

test("under MERGE_GATE=true a job's pass does not count beside a gate, and a row of the gate still starts", async (t) => {
  const s = scratch(t);
  const inGate = { ...s.env, MERGE_GATE: "true" };
  const job = await jobThatAsksTwice(t, { ...s, env: inGate }, ENTRY_POINT_ASK);
  assert.equal(job.status, 0);
  assert.match(job.pass, /^\d+:\w+$/);
  await hold(t, s, "gate", GATE);
  assertRefused(await job.again(), GATE, s.dir);
  const other = scratch(t);
  const row = run({ ...other.env, MERGE_GATE: "true" }, '. "$0"; lock_take gate "$2" && bash -c \'bash "$0"\' "$1" 195>&-', LOCK_LIB, CHECK, GATE);
  assert.equal(row.status, 0, row.stderr);
});

// Each command ends at once without the refusal too (a usage error, an unknown phase, no check of that name), so a
// failing case starts no build.
const ENTRY_POINTS = {
  "build-slot.sh acquire": [path.join(BUILD, "build-slot.sh"), "acquire", "--no-such-option"],
  "build-slot.sh run": [path.join(BUILD, "build-slot.sh"), "run"],
  "xcodebuild-test.sh build": [path.join(BUILD, "xcodebuild-test.sh"), "build"],
  "local-build.sh": [path.join(BUILD, "local-build.sh"), "--phase", "no-such-phase"],
  "local-build.sh --gate": [path.join(BUILD, "local-build.sh"), "--gate", "--phase", "no-such-phase"],
  "run-checks.sh --all": [path.join(VERIFY, "run-checks.sh"), "--all", "--only", "no-such-check"],
};
for (const [name, argv] of Object.entries(ENTRY_POINTS)) {
  test(name + " does not start beside a gate session", async (t) => {
    const s = scratch(t);
    await hold(t, s, "gate-session", "train-c");
    assertRefused(spawnSync("bash", argv, { env: s.env, encoding: "utf8" }), "train-c", s.dir);
  });
}

test("every entry point exports the pass it got, so that its own steps start beside a later gate", (t) => {
  const s = scratch(t);
  for (const [name, argv] of Object.entries(ENTRY_POINTS)) {
    const traced = spawnSync("bash", ["-x", ...argv], { env: s.env, encoding: "utf8" });
    assert.match(traced.stderr, /^\++ PARENTODO_DEV_LOCK_HOLD_PASSED=\d+:[0-9a-f]+\n\++ export PARENTODO_DEV_LOCK_HOLD_PASSED$/m, name);
  }
});

test("check-formal-model.js starts neither the model check nor the trace check beside a gate session", async (t) => {
  const s = scratch(t);
  await hold(t, s, "gate-session", "train-c");
  for (const file of ["gate-hold-check.sh", "flock-unit.sh"]) {
    fs.mkdirSync(path.join(s.dir, "scripts/build/lib"), { recursive: true });
    fs.copyFileSync(path.join(__dirname, file), path.join(s.dir, "scripts/build/lib", file));
  }
  const said = [];
  t.mock.method(console, "error", (line) => said.push(line + "\n"));
  assert.equal(formalModel.main(["--gate"], s.dir, s.env), 3);
  assert.match(said.join(""), refusal("train-c", s.dir));
  assert.equal(formalModel.checkTraces("all", s.dir, s.env).held, said[0].trimEnd());
});

test("what never starts a heavy job is not refused: a slot status, a selector check, a staged check run", async (t) => {
  const s = scratch(t);
  await hold(t, s, "gate-session", "train-c");
  for (const argv of [[path.join(BUILD, "build-slot.sh"), "status"], [path.join(BUILD, "xcodebuild-test.sh"), "--help"], [path.join(VERIFY, "run-checks.sh"), "--staged", "--only", "no-such-check"]]) {
    const r = spawnSync("bash", argv, { env: s.env, encoding: "utf8" });
    assert.notEqual(r.status, 3, argv.join(" ") + ": " + r.stderr);
    assert.doesNotMatch(r.stderr, /GATE-HOLD/);
  }
});
