const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { spawn, spawnSync } = require("node:child_process");
const test = require("node:test");
const { once } = require("node:events");
const { scratchLockScripts } = require("./lib/lock-fixture");

const { gateRunning: HELPER, lib: LOCK_LIB } = scratchLockScripts(test);

// Runs the helper with a ps on PATH that prints the given "pid args" lines, or fails. Like the real ps, the fake lists
// the helper itself (its parent and that one's parent, since $( ) may fork), unless self is false. awkFails puts an awk
// that exits 2 first on PATH. The dev/build lock is a file of this run's own (a merge gate holds the real one while it
// runs this file); holds: the kind of a holder that has that lock while the helper runs, and whose child the helper is.
function withPs(lines, { fail = false, self = true, awkFails = false, holds = null, source = false } = {}) {
  const bin = fs.mkdtempSync(path.join(os.tmpdir(), "gate-running-ps-"));
  const listing = path.join(bin, "listing.txt");
  fs.writeFileSync(listing, lines.map((line) => line + "\n").join(""));
  const selfLines = self ? 'echo "$PPID bash scripts/build/gate-running.sh"; echo "$(/bin/ps -o ppid= -p "$PPID" | tr -d " ") bash scripts/build/gate-running.sh"\n' : "";
  fs.writeFileSync(path.join(bin, "ps"), fail ? "#!/bin/bash\nexit 1\n" : `#!/bin/bash\ncat ${JSON.stringify(listing)}\n${selfLines}`, { mode: 0o755 });
  if (awkFails) fs.writeFileSync(path.join(bin, "awk"), "#!/bin/bash\nexit 2\n", { mode: 0o755 });
  const flags = source ? ["--source"] : [];
  const args = holds ? ["-c", '. "$0"; lock_take "$1" "a holder" && bash "$2" "${@:3}"', LOCK_LIB, holds, HELPER, ...flags] : [HELPER, ...flags];
  const r = spawnSync("bash", args, { encoding: "utf8", env: { ...process.env, PATH: `${bin}:${process.env.PATH}`, PARENTODO_DEV_LOCK_PATH: path.join(bin, "dev-build.lock") } });
  fs.rmSync(bin, { recursive: true, force: true });
  return r;
}

// Lines as ps -axww -o pid= -o args= printed them on the M4 on 2026-11-25.
const GATES = [
  "9453 node scripts/verify/gate-runner.js --base dev/build",
  "9454 /opt/homebrew/Cellar/node/25.2.1/bin/node /Volumes/Build/Worktrees/sync-replay/scripts/verify/gate-runner.js --base dev/build --push",
  "9455 /bin/bash scripts/verify/run-merge-gate.sh --push",
  "9456 /Volumes/Build/Worktrees/sync-replay/scripts/verify/run-merge-gate.sh --base origin/dev/build",
  "9457 bash -o pipefail scripts/verify/run-merge-gate.sh",
  "9458 /bin/bash -p scripts/verify/run-merge-gate.sh --push",
  "9459 /bin/bash -p /Volumes/Build/Worktrees/sync-replay/scripts/verify/run-merge-gate.sh --base dev/build",
];
const NOT_GATES = [
  "8000 /bin/zsh -c cd /Volumes/Build/Worktrees/sync-replay && set -o pipefail && scripts/verify/run-merge-gate.sh --push 2>&1 | tee /Volumes/Build/Work/lanes/gate-m4-sync-replay-024948.log",
  "8001 tee /Volumes/Build/Work/lanes/gate-m4-sync-replay-024948.log",
  "8002 /opt/homebrew/Cellar/node/25.2.1/bin/node --test test/anchor-discovery.test.js scripts/verify/run-merge-gate.test.js scripts/verify/gate-runner.test.js",
  "8003 vim scripts/verify/run-merge-gate.sh",
  "8004 less scripts/verify/gate-runner.js",
  "8005 grep [r]un-merge-gate\\.sh",
  "8006 bash scripts/build/gate-running.sh",
  "8007 node -e require('./scripts/verify/gate-runner.js') scripts/verify/gate-runner.js",
  "8008 node /var/folders/mq/T/gate-runner-abc/run.js",
  "8009 /bin/zsh -c ps ax | grep -q run-merge-gate",
  "8010 node -p require('./scripts/verify/gate-runner.js') scripts/verify/gate-runner.js",
  "8011 bash -p -c scripts/verify/run-merge-gate.sh",
  "8012 node --test scripts/verify/gate-runner.js",
];

// Review r2 finding 6: the documented wait loop must end only on exit 1, so a helper that is not found (127) or
// fails waits on instead of reading as "no gate". The loop is taken from the header as written, with no sleep.
test("the documented wait loop ends only on exit 1", () => {
  const loop = fs.readFileSync(HELPER, "utf8").split("\n").find((line) => line.startsWith("#   until "));
  assert.ok(loop, "the header has no until loop");
  const command = loop.slice(4).replace(/\s+#.*$/, "").replace("sleep 120", ":");
  const repo = fs.mkdtempSync(path.join(os.tmpdir(), "gate-running-loop-"));
  fs.mkdirSync(path.join(repo, "scripts", "build"), { recursive: true });
  const calls = path.join(repo, "calls");
  fs.writeFileSync(path.join(repo, "scripts", "build", "gate-running.sh"),
    `#!/bin/bash\necho x >> ${JSON.stringify(calls)}\nn=$(grep -c . ${JSON.stringify(calls)})\ncase $n in 1) exit 127 ;; 2) exit 2 ;; 3) exit 0 ;; *) exit 1 ;; esac\n`, { mode: 0o755 });
  const r = spawnSync("bash", ["-c", "set -euo pipefail; " + command], { cwd: repo, encoding: "utf8" });
  const count = fs.readFileSync(calls, "utf8").split("\n").filter(Boolean).length;
  fs.rmSync(repo, { recursive: true, force: true });
  assert.equal(r.status, 0, r.stderr);
  assert.equal(count, 4, "the loop ended before the helper said 1");
});

test("each process that executes the gate is a gate, and its pid is printed", () => {
  for (const line of GATES) {
    const r = withPs([...NOT_GATES, line]);
    assert.equal(r.status, 0, line + "\n" + r.stderr);
    assert.equal(r.stdout, line.split(" ")[0] + "\n", line);
  }
});

test("wrappers, editors, test runners and this script that only name the gate files are not gates", () => {
  const r = withPs(NOT_GATES);
  assert.equal(r.status, 1, r.stdout + r.stderr);
  assert.equal(r.stdout, "");
});

// run-merge-gate.sh holds the dev/build lock with kind gate for as long as the gate runs, so the lock answers first: it
// cannot miss a gate the way a process listing can. A push holds the same lock and is not a gate.
test("a gate that holds the dev/build lock is reported from the lock, whatever ps shows", () => {
  for (const options of [{}, { fail: true }, { self: false }]) {
    const r = withPs(NOT_GATES, { ...options, holds: "gate" });
    assert.equal(r.status, 0, JSON.stringify(options) + "\n" + r.stderr);
    assert.equal(r.stdout, r.pid + "\n", JSON.stringify(options));
    assert.equal(r.stderr, "", JSON.stringify(options));
  }
  const session = withPs(NOT_GATES, { holds: "gate-session" });
  assert.equal(session.status, 0, session.stderr);
  assert.equal(session.stdout, session.pid + "\n", "a gate session with no gate run alive is not reported");
  const pushing = withPs(NOT_GATES, { holds: "push" });
  assert.equal(pushing.status, 1, pushing.stdout + pushing.stderr);
  assert.equal(pushing.stdout, "");
  const both = withPs([GATES[0]], { holds: "push" });
  assert.equal(both.status, 0, both.stderr);
  assert.equal(both.stdout, "9453\n", "ps stays the fallback for a gate that does not hold the lock");
});

// The nightly job must not second-guess the lock: a holder that exited can leave a process that inherited the lock fd
// alive (lib/flock-unit.sh), so only a pid from the process listing may be filtered. --source says which one it is.
test("--source prefixes each pid with where it came from, and changes nothing else", () => {
  const lock = withPs(NOT_GATES, { holds: "gate", source: true });
  assert.equal(lock.status, 0, lock.stderr);
  assert.equal(lock.stdout, `lock ${lock.pid}\n`);
  const listing = withPs([GATES[0], GATES[2], ...NOT_GATES], { source: true });
  assert.equal(listing.status, 0, listing.stderr);
  assert.equal(listing.stdout, "ps 9453\nps 9455\n");
  const both = withPs([GATES[0]], { holds: "push", source: true });
  assert.equal(both.stdout, "ps 9453\n", "a push holds the lock and is no gate, so the listing answers");
  const none = withPs(NOT_GATES, { source: true });
  assert.equal(none.status, 1, none.stdout + none.stderr);
  assert.equal(none.stdout, "");
  const unknown = withPs([], { fail: true, source: true });
  assert.equal(unknown.status, 0);
  assert.equal(unknown.stdout, "");
  assert.match(unknown.stderr, /ps failed/);
});

// Exit 1 means "no gate" only after a complete answer. Each unknown state exits 0 with a note and no pid, so the
// documented wait loop keeps waiting (review r1 of fix/gate-running-helper: an awk failure exited 2, an empty listing 1).
test("when the answer is unknown the helper says a gate may run, never that none runs", () => {
  const cases = {
    "ps fails": [[], { fail: true }, /ps failed/],
    "awk fails beside a gate": [[GATES[2]], { awkFails: true }, /a command failed/],
    "ps prints nothing": [[], { self: false }, /lacks this script's own process/],
    "the listing lacks this script": [NOT_GATES, { self: false }, /lacks this script's own process/],
  };
  for (const [name, [lines, options, why]] of Object.entries(cases)) {
    const r = withPs(lines, options);
    assert.equal(r.status, 0, name + "\n" + r.stderr);
    assert.equal(r.stdout, "", name);
    assert.match(r.stderr, /^gate-running: .*, so assume a gate runs, at scripts\/build\/gate-running\.sh:\d+\. Fix: /, name);
    assert.match(r.stderr, why, name);
  }
});

// The trap of 2026-11-25: run-merge-gate.sh execs gate-runner.js, so a gate started without a wrapper that names the
// script has no process that names it. A copy of the two files in a temp checkout stands in for the gate.
test("a gate started straight from a parent that does not name it is found after run-merge-gate.sh execs node", async (t) => {
  const repo = fs.mkdtempSync(path.join(os.tmpdir(), "gate-running-live-"));
  fs.mkdirSync(path.join(repo, "scripts", "verify"), { recursive: true });
  fs.writeFileSync(path.join(repo, "scripts", "verify", "run-merge-gate.sh"), "#!/bin/bash\nexec node scripts/verify/gate-runner.js --base dev/build\n", { mode: 0o755 });
  fs.writeFileSync(path.join(repo, "scripts", "verify", "gate-runner.js"), "process.stdout.write('up\\n'); setTimeout(() => {}, 60000);\n");
  const gate = spawn("scripts/verify/run-merge-gate.sh", [], { cwd: repo, stdio: ["ignore", "pipe", "ignore"] });
  const bystander = spawn("node", ["-e", "setTimeout(() => {}, 60000)", "scripts/verify/gate-runner.js"], { cwd: repo, stdio: "ignore" });
  t.after(() => { gate.kill("SIGKILL"); bystander.kill("SIGKILL"); fs.rmSync(repo, { recursive: true, force: true }); });
  await new Promise((resolve) => gate.stdout.once("data", resolve));
  const r = spawnSync("bash", [HELPER], { encoding: "utf8", env: { ...process.env, PARENTODO_DEV_LOCK_PATH: path.join(repo, "dev-build.lock") } });
  const pids = r.stdout.split("\n").filter(Boolean);
  assert.equal(r.status, 0, r.stderr);
  assert.ok(pids.includes(String(gate.pid)), `gate pid ${gate.pid} not in ${JSON.stringify(pids)}`);
  assert.ok(!pids.includes(String(bystander.pid)), "a node -e process that names gate-runner.js was taken for a gate");
  const old = spawnSync("bash", ["-c", "ps ax | grep '[r]un-merge-gate\\.sh' | grep -F " + repo], { encoding: "utf8" });
  assert.equal(old.stdout, "", "the old check now sees the fake gate, so this test no longer pins the exec trap");
});

test("the gate that holds the lock of this Mac is reported whatever PARENTODO_DEV_LOCK_PATH says", async (t) => {
  const tree = scratchLockScripts(t);
  const noPath = { ...process.env };
  delete noPath.PARENTODO_DEV_LOCK_PATH;
  const gate = spawn("bash", ["-c", '. "$0"; lock_take gate "a gate" && echo held && read -r _', tree.lib], { env: noPath, stdio: ["pipe", "pipe", "inherit"] });
  t.after(() => gate.kill("SIGKILL"));
  await once(gate.stdout, "data");
  for (const env of [noPath, { ...noPath, PARENTODO_DEV_LOCK_PATH: path.join(tree.dir, "mine.lock") }]) {
    const r = spawnSync("bash", [tree.gateRunning], { encoding: "utf8", env });
    assert.equal(r.status, 0, r.stderr);
    assert.equal(r.stdout, gate.pid + "\n", "the gate of this Mac is not the one reported under PARENTODO_DEV_LOCK_PATH=" + (env.PARENTODO_DEV_LOCK_PATH || ""));
  }
});
