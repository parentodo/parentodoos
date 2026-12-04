const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const { once } = require("node:events");
const { spawn, spawnSync } = require("node:child_process");
const test = require("node:test");
const { scriptsRoot, LOCK_LIB, PUSH_STD, prePush, hookTree, env, repoWithRemote, output } = require("./git-hooks.fixture.js");
const { fifo, firstText, nudge, told } = require("./lib/test-wait");
const { setLockOfThisMac } = require("./lib/lock-fixture");
const gateStamp = require("../verify/lib/gate-stamp");

// A merge gate row gives its tests MERGE_GATE=true, under which pre-push counts no stamp.
delete process.env.MERGE_GATE;

// A wait that never ends would be a deadlock; it then fails after 10 minutes with the holder's name.
const lockEnv = { ...env, PARENTODO_DEV_LOCK_WAIT_SECONDS: "600" };

// A clone with a lane commit to push and the real hooks beside a stub runner (hookTree). The lock is the fixture's own.
function armed(t) {
  const tree = hookTree(t);
  const fixture = repoWithRemote(t);
  fixture.ok("checkout", "-q", "-b", "lane");
  const lane = fixture.commit("docs/a.md", "a\n", "docs: a");
  fixture.ok("config", "core.hooksPath", tree.hooks);
  const onRemote = () => fixture.ok("ls-remote", "fixture", "refs/heads/lane").split(/\s/)[0];
  return { ...tree, ...fixture, lane, onRemote };
}
const bash = (repo, script, ...args) => spawnSync("bash", ["-c", script, ...args], { cwd: repo, encoding: "utf8", env: lockEnv });
const lockHolder = (repo) => bash(repo, '. "$0"; lock_holder', LOCK_LIB);

// The proof a push must bring is the held lock itself, inherited from push-std.sh or a gate; an open fd alone is not one.
test("pre-push refuses a git push that does not hold the dev/build lock, and names push-std.sh", (t) => {
  const { repo, onRemote, ranModes } = armed(t);
  const cases = {
    "a bare git push": "git push fixture lane",
    "a git push with the lock file open on fd 195 but not locked": 'exec 195>>"$PARENTODO_DEV_LOCK_PATH"; git push fixture lane',
    "a git push beside a gate that holds the lock": '. "$0"; lock_take gate "a gate" && (lock_drop; exec 195>>"$PARENTODO_DEV_LOCK_PATH"; git push fixture lane)',
  };
  for (const [how, script] of Object.entries(cases)) {
    const r = bash(repo, script, LOCK_LIB);
    assert.equal(r.status, 1, how + ": " + output(r));
    assert.match(r.stderr, /^PUSH-LOCK: this push does not hold the dev\/build lock \S+, so it can run beside a merge gate or another push, at scripts\/build\/git-hooks\/pre-push:\d+\. Fix: push with scripts\/build\/push-std\.sh /m, how);
  }
  assert.equal(onRemote(), "");
  assert.deepEqual(ranModes(), [], "a refused push ran the checks");
});

test("push-std.sh pushes through pre-push and frees the lock when git push has ended", (t) => {
  const { repo, lane, onRemote, ranModes } = armed(t);
  const r = bash(repo, '"$0" fixture lane', PUSH_STD);
  assert.equal(r.status, 0, output(r));
  assert.equal(onRemote(), lane);
  assert.equal(ranModes().length, 1, "pre-push did not run the checks once");
  assert.equal(lockHolder(repo).status, 1, "the lock is still held after the push");
});

// In a linked worktree git exports GIT_DIR to the hook; from the main checkout it does not.
test("push-std.sh pushes from a linked worktree through pre-push", (t) => {
  const { repo, ok, lane, onRemote, ranModes } = armed(t);
  const wt = path.join(path.dirname(repo), "wt");
  ok("worktree", "add", "-q", "-b", "other", wt);
  const r = bash(wt, '"$0" fixture lane', PUSH_STD);
  assert.equal(r.status, 0, output(r));
  assert.equal(onRemote(), lane);
  assert.equal(ranModes().length, 1, "pre-push did not run the checks once");
});

// The gate pushes its stamp while it holds the lock (run-merge-gate.sh --push): no second take, so no deadlock.
test("push-std.sh started by a holder of the lock pushes at once and leaves the lock with that holder", (t) => {
  const { repo, lane, onRemote } = armed(t);
  const r = bash(repo, '. "$0"; lock_take gate "a gate" && "$1" fixture lane && lock_holder', LOCK_LIB, PUSH_STD);
  assert.equal(r.status, 0, output(r));
  assert.equal(onRemote(), lane);
  assert.match(r.stdout, /^kind=gate$/m);
});

// The kernel lock lives as long as git push does.
test("the lock stays held while git push runs after the caller of push-std.sh was killed", async (t) => {
  const { repo, hooks, lane, onRemote } = armed(t);
  const up = fifo(path.dirname(repo), "up");
  const go = fifo(path.dirname(repo), "go");
  // A runner that says it started and then waits, so git push still runs when its caller dies.
  const runner = path.join(hooks, "../../verify/run-checks.sh");
  fs.rmSync(runner);
  fs.writeFileSync(runner, "#!/usr/bin/env bash\necho up > " + JSON.stringify(up) + "\nread -r _ < " + JSON.stringify(go) + "\n", { mode: 0o755 });
  const caller = spawn("bash", ["-c", '"$0" fixture lane; echo "the caller outlived the push"', PUSH_STD], { cwd: repo, env: lockEnv, stdio: "ignore" });
  try {
    const gone = once(caller, "exit");
    await told(caller, up);
    caller.kill("SIGKILL");
    await gone;
    const held = lockHolder(repo);
    assert.equal(held.status, 0, "the lock is free while git push still runs");
    assert.match(held.stdout, /^kind=push$/m);
    assert.equal(onRemote(), "", "the push ended before its checks did");
  } finally {
    assert.equal(nudge(go, "\n"), true, "the pre-push run of the orphaned git push is gone");
  }
  // The next taker gets the lock only when that git push has ended.
  const next = bash(repo, '. "$0"; lock_take push "the next push"', LOCK_LIB);
  assert.equal(next.status, 0, next.stderr);
  assert.equal(onRemote(), lane);
});

test("the lock stays held for the whole of a slow git push: a second push waits, and one that gives up pushes nothing", async (t) => {
  const { repo, lane, ok } = armed(t);
  const up = fifo(path.dirname(repo), "up");
  const go = fifo(path.dirname(repo), "go");
  fs.writeFileSync(path.join(path.dirname(repo), "origin.git/hooks/pre-receive"),
    "#!/bin/bash\ngrep -q refs/heads/slow || exit 0\necho up > " + JSON.stringify(up) + "\nread -r _ < " + JSON.stringify(go) + "\n", { mode: 0o755 });
  const tip = (branch) => ok("ls-remote", "fixture", "refs/heads/" + branch).split(/\s/)[0];
  const push = (branch) => spawn("bash", [PUSH_STD, "fixture", "lane:refs/heads/" + branch], { cwd: repo, env: lockEnv, stdio: ["ignore", "ignore", "pipe"] });
  const slow = push("slow");
  let second;
  try {
    const slowEnd = once(slow, "exit");
    await told(slow, up);
    second = push("second");
    const secondEnd = once(second, "exit");
    assert.match(await firstText(second, second.stderr), new RegExp("waits for \\S+, held by pid " + slow.pid + " \\(kind push, "));
    const impatient = spawnSync("bash", [PUSH_STD, "fixture", "lane:refs/heads/impatient"], { cwd: repo, encoding: "utf8", env: { ...lockEnv, PARENTODO_DEV_LOCK_WAIT_SECONDS: "0" } });
    assert.equal(impatient.status, 2, output(impatient));
    assert.match(impatient.stderr, /gave up after 0s: \S+ is still held by pid \d+ \(kind push, /);
    assert.match(lockHolder(repo).stdout, new RegExp("^pid=" + slow.pid + "$", "m"), "the slow push lost the lock while it still ran");
    assert.deepEqual([tip("slow"), tip("second"), tip("impatient")], ["", "", ""], "a push got to the remote beside the slow one");
    assert.equal(nudge(go, "\n"), true, "the slow push is gone");
    assert.deepEqual([(await slowEnd)[0], (await secondEnd)[0]], [0, 0]);
  } finally {
    nudge(go, "\n");
    slow.kill("SIGKILL");
    if (second) second.kill("SIGKILL");
  }
  assert.deepEqual([tip("slow"), tip("second"), tip("impatient")], [lane, lane, ""]);
  assert.equal(lockHolder(repo).status, 1, "the lock is still held after both pushes");
});

// Measured before push-std.sh was built on it (git 2.50.1 on opti, 2.54.0 on the M4): --local reads one file, the
// config of the clone. The control rows show that the same environment does change what git itself uses.
const EVIL_CONFIG = {
  "GIT_CONFIG_COUNT, KEY and VALUE": (folder) => ({ GIT_CONFIG_COUNT: "1", GIT_CONFIG_KEY_0: "core.hooksPath", GIT_CONFIG_VALUE_0: folder }),
  GIT_CONFIG_PARAMETERS: (folder) => ({ GIT_CONFIG_PARAMETERS: "'core.hooksPath'='" + folder + "'" }),
  GIT_CONFIG_GLOBAL: (folder, file) => ({ GIT_CONFIG_GLOBAL: file }),
  GIT_CONFIG_SYSTEM: (folder, file) => ({ GIT_CONFIG_SYSTEM: file, GIT_CONFIG_NOSYSTEM: "0" }),
  "all of them": (folder, file) => ({ GIT_CONFIG_COUNT: "1", GIT_CONFIG_KEY_0: "core.hooksPath", GIT_CONFIG_VALUE_0: folder, GIT_CONFIG_PARAMETERS: "'core.hooksPath'='" + folder + "'", GIT_CONFIG_GLOBAL: file, GIT_CONFIG_SYSTEM: file, GIT_CONFIG_NOSYSTEM: "0" }),
};
function evilConfig(repo) {
  const folder = path.join(path.dirname(repo), "no-hooks");
  const file = path.join(path.dirname(repo), "evil.gitconfig");
  fs.mkdirSync(folder);
  fs.writeFileSync(file, "[core]\n\thooksPath = " + folder + "\n");
  return { folder, file };
}

test("git config --local --get core.hooksPath reads the config file of the clone, whatever git config the environment carries", (t) => {
  const { repo, hooks, ok } = armed(t);
  const { folder, file } = evilConfig(repo);
  const read = (extra, ...flags) => spawnSync("git", ["config", ...flags, "--get", "core.hooksPath"], { cwd: repo, encoding: "utf8", env: { ...env, ...extra } });
  for (const [name, set] of Object.entries(EVIL_CONFIG)) {
    const local = read(set(folder, file), "--local");
    assert.deepEqual([local.status, local.stdout], [0, hooks + "\n"], name);
  }
  for (const name of ["GIT_CONFIG_COUNT, KEY and VALUE", "GIT_CONFIG_PARAMETERS"]) assert.equal(read(EVIL_CONFIG[name](folder, file)).stdout, folder + "\n", "control, " + name + ": git itself uses the folder from the environment");
  // GIT_CONFIG names the file of a git config call that names none. With --local git refuses the call.
  const legacy = read({ GIT_CONFIG: file }, "--local");
  assert.deepEqual([legacy.status, legacy.stdout], [129, ""], legacy.stderr);
  ok("config", "--unset", "core.hooksPath");
  for (const [name, set] of Object.entries(EVIL_CONFIG)) {
    const local = read(set(folder, file), "--local");
    assert.deepEqual([local.status, local.stdout], [1, ""], name + ", no hooks folder in the config of the clone");
  }
  for (const name of ["GIT_CONFIG_GLOBAL", "GIT_CONFIG_SYSTEM"]) assert.equal(read(EVIL_CONFIG[name](folder, file)).stdout, folder + "\n", "control, " + name + ": git itself uses the folder from the environment");
});

// git config in the environment names more than the hooks folder, a remote and the
// helper that sends it included, and the Bash guard sees agent commands only. So push-std.sh refuses it, set or empty.
const ENV_REFUSED = (name) => new RegExp("^push-std: " + name + " is set in the environment, and git takes the repository, the worktree or the config of this push from it, at scripts/build/push-std\\.sh:\\d+\\. Fix: unset " + name + ", cd into the worktree you push from, then push again\\.\n$");

test("push-std.sh refuses git config that comes in its environment, set or empty, before it takes the lock", (t) => {
  const { repo, onRemote, ranModes } = armed(t);
  const { folder, file } = evilConfig(repo);
  const rows = [];
  for (const name of ["GIT_CONFIG_COUNT", "GIT_CONFIG_KEY_0", "GIT_CONFIG_VALUE_0", "GIT_CONFIG_KEY_7", "GIT_CONFIG_VALUE_7", "GIT_CONFIG_PARAMETERS", "GIT_CONFIG_GLOBAL", "GIT_CONFIG_SYSTEM", "GIT_CONFIG_NOSYSTEM"]) {
    for (const value of ["1", ""]) rows.push([name + "=" + value, name, { [name]: value }]);
  }
  for (const [label, set] of Object.entries(EVIL_CONFIG)) rows.push([label, "GIT_CONFIG_[A-Z0-9_]+", set(folder, file)]);
  for (const [label, name, extra] of rows) {
    const r = spawnSync("bash", [PUSH_STD, "fixture", "lane"], { cwd: repo, encoding: "utf8", env: { ...lockEnv, ...extra } });
    assert.equal(r.status, 2, label + ": " + output(r));
    assert.match(r.stderr, ENV_REFUSED(name), label);
  }
  const keyword = spawnSync("bash", ["-kc", '"$0" fixture lane GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=core.hooksPath GIT_CONFIG_VALUE_0="$1"', PUSH_STD, folder], { cwd: repo, encoding: "utf8", env: lockEnv });
  assert.equal(keyword.status, 2, "bash -k: " + output(keyword));
  assert.match(keyword.stderr, ENV_REFUSED("GIT_CONFIG_COUNT"), "bash -k");
  assert.equal(onRemote(), "", "a push went out");
  assert.deepEqual(ranModes(), [], "a refused push ran the checks");
  assert.equal(lockHolder(repo).status, 1, "a refused push holds the lock");
});

test("push-std.sh refuses a clone whose config names no hooks folder, before it takes the lock, and takes none from the environment", (t) => {
  const { repo, ok, onRemote } = armed(t);
  const { folder, file } = evilConfig(repo);
  ok("config", "--unset", "core.hooksPath");
  const rows = [
    ["no git config in the environment", {}, /^push-std: the config file of this clone names no hooks folder \(core\.hooksPath\), so the push would run no check, at scripts\/build\/push-std\.sh:\d+\. Fix: scripts\/install-git-hooks\.sh, then push again\.\n$/],
    ["GIT_CONFIG_GLOBAL", EVIL_CONFIG.GIT_CONFIG_GLOBAL(folder, file), ENV_REFUSED("GIT_CONFIG_GLOBAL")],
    ["GIT_CONFIG_COUNT", EVIL_CONFIG["GIT_CONFIG_COUNT, KEY and VALUE"](folder, file), ENV_REFUSED("GIT_CONFIG_COUNT")],
  ];
  for (const [name, extra, says] of rows) {
    const r = spawnSync("bash", [PUSH_STD, "fixture", "lane"], { cwd: repo, encoding: "utf8", env: { ...lockEnv, ...extra } });
    assert.equal(r.status, 2, name + ": " + output(r));
    assert.match(r.stderr, says, name);
  }
  assert.equal(onRemote(), "");
  assert.equal(lockHolder(repo).status, 1, "a refused push holds the lock");
});

test("push-std.sh refuses GIT_DIR, GIT_WORK_TREE, GIT_COMMON_DIR and GIT_CONFIG in its environment, before it takes the lock", (t) => {
  const { repo, onRemote } = armed(t);
  for (const [name, value] of Object.entries({ GIT_DIR: path.join(repo, ".git"), GIT_WORK_TREE: repo, GIT_COMMON_DIR: path.join(repo, ".git"), GIT_CONFIG: path.join(repo, ".git/config") })) {
    for (const set of [value, ""]) {
      const r = spawnSync("bash", [PUSH_STD, "fixture", "lane"], { cwd: repo, encoding: "utf8", env: { ...lockEnv, [name]: set } });
      assert.equal(r.status, 2, name + "=" + set + ": " + output(r));
      assert.match(r.stderr, ENV_REFUSED(name), name);
    }
  }
  assert.equal(onRemote(), "");
  assert.equal(lockHolder(repo).status, 1, "a refused push holds the lock");
});

test("push-std.sh refuses its environment and a clone with no hooks folder while a gate holds the lock, without waiting for it", async (t) => {
  const { repo, ok, onRemote } = armed(t);
  const up = fifo(path.dirname(repo), "up");
  const go = fifo(path.dirname(repo), "go");
  const gate = spawn("bash", ["-c", '. "$0"; lock_take gate "a gate" && echo up > "$1" && read -r _ < "$2"', LOCK_LIB, up, go], { cwd: repo, env: lockEnv, stdio: "ignore", detached: true });
  const ended = once(gate, "exit");
  t.after(() => { try { process.kill(-gate.pid, "SIGKILL"); } catch {} });
  await told(gate, up);
  const impatient = { ...lockEnv, PARENTODO_DEV_LOCK_WAIT_SECONDS: "0" };
  const push = (extra) => spawnSync("bash", [PUSH_STD, "fixture", "lane"], { cwd: repo, encoding: "utf8", env: { ...impatient, ...extra } });
  for (const [name, value] of [["GIT_CONFIG_COUNT", "1"], ["GIT_CONFIG_NOSYSTEM", ""], ["GIT_DIR", path.join(repo, ".git")]]) {
    const r = push({ [name]: value });
    assert.equal(r.status, 2, name + ": " + output(r));
    assert.match(r.stderr, ENV_REFUSED(name), name);
  }
  ok("config", "--unset", "core.hooksPath");
  const r = push({});
  assert.equal(r.status, 2, output(r));
  assert.match(r.stderr, /^push-std: the config file of this clone names no hooks folder \(core\.hooksPath\)/);
  assert.match(lockHolder(repo).stdout, new RegExp("^pid=" + gate.pid + "$", "m"), "the gate lost the lock");
  assert.equal(onRemote(), "");
  assert.equal(nudge(go, "\n"), true, "the gate is gone");
  assert.equal((await ended)[0], 0);
});

test("pre-push refuses a merge-gate stamp unless the push holds the lock with kind gate", (t) => {
  const { repo, ok, ranModes } = armed(t);
  const ref = "refs/gates/full/" + ok("rev-parse", "HEAD^{tree}");
  const stamps = () => ok("ls-remote", "fixture", "refs/gates/*", "refs/Gates/*");
  const byHand = (spec) => {
    const r = bash(repo, '"$0" fixture "$1"', PUSH_STD, spec);
    assert.equal(r.status, 1, spec + ": " + output(r));
    assert.match(r.stderr, /^PUSH-STAMP: this push writes the merge-gate stamp refs\/gates\/full\/[0-9a-f]+ on fixture, and no merge gate started it \(the dev\/build lock is held with kind push\), .* at refs\/gates\/full\/[0-9a-f]+\.\nFix: .*scripts\/verify\/run-merge-gate\.sh --push/im, spec);
  };
  byHand("HEAD:" + ref);
  byHand("HEAD:" + ref.replace("gates", "Gates"));
  assert.equal(stamps(), "");
  assert.deepEqual(ranModes(), [], "a refused push ran the checks");
  // Review of gate-no-stamp, N2: the kind is what the taker wrote, so a lock taken by hand sent any commit as a stamp.
  const underGate = (spec) => bash(repo, '. "$0"; lock_take gate "a gate" && "$1" fixture "$2"', LOCK_LIB, PUSH_STD, spec);
  const design = ref.replace("/full/", "/design/");
  assert.ok(gateStamp.write(repo, design));
  for (const spec of ["HEAD:" + ref, design + ":" + ref, design + ":" + design.replace("gates", "Gates")]) {
    const forged = underGate(spec);
    assert.equal(forged.status, 1, spec + ": " + output(forged));
    assert.match(forged.stderr, /^PUSH-STAMP: this push writes refs\/gates\/\S+ on fixture, and what it sends \([0-9a-f]{12}\) is no stamp that a merge gate recorded under that name, .* at refs\/gates\/\S+\.\nFix: .*scripts\/verify\/run-merge-gate\.sh --push/im, spec);
  }
  assert.equal(stamps(), "");
});

// A lock taken by hand writes kind=gate too, so the stamp check must ask ps for a live run-merge-gate.sh, not trust kind.
test("pre-push refuses a stamp under a lock taken by hand though its kind says gate", (t) => {
  const { repo, ok } = armed(t);
  const ref = "refs/gates/full/" + ok("rev-parse", "HEAD^{tree}");
  const stamps = () => ok("ls-remote", "fixture", "refs/gates/*");
  const tag = gateStamp.write(repo, ref);
  const handTaken = bash(repo, '. "$0"; lock_take gate "a gate" && "$1" fixture "$2"', LOCK_LIB, PUSH_STD, ref + ":" + ref);
  assert.equal(handTaken.status, 1, output(handTaken));
  assert.match(handTaken.stderr, /^PUSH-STAMP: this push writes refs\/gates\/\S+ on fixture, and the dev\/build lock is held with kind gate by a process that is not a merge gate \(no live run-merge-gate\.sh holds it\), .* at refs\/gates\/\S+\.\nFix: .*scripts\/verify\/run-merge-gate\.sh --push/im);
  assert.equal(stamps(), "");
  // A bash -c wearing the gate's argv0 is still no gate: the check reads the command line, not the name.
  const spoof = bash(repo, '. "$0"; lock_take gate spoof && exec -a "bash scripts/verify/run-merge-gate.sh" bash -c ":; bash \\"$1\\" fixture \\"$2\\"" _ "$1" "$2"', LOCK_LIB, PUSH_STD, ref + ":" + ref);
  assert.equal(spoof.status, 1, output(spoof));
  assert.match(spoof.stderr, /^PUSH-STAMP: .*not a merge gate/m);
  assert.equal(stamps(), "");
  // A process running scripts/verify/run-merge-gate.sh holds the lock: that is a gate, and the stamp goes out. Run it
  // through its shebang, as the real gate is (ps then shows /bin/bash), not as "bash <path>".
  const stub = path.join(repo, "scripts/verify/run-merge-gate.sh");
  fs.mkdirSync(path.dirname(stub), { recursive: true });
  fs.writeFileSync(stub, ["#!/bin/bash", '. ' + JSON.stringify(LOCK_LIB), 'lock_take gate "run-merge-gate.sh --base dev/build" || exit 2', "bash " + JSON.stringify(PUSH_STD) + ' fixture "$1"', ""].join("\n"), { mode: 0o755 });
  const gate = spawnSync(stub, [ref + ":" + ref], { cwd: repo, encoding: "utf8", env: lockEnv });
  assert.equal(gate.status, 0, output(gate));
  const sent = tag + "\t" + ref + "\n" + ok("rev-parse", "HEAD") + "\t" + ref + "^{}";
  assert.equal(stamps(), sent);
  // A push by hand still deletes no stamp.
  const del = bash(repo, '"$0" fixture ":$1"', PUSH_STD, ref);
  assert.equal(del.status, 1, output(del));
  assert.match(del.stderr, /^PUSH-STAMP: .*held with kind push/m);
  assert.equal(stamps(), sent, "a push by hand deleted the stamp");
});

// PARENTODO_DEV_LOCK_PATH gives a push a lock of its own (attack: a push to origin beside a gate, also with /dev/null).
test("pre-push refuses a moved lock unless the push goes to a folder of this Mac", (t) => {
  const { repo, hooks } = armed(t);
  const bare = path.join(path.dirname(repo), "origin.git");
  // A folder under the clone with the name of the URL made the remote pass as a folder of this Mac.
  for (const named of ["https:/github.com/parentodo/parentodoos.git", "git@github.com:parentodo/parentodoos.git", "file:/relative"]) fs.mkdirSync(path.join(repo, named), { recursive: true });
  for (const url of ["https://github.com/parentodo/parentodoos.git", "git@github.com:parentodo/parentodoos.git", "file://file:/relative", "file:///no/such/folder", ""]) {
    const r = prePush(hooks, repo, "", url);
    assert.equal(r.status, 1, url + ": " + output(r));
    assert.match(r.stderr, /^PUSH-LOCK: PARENTODO_DEV_LOCK_PATH moves the dev\/build lock to \S+, and this push goes to '[^']*', which is not a folder on this Mac, .* at scripts\/build\/git-hooks\/pre-push:\d+\. Fix: unset PARENTODO_DEV_LOCK_PATH, /, url);
  }
  for (const url of [bare, "file://" + bare]) {
    const r = prePush(hooks, repo, "", url);
    assert.equal(r.status, 0, url + ": " + output(r));
  }
});

test("pre-push refuses a push under a moved lock into the clone itself, by any of its folders", (t) => {
  const { repo, hooks, lane, ok } = armed(t);
  const wt = path.join(path.dirname(repo), "wt");
  ok("worktree", "add", "-q", "-b", "other", wt);
  const input = "refs/heads/lane " + lane + " refs/heads/dev/build " + ok("rev-parse", "dev/build") + "\n";
  for (const url of [repo, "file://" + repo, path.join(repo, ".git"), wt]) {
    const r = prePush(hooks, repo, input, url);
    assert.equal(r.status, 1, url + ": " + output(r));
    assert.match(r.stderr, /^PUSH-LOCK: PARENTODO_DEV_LOCK_PATH moves the dev\/build lock to \S+, and this push goes into this clone itself \('[^']*'\), so it can move the local dev\/build or main beside a merge gate, at scripts\/build\/git-hooks\/pre-push:\d+\. Fix: unset PARENTODO_DEV_LOCK_PATH, /, url);
  }
});

// Without lock_drop in pre-push, anything a check starts and leaves behind keeps the lock after the push.
test("a process the pre-push checks leave behind does not hold the lock after the push", (t) => {
  const { repo, hooks, lane, onRemote } = armed(t);
  const pidFile = path.join(path.dirname(repo), "left.pid");
  const runner = path.join(hooks, "../../verify/run-checks.sh");
  fs.rmSync(runner);
  fs.writeFileSync(runner, "#!/usr/bin/env bash\nsleep 600 </dev/null >/dev/null 2>&1 &\necho $! > " + JSON.stringify(pidFile) + "\n", { mode: 0o755 });
  const r = bash(repo, '"$0" fixture lane', PUSH_STD);
  const leftPid = Number(fs.readFileSync(pidFile, "utf8"));
  t.after(() => process.kill(leftPid, "SIGKILL"));
  assert.equal(r.status, 0, output(r));
  assert.equal(onRemote(), lane);
  assert.doesNotThrow(() => process.kill(leftPid, 0), "the process the checks left behind is gone, so it proves nothing");
  assert.equal(lockHolder(repo).status, 1, "a process the checks left behind holds the lock after the push");
});

test("push-std.sh refuses --no-verify before it takes the lock", (t) => {
  const { repo, onRemote } = armed(t);
  for (const flag of ["--no-verify", "--no-ver"]) {
    const r = bash(repo, '"$0" fixture "$1" lane', PUSH_STD, flag);
    assert.equal(r.status, 2, flag + ": " + output(r));
    assert.match(r.stderr, /^push-std: --no-ver\S* skips the git hooks, .* at scripts\/build\/push-std\.sh:\d+\. Fix: /, flag);
  }
  assert.equal(onRemote(), "");
  assert.equal(lockHolder(repo).status, 1, "a refused push holds the lock");
});

// Only the lead pushes dev/build and main. git resolves every form of a refspec before pre-push reads it, so the hook
// judges the remote ref. The fixture remote is exempt, so these pushes go to the same bare repo under other names.
function withRemotes(t) {
  const fixture = armed(t);
  const url = fixture.ok("remote", "get-url", "fixture");
  for (const name of ["origin", "upstream"]) fixture.ok("remote", "add", name, url);
  const tip = (branch) => fixture.ok("ls-remote", url, "refs/heads/" + branch).split(/\s/)[0];
  return { ...fixture, url, tip };
}
const LEAD_ONLY = /^PUSH-LEAD: this push writes (dev\/build|main) on \S+, and only the lead pushes dev\/build and main; .* at refs\/heads\/\1\.\nFix: .*hand the lane to the lead\. .*scripts\/build\/push-std\.sh --lead-dev-build /m;

test("pre-push refuses a push to dev/build or main on every remote, in every form of the refspec", (t) => {
  const { repo, ok, commitNoHooks, url, tip, ranModes } = withRemotes(t);
  const before = tip("dev/build");
  const refuse = (...args) => {
    const r = bash(repo, '"$0" "$@"', PUSH_STD, ...args);
    assert.equal(r.status, 1, args.join(" ") + ": " + output(r));
    assert.match(r.stderr, LEAD_ONLY, args.join(" "));
  };
  for (const args of [["origin", "lane:dev/build"], ["origin", "HEAD:refs/heads/dev/build"], ["origin", "+refs/heads/lane:dev/build"], ["origin", ":dev/build"],
    ["origin", "lane:main"], ["origin", "lane", "HEAD:refs/heads/main"], ["upstream", "lane:dev/build"], [url, "lane:dev/build"]]) refuse(...args);
  assert.deepEqual(ranModes(), [], "a refused push ran the checks");
  ok("checkout", "-q", "dev/build");
  commitNoHooks("docs/landed.md", "landed\n", "docs: landed");
  const committed = ranModes();
  for (const args of [["origin", "HEAD"], ["origin", "dev/build"], ["-u", "origin", "dev/build"], ["--all", "origin"]]) refuse(...args);
  assert.equal(tip("dev/build"), before);
  assert.equal(tip("main"), "");
  assert.deepEqual(ranModes(), committed, "a refused push ran the checks");
});

// A lock library that says the push holds the lock whose record this file names, so a hook run with no lock path of its own
// never opens the lock file of this Mac. The record is written into the stub because clean_env drops a caller's names.
function stubHeldLock(hooks, record) {
  fs.writeFileSync(record, "pid=1\nkind=push\n");
  fs.writeFileSync(path.join(hooks, "../lib/flock-unit.sh"), "lock_path() { echo '" + record + "'; }\nlock_checked() { :; }\nlock_adopt_member() { :; }\nlock_mine() { :; }\nlock_drop() { :; }\ngit_programs_moved() { return 1; }\n");
}

test("a remote named fixture takes dev/build without the lead only under a lock path of the test's own", (t) => {
  const { repo, hooks, lane, ok } = armed(t);
  const record = path.join(path.dirname(repo), "held.lock");
  stubHeldLock(hooks, record);
  const url = ok("remote", "get-url", "fixture");
  const input = "refs/heads/lane " + lane + " refs/heads/dev/build " + ok("ls-remote", "fixture", "refs/heads/dev/build").split(/\s/)[0] + "\n";
  const hook = (lockPath) => {
    const hookEnv = { ...env, PARENTODO_DEV_LOCK_PATH: lockPath };
    if (!lockPath) delete hookEnv.PARENTODO_DEV_LOCK_PATH;
    return spawnSync("bash", [path.join(hooks, "pre-push"), "fixture", url], { cwd: repo, encoding: "utf8", env: hookEnv, input });
  };
  const onRealLock = hook("");
  assert.equal(onRealLock.status, 1, output(onRealLock));
  assert.match(onRealLock.stderr, LEAD_ONLY);
  assert.doesNotMatch(hook(record).stderr, /PUSH-LEAD/);
});

test("a mirror push is refused: it writes every branch of the remote", (t) => {
  const { repo, ok, tip } = withRemotes(t);
  for (const flag of ["--mirror", "--mir"]) {
    const r = bash(repo, '"$0" "$1" origin', PUSH_STD, flag);
    assert.equal(r.status, 2, flag + ": " + output(r));
    assert.match(r.stderr, /^push-std: --mir\S* sends every ref of this clone and deletes the others on the remote, dev\/build and main too, .* at scripts\/build\/push-std\.sh:\d+\. Fix: /, flag);
  }
  ok("config", "remote.origin.mirror", "true");
  const configured = bash(repo, '"$0" origin', PUSH_STD);
  assert.equal(configured.status, 1, output(configured));
  assert.match(configured.stderr, /^PUSH-LEAD: the remote origin is set up as a mirror \(remote\.origin\.mirror\), .* at scripts\/build\/git-hooks\/pre-push:\d+\. Fix: git config --unset remote\.origin\.mirror/m);
  assert.equal(tip("lane"), "");
});

test("push-std.sh --lead-dev-build sends dev/build only when its commit id is the pushed commit and the local dev/build", (t) => {
  const { repo, ok, commitNoHooks, lane, tip, ranModes } = withRemotes(t);
  ok("checkout", "-q", "dev/build");
  const before = ok("rev-parse", "HEAD");
  const landed = commitNoHooks("docs/landed.md", "landed\n", "docs: landed");
  const committed = ranModes();
  const lead = (id, ...args) => bash(repo, '"$0" --lead-dev-build "$@"', PUSH_STD, id, ...args);
  const mismatch = /^PUSH-LEAD: --lead-dev-build names \S+, but this push sends [0-9a-f]{12} to dev\/build on origin and the local dev\/build is at [0-9a-f]{12}; .* at refs\/heads\/dev\/build\.\nFix: /m;
  for (const [id, ...args] of [[before, "origin", "dev/build"], [landed.slice(0, 12), "origin", "dev/build"], [lane, "origin", "lane:dev/build"], [landed, "origin", "lane:dev/build"]]) {
    const r = lead(id, ...args);
    assert.equal(r.status, 1, id + " " + args.join(" ") + ": " + output(r));
    assert.match(r.stderr, mismatch, id + " " + args.join(" "));
  }
  const inherited = spawnSync("bash", [PUSH_STD, "origin", "dev/build"], { cwd: repo, encoding: "utf8", env: { ...lockEnv, PARENTODO_DEV_LOCK_LEAD_PUSH: landed } });
  const byHand = bash(repo, '. "$0"; lock_take push "a lock taken by hand" && PARENTODO_DEV_LOCK_LEAD_PUSH="$1" git push origin dev/build', LOCK_LIB, landed);
  for (const r of [inherited, byHand]) {
    assert.equal(r.status, 1, output(r));
    assert.match(r.stderr, LEAD_ONLY);
  }
  const underGate = bash(repo, '. "$0"; lock_take gate "a gate" && "$1" --lead-dev-build "$2" origin dev/build', LOCK_LIB, PUSH_STD, landed);
  assert.equal(underGate.status, 2, output(underGate));
  assert.match(underGate.stderr, /^push-std: --lead-dev-build runs under a lock that this push did not take, .* at scripts\/build\/push-std\.sh:\d+\. Fix: /m);
  assert.equal(tip("dev/build"), before);
  assert.deepEqual(ranModes(), committed, "a refused push ran the checks");
  const pushed = lead(landed, "origin", "dev/build");
  assert.equal(pushed.status, 0, output(pushed));
  assert.equal(tip("dev/build"), landed);
  assert.equal(ranModes().length, committed.length + 1, "pre-push did not run the checks once");
  const main = lead(landed, "origin", "dev/build:main");
  assert.equal(main.status, 1, output(main));
  assert.match(main.stderr, /^PUSH-RELEASE: this push writes main on origin, and main takes a release only: PARENTODO_RELEASE=1/m);
  assert.equal(tip("main"), "");
});

function onThisMac(t) {
  const fixture = armed(t);
  const dir = path.dirname(fixture.repo);
  const lib = path.join(fixture.hooks, "../lib/flock-unit.sh");
  setLockOfThisMac(lib, path.join(dir, "this-mac.lock"));
  const pushStd = path.join(fixture.hooks, "../push-std.sh");
  fs.copyFileSync(PUSH_STD, pushStd);
  const noPath = { ...lockEnv };
  delete noPath.PARENTODO_DEV_LOCK_PATH;
  const hold = async (kind) => {
    const holder = spawn("bash", ["-c", '. "$0"; lock_take "$1" "the $1 of this Mac" && echo held && read -r _', lib, kind], { cwd: dir, env: noPath, stdio: ["pipe", "pipe", "inherit"] });
    t.after(() => holder.kill("SIGKILL"));
    assert.equal(await firstText(holder, holder.stdout), "held\n");
    const gone = once(holder, "exit");
    return () => { holder.stdin.end(); return gone; };
  };
  const tip = (branch) => fixture.ok("ls-remote", "fixture", "refs/heads/" + branch).split(/\s/)[0];
  return { ...fixture, lib, pushStd, noPath, hold, tip };
}

test("a push under a lock path of its own does not run beside the gate or the gate session that holds the lock of this Mac", async (t) => {
  const m = onThisMac(t);
  const push = (branch) => spawnSync("bash", [m.pushStd, "fixture", "lane:refs/heads/" + branch], { cwd: m.repo, encoding: "utf8", env: lockEnv });
  for (const kind of ["gate", "gate-session"]) {
    const release = await m.hold(kind);
    const r = push("beside-" + kind);
    assert.equal(r.status, 1, kind + ": " + output(r));
    assert.match(r.stderr, /^PUSH-LOCK: PARENTODO_DEV_LOCK_PATH moves the dev\/build lock to \S+, and a merge gate that did not start this push holds the lock of this Mac, so the push would run beside that gate, at scripts\/build\/git-hooks\/pre-push:\d+\. Fix: wait until scripts\/build\/gate-running\.sh exits 1, then push again\./m, kind);
    assert.match(r.stderr, new RegExp("^GATE-HOLD: a merge gate session the " + kind + " of this Mac holds the M4 ", "m"), kind);
    assert.equal(m.tip("beside-" + kind), "", kind);
    await release();
  }
  assert.deepEqual(m.ranModes(), [], "a refused push ran the checks");
  const release = await m.hold("push");
  const besidePush = push("beside-push");
  assert.equal(besidePush.status, 0, "another push holds the lock of this Mac: " + output(besidePush));
  await release();
  const gap = push("gap");
  assert.equal(gap.status, 0, "nobody holds the lock of this Mac: " + output(gap));
  const row = spawnSync("bash", ["-c", '. "$0"; lock_take gate "the gate of this Mac" && PARENTODO_DEV_LOCK_PATH="$2" bash "$1" fixture lane:refs/heads/row', m.lib, m.pushStd, lockEnv.PARENTODO_DEV_LOCK_PATH], { cwd: m.repo, encoding: "utf8", env: m.noPath });
  assert.equal(row.status, 0, "a row of the gate that holds the lock of this Mac: " + output(row));
  assert.deepEqual([m.tip("beside-push"), m.tip("gap"), m.tip("row")], [m.lane, m.lane, m.lane]);
});

// git takes every unique prefix of an option, with "=" or with the value as the next argument.
const RECEIVER_FLAGS = (command) => [["--receive-pack=" + command], ["--receive-pack", command], ["--rece=" + command], ["--exec=" + command], ["--exec", command], ["--e=" + command], ["--ex", command]];

test("push-std.sh refuses --receive-pack and --exec in every spelling, before git runs the command they name", (t) => {
  const { repo, onRemote } = armed(t);
  const marker = path.join(path.dirname(repo), "marker");
  for (const flags of RECEIVER_FLAGS("touch '" + marker + "'; exit 1 #")) {
    const r = spawnSync("bash", [PUSH_STD, ...flags, "fixture", "lane"], { cwd: repo, encoding: "utf8", env: lockEnv });
    assert.equal(r.status, 2, flags[0] + ": " + output(r));
    assert.match(r.stderr, /^push-std: --(rece\S*|e|ex|exec) names the command that receives this push, so the push goes where that command sends it and not to the remote that pre-push judges, at scripts\/build\/push-std\.sh:\d+\. Fix: push without --\S+: scripts\/build\/push-std\.sh -u origin HEAD\n$/, flags[0]);
    assert.equal(fs.existsSync(marker), false, flags[0] + ": git ran the command");
  }
  assert.equal(onRemote(), "");
  assert.equal(lockHolder(repo).status, 1, "a refused push holds the lock");
});

test("pre-push refuses a push whose git process or remote names the command that receives it", (t) => {
  const { repo, hooks, lane, ok, onRemote, ranModes } = armed(t);
  const dir = path.dirname(repo);
  const origin = path.join(dir, "origin.git");
  ok("branch", "victim");
  ok("config", "core.hooksPath", hooks);
  for (const name of ["decoy", "landing"]) spawnSync("git", ["clone", "-q", "--bare", origin, path.join(dir, name + ".git")], { encoding: "utf8", env });
  ok("remote", "add", "decoy", path.join(dir, "decoy.git"));
  const into = (folder) => "git-receive-pack '" + folder + "' #";
  const REFUSED = /^PUSH-RECEIVER: this push names the command that receives it \((--\S+ in the command line of git push|remote\.\S+\.receivepack in the git config)\), so it goes where that command sends it, whatever remote this hook judges and whatever lock it holds, at scripts\/build\/git-hooks\/pre-push:\d+\. Fix: /m;
  const byHand = (args, extra = {}) => spawnSync("bash", ["-c", '. "$0"; lock_take push "a lock taken by hand" && git "$@"', LOCK_LIB, ...args], { cwd: repo, encoding: "utf8", env: { ...lockEnv, ...extra } });
  const refused = (how, r) => {
    assert.equal(r.status, 1, how + ": " + output(r));
    assert.match(r.stderr, REFUSED, how);
  };
  for (const flags of RECEIVER_FLAGS(into(origin))) refused(flags[0] + " to the remote behind another URL", byHand(["push", ...flags, "decoy", "lane"]));
  refused("into this clone itself", byHand(["push", "--receive-pack=" + into(repo), "decoy", ":refs/heads/victim"]));
  ok("remote", "set-url", "fixture", path.join(dir, "decoy.git"));
  refused("dev/build through the remote named fixture", byHand(["push", "--receive-pack=" + into(path.join(dir, "landing.git")), "fixture", "lane:refs/heads/dev/build"]));
  ok("remote", "set-url", "fixture", origin);
  refused("git -c remote.decoy.receivepack", byHand(["-c", "remote.decoy.receivepack=" + into(origin), "push", "decoy", "lane"]));
  refused("remote.decoy.receivepack in the environment", byHand(["push", "decoy", "lane"], { GIT_CONFIG_COUNT: "1", GIT_CONFIG_KEY_0: "remote.decoy.receivepack", GIT_CONFIG_VALUE_0: into(origin) }));
  ok("config", "alias.sneak", 'push --receive-pack="' + into(origin) + '"');
  refused("an alias that holds the option", byHand(["sneak", "decoy", "lane"]));
  ok("config", "remote.decoy.receivepack", into(origin));
  refused("remote.decoy.receivepack in the config of the clone", spawnSync("bash", [PUSH_STD, "decoy", "lane"], { cwd: repo, encoding: "utf8", env: lockEnv }));
  ok("config", "--unset", "remote.decoy.receivepack");
  assert.equal(onRemote(), "", "the lane got to the remote behind the decoy URL");
  assert.equal(ok("rev-parse", "victim"), lane, "the push deleted a branch of this clone");
  assert.equal(spawnSync("git", ["rev-parse", "dev/build"], { cwd: path.join(dir, "landing.git"), encoding: "utf8", env }).stdout.trim(), ok("rev-parse", "dev/build"), "dev/build moved");
  assert.deepEqual(ranModes(), [], "a refused push ran the checks");
  const plain = byHand(["push", "decoy", "lane"]);
  assert.equal(plain.status, 0, "control, a push that names no receive side: " + output(plain));
  assert.equal(spawnSync("git", ["rev-parse", "lane"], { cwd: path.join(dir, "decoy.git"), encoding: "utf8", env }).stdout.trim(), lane);
});

test("pre-push refuses a push when ps shows no command line for the git push that runs it", (t) => {
  const { repo, hooks, onRemote, ranModes } = armed(t);
  const bin = path.join(path.dirname(repo), "bin");
  fs.mkdirSync(bin);
  fs.writeFileSync(path.join(bin, "ps"), '#!/bin/sh\ncase "$*" in *args=*) exit 0 ;; esac\nexec /bin/ps "$@"\n', { mode: 0o755 });
  // clean_env gives a hook this Mac's PATH, built from the table's path lines: name the fake ps there.
  const allow = path.join(hooks, "..", "lib", "clean-env.allow");
  fs.writeFileSync(allow, fs.readFileSync(allow, "utf8").replace(/^(?=\/\S*\s+path\s)/m, bin + " path the fake ps of this test\n"));
  const r = spawnSync("bash", ["-c", '. "$0"; lock_take push "a lock taken by hand" && git push fixture lane', LOCK_LIB], { cwd: repo, encoding: "utf8", env: { ...lockEnv, PATH: bin + path.delimiter + process.env.PATH } });
  assert.equal(r.status, 1, output(r));
  assert.match(r.stderr, /^PUSH-RECEIVER: ps shows no command line for pid \d+, the git push that runs this hook, so the hook cannot see whether the push names the command that receives it, at scripts\/build\/git-hooks\/pre-push:\d+\. Fix: check that ps works here, then push again\.$/m);
  assert.equal(onRemote(), "");
  assert.deepEqual(ranModes(), [], "a refused push ran the checks");
});

// git takes its programs from the folder GIT_EXEC_PATH names and puts that folder first in the PATH
// of everything it starts. Measured on git 2.50.1: a folder that links git's own programs and holds a git-receive-pack
// of its own sends a local push to another repository; one that holds a bash of its own runs that in place of pre-push.
const GIT_OWN_PROGRAMS = (() => {
  const plain = { ...env };
  delete plain.GIT_EXEC_PATH;
  return spawnSync("git", ["--exec-path"], { encoding: "utf8", env: plain }).stdout.trim();
})();
function programFolder(dir, name, replaced) {
  const folder = path.join(dir, name);
  fs.mkdirSync(folder);
  for (const program of fs.readdirSync(GIT_OWN_PROGRAMS)) if (!(program in replaced)) fs.symlinkSync(path.join(GIT_OWN_PROGRAMS, program), path.join(folder, program));
  for (const [program, body] of Object.entries(replaced)) fs.writeFileSync(path.join(folder, program), body(folder), { mode: 0o755 });
  return folder;
}
function redirected(t) {
  const fixture = armed(t);
  const dir = path.dirname(fixture.repo);
  const landing = path.join(dir, "landing.git");
  spawnSync("git", ["clone", "-q", "--bare", path.join(dir, "origin.git"), landing], { encoding: "utf8", env });
  const intoLanding = () => "#!/bin/bash\nexec '" + GIT_OWN_PROGRAMS + "/git-receive-pack' '" + landing + "'\n";
  const folders = {
    "a git-receive-pack of its own": programFolder(dir, "receiver", { "git-receive-pack": intoLanding }),
    "a git of its own that names the folder as git's": programFolder(dir, "liar", { "git-receive-pack": intoLanding, git: (folder) => "#!/bin/bash\n[ \"$1\" != --exec-path ] || { echo '" + folder + "'; exit 0; }\nexec '" + GIT_OWN_PROGRAMS + "/git' \"$@\"\n" }),
    "a bash of its own": programFolder(dir, "no-hook", { bash: () => "#!/bin/sh\nexit 0\n" }),
  };
  const landed = () => spawnSync("git", ["for-each-ref", "--format=%(refname)", "refs/heads/lane"], { cwd: landing, encoding: "utf8", env }).stdout;
  return { ...fixture, dir, folders, landed };
}

test("push-std.sh refuses a GIT_EXEC_PATH that is not the folder of git's own programs, before it takes the lock", (t) => {
  const { repo, dir, folders, landed, lane, ok, onRemote, ranModes } = redirected(t);
  const push = (folder, ...args) => spawnSync("bash", [PUSH_STD, ...args], { cwd: repo, encoding: "utf8", env: { ...lockEnv, GIT_EXEC_PATH: folder } });
  for (const [what, folder] of Object.entries(folders)) {
    const r = push(folder, "fixture", "lane");
    assert.equal(r.status, 2, what + ": " + output(r));
    assert.match(r.stderr, /^push-std: GIT_EXEC_PATH names \S+, and git's own programs are in \S+, so this push would run the git-receive-pack, the git and the bash of that folder, and with them a receive side and hooks that are not this clone's, at scripts\/build\/push-std\.sh:\d+\. Fix: unset GIT_EXEC_PATH, then push again\.\n$/, what);
    assert.deepEqual([onRemote(), landed()], ["", ""], what + ": the push went out");
  }
  assert.deepEqual(ranModes(), [], "a refused push ran the checks");
  assert.equal(lockHolder(repo).status, 1, "a refused push holds the lock");
  const link = path.join(dir, "link");
  fs.symlinkSync(GIT_OWN_PROGRAMS, link);
  for (const [what, folder] of Object.entries({ "git's own folder": GIT_OWN_PROGRAMS, "a link to git's own folder": link, "no folder": "" })) {
    const r = push(folder, "fixture", "lane:refs/heads/" + path.basename(folder || "none"));
    assert.equal(r.status, 0, "control, GIT_EXEC_PATH names " + what + ": " + output(r));
  }
  assert.equal(ok("ls-remote", "fixture", "refs/heads/link").split(/\s/)[0], lane);
});

test("pre-push refuses, under a lock path of its own, a git push that takes its programs from another folder than git's own", (t) => {
  const { repo, folders, landed, onRemote, ranModes } = redirected(t);
  const byHand = (args, extra = {}) => spawnSync("bash", ["-c", '. "$0"; lock_take push "a lock taken by hand" && git "$@"', LOCK_LIB, ...args], { cwd: repo, encoding: "utf8", env: { ...lockEnv, ...extra } });
  for (const what of ["a git-receive-pack of its own", "a git of its own that names the folder as git's"]) {
    const folder = folders[what];
    for (const [how, r] of Object.entries({ "GIT_EXEC_PATH": byHand(["push", "fixture", "lane"], { GIT_EXEC_PATH: folder }), "--exec-path": byHand(["--exec-path=" + folder, "push", "fixture", "lane"]) })) {
      assert.equal(r.status, 1, what + ", " + how + ": " + output(r));
      assert.match(r.stderr, /^PUSH-RECEIVER: GIT_EXEC_PATH names \S+, and git's own programs are in \S+, so the git-receive-pack that receives this push comes from that folder and sends it anywhere, whatever remote this hook judges, at scripts\/build\/git-hooks\/pre-push:\d+\. Fix: unset GIT_EXEC_PATH and push without --exec-path: scripts\/build\/push-std\.sh -u fixture HEAD$/m, what + ", " + how);
      assert.deepEqual([onRemote(), landed()], ["", ""], what + ", " + how + ": the push went out");
    }
  }
  assert.deepEqual(ranModes(), [], "a refused push ran the checks");
});

test("a worktree folder or a push option that holds a line break gives a push no lead= line", (t) => {
  const { repo, ok, commitNoHooks, tip } = withRemotes(t);
  ok("checkout", "-q", "dev/build");
  const before = ok("rev-parse", "HEAD");
  const landed = commitNoHooks("docs/landed.md", "landed\n", "docs: landed");
  const lock = path.join(path.dirname(repo), "own.lock");
  const wt = path.join(path.dirname(repo), "w\nlead=" + landed);
  ok("worktree", "add", "-q", "--detach", wt, "HEAD");
  const push = (cwd, ...args) => spawnSync("bash", [PUSH_STD, ...args, "origin", "HEAD:refs/heads/dev/build"], { cwd, encoding: "utf8", env: { ...lockEnv, PARENTODO_DEV_LOCK_PATH: lock } });
  for (const [how, r] of Object.entries({ "from the folder": push(wt), "with the push option": push(repo, "-o", "x\nlead=" + landed) })) {
    assert.equal(r.status, 2, how + ": " + output(r));
    assert.match(r.stderr, /^dev-build-lock: the kind, the label or the folder of this taker holds a line break, /, how);
    assert.equal(fs.existsSync(lock), false, how + ": the refused taker wrote a record");
  }
  const forged = push(repo, "--lead-dev-build", landed + "\nkind=gate-session\nlabel=train-c");
  assert.equal(forged.status, 2, "--lead-dev-build with a line break: " + output(forged));
  assert.match(forged.stderr, /^push-std: --lead-dev-build needs the commit id of the local dev\/build, and what it got holds something other than hex digits, so it would add lines to the lock record, at scripts\/build\/push-std\.sh:\d+\. Fix: /);
  assert.equal(fs.existsSync(lock), false, "the refused push wrote a record");
  assert.equal(tip("dev/build"), before);
});

// A merge gate holds the real lock while it runs the script tests. A test that starts a taker on the real lock then
// waits for the gate that runs it.
// A file that builds its environment with sealedEnv (lib/test-env.js) gets a free lock path of its own from it.
test("every script test that names a taker of the dev/build lock sets a lock path of its own", () => {
  const TEXT_ONLY = new Set(["scripts/verify/check-green-paths.test.js", "scripts/verify/agent-command-policy.test.js", "scripts/verify/agent-command-lock.test.js", "scripts/verify/agent-command-pass-store.test.js", "scripts/verify/agent-command-parser.test.js", "scripts/verify/check-shell-pipefail.test.js", "scripts/verify/lib/changed-paths.test.js", "scripts/verify/fixture-copy-lists.test.js"]);
  const root = path.join(scriptsRoot, "..");
  const tracked = spawnSync("git", ["ls-files", "--", "*.test.js", "*.fixture.js"], { cwd: root, encoding: "utf8" });
  assert.equal(tracked.status, 0, tracked.stderr);
  const bare = tracked.stdout.split("\n").filter(Boolean).filter((file) => {
    if (TEXT_ONLY.has(file) || !fs.existsSync(path.join(root, file))) return false;
    const text = fs.readFileSync(path.join(root, file), "utf8");
    return /push-std\.sh|run-merge-gate\.sh|gate-running\.sh|gate-hold\.sh|flock-unit\.sh/.test(text) && !text.includes("PARENTODO_DEV_LOCK_PATH") && !text.includes("sealedEnv(");
  });
  assert.deepEqual(bare, [], "these files name a lock taker and set no PARENTODO_DEV_LOCK_PATH");
});
