const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const { once } = require("node:events");
const { spawn, spawnSync } = require("node:child_process");
const test = require("node:test");
const { scriptsRoot, LOCK_LIB, PUSH_STD, prePush, hookTree, env, repoWithRemote, output } = require("./git-hooks.fixture.js");
const { fifo, firstText, nudge, told } = require("./lib/test-wait");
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

// Lead addition of 2026-11-27 08:55: agents took /tmp/lead-push-lock by hand, and nothing checked it. The proof a push
// must bring is the held lock itself, inherited from push-std.sh or a gate; an open fd alone is not one (arena judge V2).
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

// The gate pushes its stamp while it holds the lock (run-merge-gate.sh --push): no second take, so no deadlock.
test("push-std.sh started by a holder of the lock pushes at once and leaves the lock with that holder", (t) => {
  const { repo, lane, onRemote } = armed(t);
  const r = bash(repo, '. "$0"; lock_take gate "a gate" && "$1" fixture lane && lock_holder', LOCK_LIB, PUSH_STD);
  assert.equal(r.status, 0, output(r));
  assert.equal(onRemote(), lane);
  assert.match(r.stdout, /^kind=gate$/m);
});

// 2026-11-27 08:51: a push outlived the tool call that started it, the hand-made lock was given back, and the next
// push ran beside it. The kernel lock lives as long as git push does (arena judge V4).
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

// 2026-11-27: the hand-made /tmp/lead-push-lock was given back by a timeout while its git push still ran (22 minutes of
// overlap).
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

// Attack r5, R5-G1: bash -k turned GIT_CONFIG_COUNT=1 ... core.hooksPath=/dev/null behind the command into its
// environment, where the Bash guard does not look, and the push ran no hook.
test("push-std.sh refuses a git config that comes in its environment, before it takes the lock", (t) => {
  const { repo, onRemote } = armed(t);
  const noHooks = { GIT_CONFIG_COUNT: "1", GIT_CONFIG_KEY_0: "core.hooksPath", GIT_CONFIG_VALUE_0: "/dev/null" };
  const refused = (r, how) => {
    assert.equal(r.status, 2, how + ": " + output(r));
    assert.match(r.stderr, /^push-std: GIT_CONFIG_(COUNT|PARAMETERS|KEY_0|VALUE_0) is set in the environment, and git reads its config from it, core\.hooksPath too, so this push could skip the git hooks, at scripts\/build\/push-std\.sh:\d+\. Fix: unset GIT_CONFIG_\w+, then push again\.\n$/, how);
  };
  for (const [how, extra] of Object.entries({ count: noHooks, "a key alone": { GIT_CONFIG_KEY_0: "core.hooksPath" }, "a value alone": { GIT_CONFIG_VALUE_0: "/dev/null" }, parameters: { GIT_CONFIG_PARAMETERS: "'core.hooksPath'='/dev/null'" } })) {
    refused(spawnSync("bash", [PUSH_STD, "fixture", "lane"], { cwd: repo, encoding: "utf8", env: { ...lockEnv, ...extra } }), how);
  }
  refused(spawnSync("bash", ["-kc", '"$0" fixture lane ' + Object.entries(noHooks).map(([name, value]) => name + "=" + value).join(" "), PUSH_STD], { cwd: repo, encoding: "utf8", env: lockEnv }), "bash -k");
  assert.equal(onRemote(), "");
  assert.equal(lockHolder(repo).status, 1, "a refused push holds the lock");
});

// Pre-review attack B1: push-std.sh sent a hand-made stamp to origin, and --fetch-stamps then brought it to every Mac.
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
  const tag = gateStamp.write(repo, ref);
  const gate = underGate(ref + ":" + ref);
  assert.equal(gate.status, 0, output(gate));
  const sent = tag + "\t" + ref + "\n" + ok("rev-parse", "HEAD") + "\t" + ref + "^{}";
  assert.equal(stamps(), sent);
  byHand(":" + ref);
  assert.equal(stamps(), sent, "a push by hand deleted the stamp");
});

// PARENTODO_DEV_LOCK_PATH gives a push a lock of its own (attack: a push to origin beside a gate, also with /dev/null).
test("pre-push refuses a moved lock unless the push goes to a folder of this Mac", (t) => {
  const { repo, hooks } = armed(t);
  const bare = path.join(path.dirname(repo), "origin.git");
  // Attack r4, R4-N1: a folder under the clone with the name of the URL made the remote pass as a folder of this Mac.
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

// Without lock_drop in pre-push, anything a check starts and leaves behind keeps the lock after the push.
test("a process the pre-push checks leave behind does not hold the lock after the push", (t) => {
  const { repo, hooks, lane, onRemote } = armed(t);
  const pidFile = path.join(path.dirname(repo), "left.pid");
  const runner = path.join(hooks, "../../verify/run-checks.sh");
  fs.rmSync(runner);
  fs.writeFileSync(runner, "#!/usr/bin/env bash\nsleep 600 </dev/null >/dev/null 2>&1 &\necho $! > " + JSON.stringify(pidFile) + "\n", { mode: 0o755 });
  const left = () => Number(fs.readFileSync(pidFile, "utf8"));
  t.after(() => { try { process.kill(left(), "SIGKILL"); } catch {} });
  const r = bash(repo, '"$0" fixture lane', PUSH_STD);
  assert.equal(r.status, 0, output(r));
  assert.equal(onRemote(), lane);
  assert.doesNotThrow(() => process.kill(left(), 0), "the process the checks left behind is gone, so it proves nothing");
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

// Lead order of 2026-11-27: lanes pushed dev/build themselves (HEAD:dev/build from a lane worktree). Only the lead
// pushes dev/build and main. git resolves every form of a refspec before pre-push reads it, so the hook judges the
// remote ref. The fixture remote is exempt, so these pushes go to the same bare repo under other names.
function withRemotes(t) {
  const fixture = armed(t);
  const url = fixture.ok("remote", "get-url", "fixture");
  for (const name of ["origin", "upstream"]) fixture.ok("remote", "add", name, url);
  const tip = (branch) => fixture.ok("ls-remote", url, "refs/heads/" + branch).split(/\s/)[0];
  return { ...fixture, url, tip };
}
const LEAD_ONLY = /^PUSH-LEAD: this push writes (dev\/build|main) on \S+, and only the lead pushes dev\/build and main; .* at refs\/heads\/\1\.\nFix: .*hand the lane to the lead\. .*scripts\/build\/push-std\.sh --lead-dev-build /m;

test("pre-push refuses a push to dev/build or main on every remote, in every form of the refspec", (t) => {
  const { repo, ok, commit, url, tip, ranModes } = withRemotes(t);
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
  commit("docs/landed.md", "landed\n", "docs: landed");
  const committed = ranModes();
  for (const args of [["origin", "HEAD"], ["origin", "dev/build"], ["-u", "origin", "dev/build"], ["--all", "origin"]]) refuse(...args);
  assert.equal(tip("dev/build"), before);
  assert.equal(tip("main"), "");
  assert.deepEqual(ranModes(), committed, "a refused push ran the checks");
});

// A lock library that says the push holds the lock whose record is $STUB_LOCK, so a hook run with no lock path of its own
// never opens the lock file of this Mac.
function stubHeldLock(hooks, record) {
  fs.writeFileSync(record, "pid=1\nkind=push\n");
  fs.writeFileSync(path.join(hooks, "../lib/flock-unit.sh"), 'lock_path() { echo "$STUB_LOCK"; }\nlock_join_session() { :; }\nlock_mine() { :; }\nlock_drop() { :; }\n');
}

test("a remote named fixture takes dev/build without the lead only under a lock path of the test's own", (t) => {
  const { repo, hooks, lane, ok } = armed(t);
  const record = path.join(path.dirname(repo), "held.lock");
  stubHeldLock(hooks, record);
  const url = ok("remote", "get-url", "fixture");
  const input = "refs/heads/lane " + lane + " refs/heads/dev/build " + ok("ls-remote", "fixture", "refs/heads/dev/build").split(/\s/)[0] + "\n";
  const hook = (lockPath) => {
    const hookEnv = { ...env, STUB_LOCK: record, PARENTODO_DEV_LOCK_PATH: lockPath };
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
  const { repo, ok, commit, lane, tip, ranModes } = withRemotes(t);
  ok("checkout", "-q", "dev/build");
  const before = ok("rev-parse", "HEAD");
  const landed = commit("docs/landed.md", "landed\n", "docs: landed");
  const committed = ranModes();
  const lead = (id, ...args) => bash(repo, '"$0" --lead-dev-build "$@"', PUSH_STD, id, ...args);
  const mismatch = /^PUSH-LEAD: --lead-dev-build names \S+, but this push sends [0-9a-f]{12} to dev\/build on origin and the local dev\/build is at [0-9a-f]{12}; .* at refs\/heads\/dev\/build\.\nFix: /m;
  for (const [id, ...args] of [[before, "origin", "dev/build"], [landed.slice(0, 12), "origin", "dev/build"], [lane, "origin", "lane:dev/build"], [landed, "origin", "lane:dev/build"]]) {
    const r = lead(id, ...args);
    assert.equal(r.status, 1, id + " " + args.join(" ") + ": " + output(r));
    assert.match(r.stderr, mismatch, id + " " + args.join(" "));
  }
  const inherited = spawnSync("bash", [PUSH_STD, "origin", "dev/build"], { cwd: repo, encoding: "utf8", env: { ...lockEnv, PARENTODO_DEV_LOCK_LEAD_PUSH: landed } });
  assert.equal(inherited.status, 1, output(inherited));
  assert.match(inherited.stderr, LEAD_ONLY);
  assert.equal(tip("dev/build"), before);
  assert.deepEqual(ranModes(), committed, "a refused push ran the checks");
  const pushed = lead(landed, "origin", "dev/build");
  assert.equal(pushed.status, 0, output(pushed));
  assert.equal(tip("dev/build"), landed);
  assert.equal(ranModes().length, committed.length + 1, "pre-push did not run the checks once");
  const main = lead(landed, "origin", "dev/build:main");
  assert.equal(main.status, 0, output(main));
  assert.equal(tip("main"), landed);
});

// A merge gate holds the real lock while it runs the script tests. A test that starts a taker on the real lock then
// waits for the gate that runs it. TEXT_ONLY: files that name these scripts in command text or messages and start none.
// A file that builds its environment with sealedEnv (lib/test-env.js) gets a free lock path of its own from it.
test("every script test that names a taker of the dev/build lock sets a lock path of its own", () => {
  const TEXT_ONLY = new Set(["scripts/verify/agent-command-policy.test.js", "scripts/verify/agent-command-pass-store.test.js", "scripts/verify/check-shell-pipefail.test.js"]);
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
