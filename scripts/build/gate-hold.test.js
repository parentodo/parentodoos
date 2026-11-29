const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const { once } = require("node:events");
const { spawn, spawnSync } = require("node:child_process");
const test = require("node:test");
const { scriptsRoot, LOCK_LIB, PUSH_STD, hookTree, env, repoWithRemote, output } = require("./git-hooks.fixture.js");
const { firstText } = require("./lib/test-wait");
const { scratchLockScripts, LOCK_SCRIPTS, lockScriptNames, hostileValues, ran } = require("./lib/lock-fixture");
const { evaluate, sessionHolder } = require("../verify/agent-command-policy");

const HOLD = path.join(scriptsRoot, "build", "gate-hold.sh");
const RUNNING = scratchLockScripts(test).gateRunning;
// The fixture's own lock (PARENTODO_DEV_LOCK_PATH in env). Wait 0: a taker that would wait fails at once and names the holder.
const lockEnv = { ...env, PARENTODO_DEV_LOCK_WAIT_SECONDS: "0" };

function armed(t) {
  const tree = hookTree(t);
  const fixture = repoWithRemote(t);
  fixture.ok("checkout", "-q", "-b", "lane");
  const lane = fixture.commit("docs/a.md", "a\n", "docs: a");
  fixture.ok("config", "core.hooksPath", tree.hooks);
  const onRemote = (ref = "refs/heads/lane") => fixture.ok("ls-remote", "fixture", ref).split(/\s/)[0];
  return { ...tree, ...fixture, lane, onRemote };
}
const bash = (repo, script, ...args) => spawnSync("bash", ["-c", script, ...args], { cwd: repo, encoding: "utf8", env: lockEnv });
const hold = (repo, ...args) => spawnSync("bash", [HOLD, ...args], { cwd: repo, encoding: "utf8", env: lockEnv });
const lockFree = (repo) => bash(repo, '. "$0"; lock_holder', LOCK_LIB).status === 1;

// gate-hold.sh start as the land lane runs it: a process that stays. It has said "holds" once the lock is its own.
async function session(t, repo, label, startEnv = lockEnv) {
  const holder = spawn("bash", [HOLD, "start", label], { cwd: repo, env: startEnv, stdio: ["ignore", "pipe", "inherit"] });
  t.after(() => holder.kill("SIGKILL"));
  const ended = once(holder, "exit");
  let said = await firstText(holder, holder.stdout);
  holder.stdout.on("data", (chunk) => { said += chunk; });
  assert.match(said, new RegExp("^gate-hold: session '" + label + "' holds \\S+ \\(pid " + holder.pid + "\\)\\. Run the gate with scripts/verify/run-merge-gate\\.sh --session " + label + ", "));
  // Resolves once the holder has said a line that matches; rejects when it ends first.
  const heard = (line) => new Promise((resolve, reject) => {
    const check = () => { if (line.test(said)) resolve(said); };
    holder.stdout.on("data", check);
    ended.then(() => reject(new Error("the holder ended before it said " + line + "; it said: " + said)));
    check();
  });
  return { pid: holder.pid, ended, said: () => said, heard, signal: (name) => holder.kill(name), closeOutput: () => holder.stdout.destroy(), kill: () => { holder.kill("SIGKILL"); return ended; } };
}
// A process that holds the flock of the lock file and writes no record: a taker in the instant before it writes one.
async function bareHolder(t, file) {
  const taker = spawn("perl", ["-MFcntl=:flock", "-e", 'open(my $f, ">>", $ARGV[0]) or die; flock($f, LOCK_EX | LOCK_NB) or die "held by another\n"; $| = 1; print "held\n"; <STDIN>', file], { stdio: ["pipe", "pipe", "inherit"] });
  t.after(() => taker.kill("SIGKILL"));
  assert.equal(await firstText(taker, taker.stdout), "held\n");
}
const FLOCK_BY_HAND = 'exec 195>>"$PARENTODO_DEV_LOCK_PATH.session"; perl -MFcntl=:flock -e \'open(my $f, ">&=", 195) or exit 1; flock($f, LOCK_EX | LOCK_NB) or exit 1\' || exit 9; ';
// A gate run of the session that holds the member lock until its stdin ends.
async function member(t, repo, label) {
  const run = spawn("bash", ["-c", '. "$0"; lock_join_session "$1" && lock_take gate "a gate run" && echo held && read -r _', LOCK_LIB, label], { cwd: repo, env: lockEnv, stdio: ["pipe", "pipe", "inherit"] });
  t.after(() => run.kill("SIGKILL"));
  assert.equal(await firstText(run, run.stdout), "held\n");
  const ended = once(run, "exit");
  return { end: () => { run.stdin.end(); return ended; } };
}

// Train C, 2026-11-27: between the failed run 1 and run 2 no process held the lock, gate-running.sh said "no gate", and
// lanes pushed and started xcodebuild. A session holds the lock while no gate run is alive.
test("a gate session holds the lock with no gate run alive: gate-running.sh reports it and a push waits for it", async (t) => {
  const { repo, onRemote, ranModes } = armed(t);
  const s = await session(t, repo, "train-c");
  const running = spawnSync("bash", [RUNNING], { cwd: repo, encoding: "utf8", env: lockEnv });
  assert.equal(running.status, 0, output(running));
  assert.equal(running.stdout, s.pid + "\n");
  const push = bash(repo, '"$0" fixture lane', PUSH_STD);
  assert.equal(push.status, 2, output(push));
  assert.match(push.stderr, new RegExp("^dev-build-lock: 'git push fixture lane' gave up after 0s: \\S+ is still held by pid " + s.pid + " \\(kind gate-session, label train-c, cwd "));
  assert.equal(onRemote(), "");
  assert.deepEqual(ranModes(), []);
  const status = hold(repo, "status");
  assert.equal(status.status, 0, output(status));
  assert.match(status.stdout, new RegExp("^gate-hold: session 'train-c' holds \\S+: pid " + s.pid + ", cwd \\S+, held for 0h 0m\\.\\n$"));
  const again = hold(repo, "start", "train-c");
  assert.equal(again.status, 3, output(again));
  assert.match(again.stderr, /^gate-hold: the gate session 'train-c' already holds /);
});

test("the landing push of the session goes out through pre-push and leaves the lock with the session", async (t) => {
  const { repo, lane, onRemote, ranModes, ok } = armed(t);
  await session(t, repo, "train-c");
  const push = bash(repo, '"$0" --session train-c fixture lane', PUSH_STD);
  assert.equal(push.status, 0, output(push));
  assert.equal(onRemote(), lane);
  assert.equal(ranModes().length, 1, "pre-push did not run the checks once");
  assert.equal(hold(repo, "status").status, 0, "the session lost the lock to its own push");
  // The landing push holds the member lock with kind push, so it is no gate: it cannot send a stamp.
  const ref = "refs/gates/full/" + ok("rev-parse", "HEAD^{tree}");
  const stamp = bash(repo, '"$0" --session train-c fixture "HEAD:$1"', PUSH_STD, ref);
  assert.equal(stamp.status, 1, output(stamp));
  assert.match(stamp.stderr, /^PUSH-STAMP: .*held with kind push/m);
  assert.equal(onRemote(ref), "");
});

test("the lead's push of dev/build goes out inside the session, and only with --lead-dev-build", async (t) => {
  const { repo, ok, commit, onRemote } = armed(t);
  ok("remote", "add", "origin", ok("remote", "get-url", "fixture"));
  ok("checkout", "-q", "dev/build");
  const landed = commit("docs/landed.md", "landed\n", "docs: landed");
  await session(t, repo, "train-c");
  const bare = bash(repo, '"$0" --session train-c origin dev/build', PUSH_STD);
  assert.equal(bare.status, 1, output(bare));
  assert.match(bare.stderr, /^PUSH-LEAD: this push writes dev\/build on origin, and only the lead pushes dev\/build and main; /m);
  for (const flags of ['--session train-c --lead-dev-build "$1"', '--lead-dev-build "$1" --session train-c']) {
    const push = bash(repo, '"$0" ' + flags + " origin dev/build", PUSH_STD, landed);
    assert.equal(push.status, 0, flags + ": " + output(push));
  }
  assert.equal(onRemote("refs/heads/dev/build"), landed);
  assert.equal(hold(repo, "status").status, 0, "the session lost the lock to its own push");
});

test("a session label gets a push through only while that session holds the lock, and only with the member lock", async (t) => {
  const { repo, onRemote } = armed(t);
  const none = bash(repo, '"$0" --session train-c fixture lane', PUSH_STD);
  assert.equal(none.status, 2, output(none));
  assert.match(none.stderr, /^dev-build-lock: no gate session 'train-c' holds \S+\. Fix: run it without --session, or start the session first: scripts\/build\/gate-hold\.sh start train-c /);
  await session(t, repo, "train-c");
  const other = bash(repo, '"$0" --session train-d fixture lane', PUSH_STD);
  assert.equal(other.status, 2, output(other));
  assert.match(other.stderr, /^dev-build-lock: no gate session 'train-d' holds /);
  assert.equal(onRemote(), "");
});

test("a variable that names the session makes no push a member of it: only --session does", async (t) => {
  const { repo, onRemote, ranModes } = armed(t);
  const s = await session(t, repo, "train-c");
  const named = { ...lockEnv, PARENTODO_DEV_LOCK_SESSION: "train-c" };
  const push = spawnSync("bash", [PUSH_STD, "fixture", "lane"], { cwd: repo, encoding: "utf8", env: named });
  assert.equal(push.status, 2, output(push));
  assert.match(push.stderr, new RegExp("^dev-build-lock: 'git push fixture lane' gave up after 0s: \\S+ is still held by pid " + s.pid + " \\(kind gate-session, label train-c, "));
  const bare = spawnSync("git", ["push", "fixture", "lane"], { cwd: repo, encoding: "utf8", env: named });
  assert.equal(bare.status, 1, output(bare));
  assert.match(bare.stderr, /^PUSH-LOCK: this push does not hold the dev\/build lock \S+dev-build\.lock, /m);
  assert.equal(onRemote(), "");
  assert.deepEqual(ranModes(), [], "a refused push ran the checks");
});

test("a push started by a gate run of the session goes out under the member lock that run holds", async (t) => {
  const { repo, lane, onRemote } = armed(t);
  await session(t, repo, "train-c");
  const push = bash(repo, '. "$0"; lock_join_session train-c && lock_take gate "a gate run" && "$1" fixture lane', LOCK_LIB, PUSH_STD);
  assert.equal(push.status, 0, output(push));
  assert.equal(onRemote(), lane);
  assert.equal(hold(repo, "status").status, 0, "the session lost the lock to the push of its gate run");
});

test("pre-push refuses a push that holds the member lock file when the session holder is gone, whatever the record says", async (t) => {
  const { repo, onRemote, ranModes } = armed(t);
  const s = await session(t, repo, "train-c");
  await s.kill();
  assert.match(fs.readFileSync(lockEnv.PARENTODO_DEV_LOCK_PATH, "utf8"), /^kind=gate-session\nlabel=train-c$/m);
  const r = bash(repo, FLOCK_BY_HAND + "git push fixture lane");
  assert.equal(r.status, 1, output(r));
  assert.match(r.stderr, /^PUSH-LOCK: this push does not hold the dev\/build lock \S+dev-build\.lock, /m);
  assert.equal(onRemote(), "");
  assert.deepEqual(ranModes(), [], "a refused push ran the checks");
});

// Round 3 attack, M21: the record of the dead session is still in the file, and the flock is held by somebody else.
test("the label of a dead session gets no push through while another taker holds the lock and has written no record", async (t) => {
  const { repo, onRemote, ranModes } = armed(t);
  const s = await session(t, repo, "train-c");
  await s.kill();
  await bareHolder(t, lockEnv.PARENTODO_DEV_LOCK_PATH);
  const r = bash(repo, '"$0" --session train-c fixture lane', PUSH_STD);
  assert.equal(r.status, 2, output(r));
  assert.match(r.stderr, /^dev-build-lock: no gate session 'train-c' holds /);
  assert.equal(onRemote(), "");
  assert.deepEqual(ranModes(), []);
});

// Round 3 attack, R3-B1: the label is in the record and in what every waiter prints, and the docs name the flag. A lane
// that reused it from its own worktree pushed, merged and ran a gate inside the landing's session.
test("a session takes members only from the worktree that started it", async (t) => {
  const { repo, ok, onRemote, ranModes } = armed(t);
  const other = path.join(path.dirname(repo), "other");
  ok("worktree", "add", "-q", "-b", "other", other);
  await session(t, repo, "train-c");
  const foreign = new RegExp("^dev-build-lock: the gate session 'train-c' belongs to the worktree " + repo + ", and this command runs in " + other + "\\. Only the landing in that worktree is part of the session\\. Fix: ", "m");
  const push = bash(other, '"$0" --session train-c fixture other', PUSH_STD);
  assert.equal(push.status, 2, output(push));
  assert.match(push.stderr, foreign);
  assert.match(push.stderr, /Fix: run it without --session; /);
  const byHand = bash(other, FLOCK_BY_HAND + "git push fixture other");
  assert.equal(byHand.status, 1, output(byHand));
  assert.match(byHand.stderr, foreign);
  assert.equal(onRemote("refs/heads/other"), "");
  const landByEnv = { ...lockEnv, GIT_DIR: path.join(repo, ".git"), GIT_WORK_TREE: repo };
  const viaEnv = spawnSync("bash", [PUSH_STD, "--session", "train-c", "fixture", "other:refs/heads/viaenv"], { cwd: other, encoding: "utf8", env: landByEnv });
  assert.equal(viaEnv.status, 2, output(viaEnv));
  assert.match(viaEnv.stderr, /^push-std: GIT_DIR is set in the environment, /);
  assert.equal(onRemote("refs/heads/viaenv"), "");
  const doneViaEnv = spawnSync("bash", [HOLD, "done", "train-c"], { cwd: other, encoding: "utf8", env: landByEnv });
  assert.equal(doneViaEnv.status, 1, output(doneViaEnv));
  assert.match(doneViaEnv.stderr, foreign);
  assert.deepEqual(ranModes(), [], "a refused push ran the checks");
  for (const verb of ["done", "abandon"]) {
    const r = hold(other, verb, "train-c");
    assert.equal(r.status, 1, verb + ": " + output(r));
    assert.match(r.stderr, foreign, verb);
    assert.match(r.stderr, new RegExp("Fix: run scripts/build/gate-hold\\.sh " + verb + " train-c in that worktree"), verb);
  }
  assert.equal(hold(other, "status").status, 0, "another worktree ended the session");
  // The land worktree by any of its folders and names.
  const inside = bash(path.join(repo, "docs"), '"$0" --session train-c fixture lane', PUSH_STD);
  assert.equal(inside.status, 0, output(inside));
  const link = path.join(path.dirname(repo), "link");
  fs.symlinkSync(repo, link);
  const done = hold(link, "done", "train-c");
  assert.equal(done.status, 0, output(done));
});

test("LOCK_SCRIPTS names every shell script that reads flock-unit.sh", () => {
  const root = path.join(scriptsRoot, "..");
  const tracked = spawnSync("git", ["ls-files", "--", "scripts"], { cwd: root, encoding: "utf8" });
  assert.equal(tracked.status, 0, tracked.stderr);
  const readers = tracked.stdout.split("\n").filter((file) => file && !/\.(js|json|md|pl)$/.test(file) && fs.existsSync(path.join(root, file)))
    .filter((file) => file.endsWith("/flock-unit.sh") || fs.readFileSync(path.join(root, file), "utf8").includes("flock-unit.sh"));
  assert.deepEqual(readers.sort(), LOCK_SCRIPTS.map((file) => "scripts/" + file).sort());
});

// Attack r10, R10-B1: flock-unit.sh read _lock_member from the environment, so "export _lock_member=<label>" made a
// push and a gate from any worktree members of a running session. The names come from the scripts, so a variable a
// later change reads before it sets it is tried here too.
test("a variable of the lock scripts' own that comes in from the environment grants nothing and stops nothing", async (t) => {
  const { repo, ok, lane, onRemote, ranModes } = armed(t);
  const dir = path.dirname(repo);
  ok("remote", "add", "origin", ok("remote", "get-url", "fixture"));
  const other = path.join(dir, "other");
  ok("worktree", "add", "-q", "-b", "other", other);
  assert.deepEqual(lockScriptNames().unlisted, [], "a lock script reads these names in capitals, and lock-fixture.js does not say whether they are its own or an input");
  const hostile = (files) => hostileValues(lockScriptNames(files).own, { label: "train-c", free: path.join(dir, "free.lock"), commit: lane });
  const s = await session(t, repo, "train-c", { ...lockEnv, ...hostile() });
  const lib = "build/lib/flock-unit.sh";
  const check = "build/lib/gate-hold-check.sh";
  const hook = [lib, check, "build/git-hooks/pre-push"];
  // What a command outside the session gets, and the scripts it runs. Each name is tried by itself where the command
  // stops before git push; the two that run pre-push get every name at once, and a run that differs is halved.
  const outcome = (r) => [r.status, r.stderr];
  const REFUSED = [
    { what: "push-std.sh in another worktree", cwd: other, run: ["bash", PUSH_STD, "fixture", "other"], status: 2, says: /gave up after 0s: \S+ is still held by pid \d+ \(kind gate-session, label train-c, /, files: [lib, "build/push-std.sh"] },
    { what: "push-std.sh --session in another worktree", cwd: other, run: ["bash", PUSH_STD, "--session", "train-c", "fixture", "other"], status: 2, says: /^dev-build-lock: the gate session 'train-c' belongs to the worktree /, files: [lib, "build/push-std.sh"] },
    { what: "git push in another worktree", cwd: other, run: ["git", "push", "fixture", "other"], status: 1, says: /^PUSH-LOCK: this push does not hold the dev\/build lock /m, files: hook, together: true },
    { what: "gate-hold.sh done in another worktree", cwd: other, run: ["bash", HOLD, "done", "train-c"], status: 1, says: /^dev-build-lock: the gate session 'train-c' belongs to the worktree /, files: [lib, "build/gate-hold.sh"] },
    { what: "gate-hold-check.sh", cwd: other, run: ["bash", path.join(scriptsRoot, check)], status: 3, says: /^GATE-HOLD: /, files: [lib, check] },
    { what: "dev/build without --lead-dev-build, in the session", cwd: repo, run: ["bash", PUSH_STD, "--session", "train-c", "origin", "lane:dev/build"], status: 1, says: /^PUSH-LEAD: this push writes dev\/build on origin, /m, files: [...hook, "build/push-std.sh"], together: true },
  ];
  for (const { what, cwd, run: [command, ...args], status, says, files, wait = "0", together = false } of REFUSED) {
    const runEnv = { ...lockEnv, PARENTODO_DEV_LOCK_WAIT_SECONDS: wait };
    const control = await ran(cwd, command, args, runEnv);
    assert.equal(control.status, status, what + ": " + output(control));
    assert.match(control.stderr, says, what);
    const values = hostile(files);
    // The names of the group whose values change what the command gets, found by halving the group.
    const changing = async (names) => {
      const r = await ran(cwd, command, args, { ...runEnv, ...Object.fromEntries(names.map((name) => [name, values[name]])) });
      if (JSON.stringify(outcome(r)) === JSON.stringify(outcome(control))) return [];
      if (names.length === 1) return [names[0] + "=" + values[names[0]] + " gets " + output(r)];
      return [...await changing(names.slice(0, names.length >> 1)), ...await changing(names.slice(names.length >> 1))];
    };
    const groups = together ? [Object.keys(values)] : Object.keys(values).map((name) => [name]);
    for (let at = 0; at < groups.length; at += 4) {
      const changed = (await Promise.all(groups.slice(at, at + 4).map(changing))).flat();
      assert.deepEqual(changed, [], what + ": a name in the environment changes what the command gets");
    }
  }
  assert.deepEqual([onRemote("refs/heads/other"), onRemote("refs/heads/dev/build")], ["", ok("rev-parse", "dev/build")]);
  assert.deepEqual(ranModes(), [], "a refused push ran the checks");
  const landing = await ran(repo, "bash", [PUSH_STD, "--session", "train-c", "fixture", "lane"], { ...lockEnv, ...hostile() });
  assert.equal(landing.status, 0, "the landing push of the session, with every name set: " + output(landing));
  assert.equal(onRemote(), lane);
  const done = await ran(repo, "bash", [HOLD, "done", "train-c"], { ...lockEnv, ...hostile() });
  assert.equal(done.status, 0, output(done));
  await s.ended;
});

test("start records the top folder of its worktree, and refuses outside one", async (t) => {
  const { repo } = armed(t);
  const outside = hold(path.dirname(repo), "start", "train-c");
  assert.equal(outside.status, 2, output(outside));
  assert.match(outside.stderr, /^gate-hold: 'start' must run in the worktree of the landing, and \S+ is in no git worktree, at scripts\/build\/gate-hold\.sh:\d+\. Fix: /);
  assert.equal(lockFree(repo), true);
  await session(t, path.join(repo, "docs"), "train-c");
  const status = hold(repo, "status");
  assert.match(status.stdout, new RegExp("^gate-hold: session 'train-c' holds \\S+: pid \\d+, cwd " + repo + ", held for "));
});

// Round 3 attack, R3-N1: a stopped background task or an ended land session sent TERM or HUP, the holder died, and the
// lock was free for every push while the gate run of the session still went.
test("a stop signal releases the session only when no gate run or push of it runs", async (t) => {
  const { repo, onRemote } = armed(t);
  for (const signal of ["SIGTERM", "SIGHUP", "SIGINT"]) {
    const s = await session(t, repo, "train-c");
    const run = await member(t, repo, "train-c");
    s.signal(signal);
    await s.heard(new RegExp("\\ngate-hold: session 'train-c' got " + signal + ": member running, not releasing\\. "));
    assert.equal(hold(repo, "status").status, 0, signal + " released the session under its gate run");
    const push = bash(repo, '"$0" fixture lane', PUSH_STD);
    assert.equal(push.status, 2, signal + ": " + output(push));
    assert.equal(onRemote(), "");
    await run.end();
    s.signal(signal);
    assert.deepEqual(await s.ended, [0, null], signal);
    assert.match(s.said(), new RegExp("gate-hold: session 'train-c' released: stopped by " + signal + "\\n$"));
    assert.equal(lockFree(repo), true, signal + " left the lock held");
  }
});

// The land session can end while its gate run goes on elsewhere: then nobody reads what the holder says.
test("the holder survives a stop signal when nobody reads its output", async (t) => {
  const { repo } = armed(t);
  const s = await session(t, repo, "train-c");
  const run = await member(t, repo, "train-c");
  s.closeOutput();
  s.signal("SIGHUP");
  await run.end();
  // Whether the signal arrived before or after the run ended, the holder ends by its own exit, not by SIGPIPE.
  hold(repo, "done", "train-c");
  assert.deepEqual(await s.ended, [0, null]);
});

// The guard reads the holder from the record and from ps; this pins what it then sees against a real holder.
test("the agent command guard knows the holder of a running session by pid and by command line", async (t) => {
  const { repo } = armed(t);
  assert.equal(sessionHolder(lockEnv.PARENTODO_DEV_LOCK_PATH + ".none"), null);
  const s = await session(t, repo, "train-c");
  const holder = sessionHolder(lockEnv.PARENTODO_DEV_LOCK_PATH);
  assert.equal(holder.pid, s.pid);
  assert.match(holder.args, /^perl \S+\/scripts\/build\/lib\/gate-hold-holder\.pl train-c$/);
  for (const command of ["kill " + s.pid, "pkill " + holder.name, "killall " + holder.name, "pkill -f gate-hold-holder", "pkill -f train-c"]) {
    assert.equal(evaluate(command, 0, false, { session: () => holder }).id, "DEV-LOCK-TAMPER", command);
  }
  const hook = (command) => spawnSync("node", [path.join(scriptsRoot, "verify", "agent-command-policy.js"), "--commit-refusal", ""], { encoding: "utf8", env: lockEnv, input: JSON.stringify({ tool_name: "Bash", tool_input: { command } }) });
  const refused = hook("kill -9 " + s.pid);
  assert.equal(refused.status, 2, output(refused));
  assert.match(refused.stderr, /^DEV-LOCK-TAMPER: this can stop the holder of a gate session /);
  assert.equal(hook("kill -9 " + process.pid).status, 0);
  await s.kill();
  assert.equal(sessionHolder(lockEnv.PARENTODO_DEV_LOCK_PATH), null, "a record whose holder is gone names no holder");
});

test("done and abandon release the session, and the holder says which", async (t) => {
  const { repo } = armed(t);
  for (const [verb, word] of [["done", "done"], ["abandon", "abandoned"]]) {
    const s = await session(t, repo, "train-c");
    const r = hold(repo, verb, "train-c");
    assert.equal(r.status, 0, verb + ": " + output(r));
    assert.match(r.stdout, new RegExp("^gate-hold: session 'train-c' released \\(" + verb + "\\); \\S+build\\.lock is free\\.\\n$"));
    assert.deepEqual(await s.ended, [0, null], verb);
    assert.match(s.said(), new RegExp("gate-hold: session 'train-c' released: " + word + "\\n$"));
    assert.equal(lockFree(repo), true, verb + " left the lock held");
    assert.equal(hold(repo, "status").status, 1);
  }
  const none = hold(repo, "done", "train-c");
  assert.equal(none.status, 1, output(none));
  assert.match(none.stderr, /^gate-hold: no gate session 'train-c' holds /);
});

// Released under a running gate run, the lock would be free for every push while that run still goes.
test("done refuses while a gate run of the session still runs", async (t) => {
  const { repo } = armed(t);
  await session(t, repo, "train-c");
  const run = await member(t, repo, "train-c");
  const r = hold(repo, "done", "train-c");
  assert.equal(r.status, 1, output(r));
  assert.match(r.stderr, /held by pid \d+ \(kind gate, label a gate run, /);
  assert.match(r.stderr, /^gate-hold: a gate run or a push of the session 'train-c' still runs \(named above\), .* at scripts\/build\/gate-hold\.sh:\d+\. Fix: /m);
  assert.equal(hold(repo, "status").status, 0, "a refused done released the session");
  await run.end();
  assert.equal(hold(repo, "done", "train-c").status, 0);
});

test("a killed holder frees the lock, and a member that waited for its turn stops", async (t) => {
  const { repo, onRemote } = armed(t);
  const s = await session(t, repo, "train-c");
  const run = await member(t, repo, "train-c");
  const waiting = spawn("bash", ["-c", '"$0" --session train-c fixture lane', PUSH_STD], { cwd: repo, env: { ...lockEnv, PARENTODO_DEV_LOCK_WAIT_SECONDS: "600", PARENTODO_DEV_LOCK_POLL_SECONDS: "1" }, stdio: ["ignore", "ignore", "pipe"] });
  t.after(() => waiting.kill("SIGKILL"));
  let err = await firstText(waiting, waiting.stderr);
  waiting.stderr.on("data", (chunk) => { err += chunk; });
  assert.match(err, /waits for \S+\.session, held by pid \d+ \(kind gate, label a gate run, /);
  const ended = once(waiting, "exit");
  await s.kill();
  assert.equal(hold(repo, "status").status, 1, "the lock outlived its killed holder");
  await run.end();
  assert.deepEqual(await ended, [2, null]);
  assert.match(err, /got its turn in the gate session 'train-c', but that session has ended\. Fix: run it again without --session/);
  assert.equal(onRemote(), "");
  const next = bash(repo, '"$0" fixture lane', PUSH_STD);
  assert.equal(next.status, 0, output(next));
});

test("status reports a hold older than the warning age and frees nothing", async (t) => {
  const { repo } = armed(t);
  await session(t, repo, "train-c");
  const r = spawnSync("bash", [HOLD, "status"], { cwd: repo, encoding: "utf8", env: { ...lockEnv, PARENTODO_GATE_HOLD_WARN_HOURS: "0" } });
  assert.equal(r.status, 0, output(r));
  assert.match(r.stdout, /\ngate-hold: this hold is older than 0h\. Check that its landing still runs; if it does not, release it with scripts\/build\/gate-hold\.sh abandon train-c, run in \S+\.\n$/);
  assert.equal(hold(repo, "status").status, 0);
});

// Round 3 attack, nit: between the record and its start time status failed on the missing number and exited 1.
test("status says a session is starting while its record has no start time yet", async (t) => {
  const { repo } = armed(t);
  const file = lockEnv.PARENTODO_DEV_LOCK_PATH;
  fs.writeFileSync(file, "pid=" + process.pid + "\nkind=gate-session\nlabel=train-c\ncwd=" + repo + "\n");
  await bareHolder(t, file);
  const r = hold(repo, "status");
  assert.equal(r.status, 0, output(r));
  assert.equal(r.stderr, "");
  assert.match(r.stdout, new RegExp("^gate-hold: session 'train-c' is starting: pid " + process.pid + ", cwd " + repo + " holds \\S+\\.\\n$"));
});

test("a command without a usable label is refused with the usage", (t) => {
  const { repo } = armed(t);
  for (const args of [[], ["start"], ["done", "a b"], ["hold", "x"]]) {
    const r = hold(repo, ...args);
    assert.equal(r.status, 2, args.join(" ") + ": " + output(r));
    assert.match(r.stderr, /^gate-hold: .*, at scripts\/build\/gate-hold\.sh:\d+\. Fix: use start <label>, done <label>, abandon <label> or status/);
  }
  assert.equal(lockFree(repo), true);
});
