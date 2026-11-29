const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { spawn, spawnSync } = require("node:child_process");
const { once } = require("node:events");
const test = require("node:test");
const { sealedEnv } = require("./test-env");
const { scratchLockScripts } = require("./lock-fixture");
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

// The lock scripts for which the lock of this Mac is a file of this test (lock-fixture.js), and an environment that
// names no lock path, as an agent command has it. mine: the lock an attack moves the path to.
function onThisMac(t) {
  const tree = scratchLockScripts(t);
  const env = sealedEnv({ PARENTODO_DEV_LOCK_WAIT_SECONDS: "0" });
  delete env.PARENTODO_DEV_LOCK_PATH;
  return { ...tree, env, mine: path.join(tree.dir, "mine.lock") };
}

// Takes the lock as a process that is no ancestor of the commands under test, and keeps it until the test ends.
async function hold(t, { dir, env, lib = LOCK_LIB }, kind, label) {
  const script = '. "$0"; lock_take "$1" "$2" || exit 1; echo held; exec sleep 600';
  const holder = spawn("bash", ["-c", script, lib, kind, label], { cwd: dir, env, stdio: ["ignore", "pipe", "inherit"] });
  t.after(() => holder.kill("SIGKILL"));
  await once(holder.stdout, "data");
  return holder;
}

function untilEveryProcessHoldingStdoutExits(child) {
  let closed = false;
  child.on("close", () => { closed = true; });
  return async () => {
    try {
      if (!closed) await once(child, "close", { signal: AbortSignal.timeout(300e3) });
    } finally {
      child.stdout.destroy();
    }
  };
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
  for (const env of [s.env, { ...s.env, MERGE_GATE: "true" }]) {
    const row = run(env, '. "$0"; lock_take gate "$2" && bash -c \'bash "$0"\' "$1" 195>&-', LOCK_LIB, CHECK, GATE);
    assert.equal(row.status, 0, row.stderr);
  }
});

test("the gate runs and the landing push of a session start, and a command beside them does not", async (t) => {
  const s = scratch(t);
  await hold(t, s, "gate-session", "train-c");
  // push-std.sh --session: git push holds the member lock, and its pre-push hook drops the lock before it runs the checks.
  const member = '. "$0"; _lock_member=train-c; lock_take push "git push origin lane" && bash -c \'exec 195>&-; bash "$0" && sleep "$1"\' "$1" "$2"';
  const push = run(s.env, member, LOCK_LIB, CHECK, "0");
  assert.equal(push.status, 0, push.stderr);
  const running = spawn("bash", ["-c", member, LOCK_LIB, CHECK, "600"], { env: s.env, stdio: ["ignore", "pipe", "ignore"], detached: true });
  t.after(() => process.kill(-running.pid, "SIGKILL"));
  t.after(untilEveryProcessHoldingStdoutExits(running));
  while (!fs.existsSync(s.env.PARENTODO_DEV_LOCK_PATH + ".session") || !fs.readFileSync(s.env.PARENTODO_DEV_LOCK_PATH + ".session", "utf8").includes("pid=" + running.pid)) await new Promise((r) => setTimeout(r, 50));
  assertRefused(check(s.env), "train-c", s.dir);
});

const ASKS_TWICE = (second = 'bash "$1"') => 'bash "$1"; echo "asked $?"; read -r _; ' + second;
function script(dir, name, body) {
  const file = path.join(fs.mkdtempSync(path.join(dir, "job-")), name);
  fs.mkdirSync(path.dirname(file), { recursive: true });
  fs.writeFileSync(file, body + "\n");
  return file;
}
async function started(t, env, argv) {
  const child = spawn("bash", argv, { env, stdio: ["pipe", "pipe", "pipe"] });
  t.after(() => child.kill("SIGKILL"));
  let stderr = "";
  child.stderr.on("data", (chunk) => { stderr += chunk; });
  const [first] = await once(child.stdout, "data");
  const again = async () => {
    child.stdin.end("\n");
    const [code] = await once(child, "exit");
    return { status: code, stderr };
  };
  return { status: Number(/^asked (\d+)\n$/.exec(String(first))[1]), again };
}
const job = (t, { dir, env }, body = ASKS_TWICE()) => started(t, env, [script(dir, "scripts/build/local-build.sh", body), CHECK]);
// The start time of a process has whole seconds, and a job counts as older only from the second before the holder's.
const nextSecond = () => new Promise((resolve) => setTimeout(resolve, 2100));

test("a job that ran before a gate took the lock keeps starting its own steps, under MERGE_GATE=true and in another zone too", async (t) => {
  const s = scratch(t);
  const innerStep = script(s.dir, "step.sh", 'bash "$1" || exit $?');
  const slot = script(s.dir, "scripts/build/build-slot.sh", "read -r _; bash " + JSON.stringify(script(s.dir, "steps.sh", "bash " + JSON.stringify(innerStep) + ' "$1" || exit $?')) + ' "$1" || exit $?');
  const jobs = {
    running: await job(t, s),
    "in a gate row of its own (MERGE_GATE=true)": await job(t, { ...s, env: { ...s.env, MERGE_GATE: "true" } }),
    "in another zone and language": await job(t, s, ASKS_TWICE('TZ=Asia/Seoul LC_ALL=ko_KR.UTF-8 bash "$1"')),
    "that became build-slot.sh and asks from nested steps": await job(t, s, 'bash "$1"; echo "asked $?"; exec bash ' + JSON.stringify(slot) + ' "$1"'),
  };
  for (const [name, asked] of Object.entries(jobs)) assert.equal(asked.status, 0, name);
  await nextSecond();
  await hold(t, s, "gate", GATE);
  for (const [name, asked] of Object.entries(jobs)) {
    const step = await asked.again();
    assert.equal(step.status, 0, name + ": " + step.stderr);
  }
});

test("a process older than the gate is no job when it only names an entry point, or runs a file of that name elsewhere", async (t) => {
  const s = scratch(t);
  const older = {
    "a shell whose command line names local-build.sh": await started(t, s.env, ["-c", ASKS_TWICE().replaceAll("$1", "$0"), CHECK, "scripts/build/local-build.sh"]),
    "bash /tmp/x/local-build.sh, in no scripts/build folder": await started(t, s.env, [script(s.dir, "local-build.sh", ASKS_TWICE()), CHECK]),
    "bash scripts/review/local-build.sh": await started(t, s.env, [script(s.dir, "scripts/review/local-build.sh", ASKS_TWICE()), CHECK]),
    "an agent session that runs its commands in a child shell": await started(t, s.env, [script(s.dir, "agent-session.sh", ASKS_TWICE('bash -c \'bash "$0"\' "$1"')), CHECK]),
  };
  for (const [name, asked] of Object.entries(older)) assert.equal(asked.status, 0, name);
  await nextSecond();
  await hold(t, s, "gate", GATE);
  for (const [name, asked] of Object.entries(older)) assertRefused(await asked.again(), GATE, s.dir);
});

test("a job that starts after the gate took the lock does not start, whatever it is named", async (t) => {
  const s = scratch(t);
  await hold(t, s, "gate", GATE);
  await nextSecond();
  assertRefused(spawnSync("bash", [script(s.dir, "scripts/build/local-build.sh", 'bash "$1"'), CHECK], { env: s.env, encoding: "utf8" }), GATE, s.dir);
  assertRefused(spawnSync("bash", [script(s.dir, "scripts/verify/run-checks.sh", 'bash "$1"'), CHECK], { env: { ...s.env, MERGE_GATE: "true" }, encoding: "utf8" }), GATE, s.dir);
});

// Lead decision of round 12: a gate that waits for the lock holds nothing yet, and a job that runs is never stopped.
test("a job that started while the gate waited for the lock keeps starting its own steps", async (t) => {
  const s = scratch(t);
  const push = await hold(t, s, "push", "git push origin lane");
  const gate = hold(t, { ...s, env: { ...s.env, PARENTODO_DEV_LOCK_WAIT_SECONDS: "300" } }, "gate", GATE);
  await nextSecond();
  const waitedOut = await job(t, s);
  assert.equal(waitedOut.status, 0, "beside the push, with the gate waiting");
  await nextSecond();
  push.kill("SIGKILL");
  await gate;
  const step = await waitedOut.again();
  assert.equal(step.status, 0, step.stderr);
  assertRefused(spawnSync("bash", [script(s.dir, "scripts/build/local-build.sh", 'bash "$1"'), CHECK], { env: s.env, encoding: "utf8" }), GATE, s.dir);
});

test("a since line rewritten into the future admits no job that started after the gate", async (t) => {
  const s = scratch(t);
  const lock = s.env.PARENTODO_DEV_LOCK_PATH;
  const before = await job(t, s);
  await nextSecond();
  await hold(t, s, "gate", GATE);
  await nextSecond();
  const record = fs.readFileSync(lock, "utf8");
  assert.match(record, /^since=\d+$/m);
  fs.writeFileSync(lock, record.replace(/^since=.*$/m, "since=9999999999"));
  assertRefused(spawnSync("bash", [script(s.dir, "scripts/build/local-build.sh", 'bash "$1"'), CHECK], { env: s.env, encoding: "utf8" }), GATE, s.dir);
  assert.equal((await before.again()).status, 0, "the job that ran before the gate was stopped");
});

test("a record whose holder pid is gone admits no job by its age", async (t) => {
  const s = scratch(t);
  const lock = s.env.PARENTODO_DEV_LOCK_PATH;
  const before = await job(t, s);
  await nextSecond();
  await hold(t, s, "gate", GATE);
  const gone = spawnSync("bash", ["-c", "echo $$"], { encoding: "utf8" }).stdout.trim();
  fs.writeFileSync(lock, fs.readFileSync(lock, "utf8").replace(/^pid=.*$/m, "pid=" + gone));
  assertRefused(await before.again(), GATE, s.dir);
});

test("a lock path of its own does not start a job beside the gate of this Mac, however the command sets it", async (t) => {
  const m = onThisMac(t);
  await hold(t, m, "gate", GATE);
  assertRefused(run(m.env, 'bash "$0"', m.check), GATE, m.dir);
  const setters = {
    "node -e": ["node", "-e", 'process.env.PARENTODO_DEV_LOCK_PATH = process.argv[1]; process.exit(require("node:child_process").spawnSync("bash", [process.argv[2]], { stdio: "inherit" }).status)', m.mine, m.check],
    "perl -e": ["perl", "-e", '$ENV{PARENTODO_DEV_LOCK_PATH} = shift; exec "bash", @ARGV', m.mine, m.check],
    "python3 -c": ["python3", "-c", 'import os, sys; os.environ["PARENTODO_DEV_LOCK_PATH"] = sys.argv[1]; os.execvp("bash", ["bash", sys.argv[2]])', m.mine, m.check],
    "bash -k": ["bash", "-kc", 'bash "$0" PARENTODO_DEV_LOCK_PATH="$1"', m.check, m.mine],
    "export": ["bash", "-c", 'export PARENTODO_DEV_LOCK_PATH="$1"; bash "$0"', m.check, m.mine],
  };
  for (const [how, [program, ...args]] of Object.entries(setters)) {
    const r = spawnSync(program, args, { env: m.env, encoding: "utf8" });
    assert.equal(r.status, 3, how + ": " + r.stdout + r.stderr);
    assert.match(r.stderr, refusal(GATE, m.dir), how);
  }
  const ownGate = run({ ...m.env, PARENTODO_DEV_LOCK_PATH: m.mine }, '. "$0"; lock_take gate "a gate of my own" && bash -c \'bash "$0"\' "$1" 195>&-', m.lib, m.check);
  assertRefused(ownGate, GATE, m.dir);
});

test("a forged pass starts nothing: PARENTODO_DEV_LOCK_HOLD_PASSED and a pass file beside the lock are not read", async (t) => {
  const m = onThisMac(t);
  await hold(t, m, "gate", GATE);
  const forge = script(m.dir, "scripts/verify/run-checks.sh", [
    'at="$(LC_ALL=C TZ=UTC ps -o lstart= -p $$)"',
    '(umask 077; printf "abab %s\\n" "$at" > "$1.hold.$$")',
    'export PARENTODO_DEV_LOCK_HOLD_PASSED="$$:abab"',
    'bash "$2"',
  ].join("\n"));
  assertRefused(spawnSync("bash", [forge, m.thisMac, m.check], { env: m.env, encoding: "utf8" }), GATE, m.dir);
  assertRefused(run({ ...m.env, PARENTODO_DEV_LOCK_HOLD_PASSED: "1" }, 'bash "$0"', m.check), GATE, m.dir);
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
