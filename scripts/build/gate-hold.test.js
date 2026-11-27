const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const { once } = require("node:events");
const { spawn, spawnSync } = require("node:child_process");
const test = require("node:test");
const { scriptsRoot, LOCK_LIB, PUSH_STD, hookTree, env, repoWithRemote, output } = require("./git-hooks.fixture.js");
const { firstText } = require("./lib/test-wait");

const HOLD = path.join(scriptsRoot, "build", "gate-hold.sh");
const RUNNING = path.join(scriptsRoot, "build", "gate-running.sh");
// The fixture's own lock (PARENTODO_DEV_LOCK_PATH in env). Wait 0: a taker that would wait fails at once and names the holder.
const lockEnv = { ...env, PARENTODO_DEV_LOCK_WAIT_SECONDS: "0" };

function armed(t) {
  const tree = hookTree(t);
  const fixture = repoWithRemote(t);
  fixture.ok("checkout", "-q", "-b", "lane");
  const lane = fixture.commit("docs/a.md", "a\n", "docs: a");
  fixture.ok("config", "core.hooksPath", tree.hooks);
  const onRemote = (ref = "refs/heads/lane") => fixture.ok("ls-remote", "origin", ref).split(/\s/)[0];
  return { ...tree, ...fixture, lane, onRemote };
}
const bash = (repo, script, ...args) => spawnSync("bash", ["-c", script, ...args], { cwd: repo, encoding: "utf8", env: lockEnv });
const hold = (repo, ...args) => spawnSync("bash", [HOLD, ...args], { cwd: repo, encoding: "utf8", env: lockEnv });
const lockFree = (repo) => bash(repo, '. "$0"; lock_holder', LOCK_LIB).status === 1;

// gate-hold.sh start as the land lane runs it: a process that stays. It has said "holds" once the lock is its own.
async function session(t, repo, label) {
  const holder = spawn("bash", [HOLD, "start", label], { cwd: repo, env: lockEnv, stdio: ["ignore", "pipe", "inherit"] });
  t.after(() => holder.kill("SIGKILL"));
  const ended = once(holder, "exit");
  let said = await firstText(holder, holder.stdout);
  holder.stdout.on("data", (chunk) => { said += chunk; });
  assert.match(said, new RegExp("^gate-hold: session '" + label + "' holds \\S+ \\(pid " + holder.pid + "\\)\\. Run the gate with scripts/verify/run-merge-gate\\.sh --session " + label + ", "));
  return { pid: holder.pid, ended, said: () => said, kill: () => { holder.kill("SIGKILL"); return ended; } };
}
// A gate run of the session that holds the member lock until its stdin ends.
async function member(t, repo, label) {
  const run = spawn("bash", ["-c", '. "$0"; export PARENTODO_DEV_LOCK_SESSION="$1"; lock_join_session && lock_take gate "a gate run" && echo held && read -r _', LOCK_LIB, label], { cwd: repo, env: lockEnv, stdio: ["pipe", "pipe", "inherit"] });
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
  const push = bash(repo, '"$0" origin lane', PUSH_STD);
  assert.equal(push.status, 2, output(push));
  assert.match(push.stderr, new RegExp("^dev-build-lock: 'git push origin lane' gave up after 0s: \\S+ is still held by pid " + s.pid + " \\(kind gate-session, label train-c, cwd "));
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
  const push = bash(repo, '"$0" --session train-c origin lane', PUSH_STD);
  assert.equal(push.status, 0, output(push));
  assert.equal(onRemote(), lane);
  assert.equal(ranModes().length, 1, "pre-push did not run the checks once");
  assert.equal(hold(repo, "status").status, 0, "the session lost the lock to its own push");
  // The landing push holds the member lock with kind push, so it is no gate: it cannot send a stamp.
  const ref = "refs/gates/full/" + ok("rev-parse", "HEAD^{tree}");
  const stamp = bash(repo, '"$0" --session train-c origin "HEAD:$1"', PUSH_STD, ref);
  assert.equal(stamp.status, 1, output(stamp));
  assert.match(stamp.stderr, /^PUSH-STAMP: .*held with kind push/m);
  assert.equal(onRemote(ref), "");
});

test("a session label gets a push through only while that session holds the lock, and only with the member lock", async (t) => {
  const { repo, onRemote } = armed(t);
  const none = bash(repo, '"$0" --session train-c origin lane', PUSH_STD);
  assert.equal(none.status, 2, output(none));
  assert.match(none.stderr, /^dev-build-lock: no gate session 'train-c' holds \S+\. Fix: run it without --session, or start the session first: scripts\/build\/gate-hold\.sh start train-c /);
  await session(t, repo, "train-c");
  const other = bash(repo, '"$0" --session train-d origin lane', PUSH_STD);
  assert.equal(other.status, 2, output(other));
  assert.match(other.stderr, /^dev-build-lock: no gate session 'train-d' holds /);
  // The label without the member lock: a git push that only carries the setting.
  const bare = bash(repo, "PARENTODO_DEV_LOCK_SESSION=train-c git push origin lane");
  assert.equal(bare.status, 1, output(bare));
  assert.match(bare.stderr, /^PUSH-LOCK: this push does not hold the dev\/build lock \S+\.session, /m);
  assert.equal(onRemote(), "");
});

// The checks of a landing push run script tests, whose fixture pushes hold locks of their own: with the session
// setting they would look for the session on that lock and stop.
test("pre-push does not hand the session to the checks it runs", async (t) => {
  const { repo, hooks, lane, onRemote } = armed(t);
  const seen = path.join(path.dirname(repo), "seen");
  const runner = path.join(hooks, "../../verify/run-checks.sh");
  fs.rmSync(runner);
  fs.writeFileSync(runner, '#!/usr/bin/env bash\necho "session=${PARENTODO_DEV_LOCK_SESSION:-none}" > ' + JSON.stringify(seen) + "\n", { mode: 0o755 });
  await session(t, repo, "train-c");
  const push = bash(repo, '"$0" --session train-c origin lane', PUSH_STD);
  assert.equal(push.status, 0, output(push));
  assert.equal(onRemote(), lane);
  assert.equal(fs.readFileSync(seen, "utf8"), "session=none\n");
});

// The record of a session outlives its holder. A push that names it and holds the member file must not pass on that.
test("pre-push refuses a member push when the session holder is gone, whatever the record says", async (t) => {
  const { repo, onRemote, ranModes } = armed(t);
  const s = await session(t, repo, "train-c");
  await s.kill();
  assert.match(fs.readFileSync(lockEnv.PARENTODO_DEV_LOCK_PATH, "utf8"), /^kind=gate-session\nlabel=train-c$/m);
  const flockByHand = 'exec 195>>"$PARENTODO_DEV_LOCK_PATH.session"; perl -MFcntl=:flock -e \'open(my $f, ">&=", 195) or exit 1; flock($f, LOCK_EX | LOCK_NB) or exit 1\' || exit 9; ';
  const r = bash(repo, flockByHand + "PARENTODO_DEV_LOCK_SESSION=train-c git push origin lane");
  assert.equal(r.status, 1, output(r));
  assert.match(r.stderr, /^dev-build-lock: no gate session 'train-c' holds /m);
  assert.equal(onRemote(), "");
  assert.deepEqual(ranModes(), [], "a refused push ran the checks");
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
  const waiting = spawn("bash", ["-c", '"$0" --session train-c origin lane', PUSH_STD], { cwd: repo, env: { ...lockEnv, PARENTODO_DEV_LOCK_WAIT_SECONDS: "600", PARENTODO_DEV_LOCK_POLL_SECONDS: "1" }, stdio: ["ignore", "ignore", "pipe"] });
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
  const next = bash(repo, '"$0" origin lane', PUSH_STD);
  assert.equal(next.status, 0, output(next));
});

test("status reports a hold older than the warning age and frees nothing", async (t) => {
  const { repo } = armed(t);
  await session(t, repo, "train-c");
  const r = spawnSync("bash", [HOLD, "status"], { cwd: repo, encoding: "utf8", env: { ...lockEnv, PARENTODO_GATE_HOLD_WARN_HOURS: "0" } });
  assert.equal(r.status, 0, output(r));
  assert.match(r.stdout, /\ngate-hold: this hold is older than 0h\. Check that its landing still runs; if it does not, release it with scripts\/build\/gate-hold\.sh abandon train-c\.\n$/);
  assert.equal(hold(repo, "status").status, 0);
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
