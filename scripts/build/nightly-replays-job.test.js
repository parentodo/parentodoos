// nightly-replays-job.sh: waits while a gate runs, runs each suite of the nightly table in turn on one pinned commit,
// stops the running suite when a gate starts, opens an issue per red suite, and writes one result line.
const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { execFileSync, spawnSync } = require("node:child_process");
const test = require("node:test");
const { sealedEnv } = require("./lib/test-env");
const { scratchLockScripts } = require("./lib/lock-fixture");

const LINE = /^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d (PASS|FAIL|SKIPPED) [0-9a-f]{40} \d+s .+ log=\S+$/;
const PASS = "echo ran";
const git = (repo, ...args) => execFileSync("git", ["-C", repo, "-c", "user.name=t", "-c", "user.email=t@example.invalid", ...args], { encoding: "utf8" }).trim();

// gates: the exit codes the fake gate-running.sh returns, one per call; the last one repeats.
// gateOpensOn(root, repo): a file; once it exists the fake reports a running gate (exit 0), whatever gates says.
// gatePrints: a shell command; when it prints "lock <pid>" or "ps <pid>" lines the fake prints them and exits 0, as
// gate-running.sh --source does for a gate (without --source it prints the bare pids).
// gateCmd: a gate-running.sh of the test's own, instead of the fake.
// suites: [id, body] pairs, the fake suites in table order; a body may use @OUT@, @ROOT@ and @REPO@.
// table: the text of the suite table, instead of one row per suite.
// issueRc: the exit code of the fake issue command, which logs its arguments to <root>/issue.log.
function job(t, { gates = [1], gateCmd, gateOpensOn, gatePrints, suites, table, issueRc = 0, env = {}, ownTable = false }) {
  const root = fs.realpathSync(fs.mkdtempSync(path.join(os.tmpdir(), "nightly-job-")));
  t.after(() => fs.rmSync(root, { recursive: true, force: true }));
  const repo = path.join(root, "repo");
  fs.mkdirSync(path.join(repo, "scripts", "build"), { recursive: true });
  for (const f of ["nightly-replays-job.sh", "build-paths.sh"]) fs.copyFileSync(path.join(__dirname, f), path.join(repo, "scripts", "build", f));
  if (ownTable) fs.copyFileSync(path.join(__dirname, "nightly-suites.txt"), path.join(repo, "scripts", "build", "nightly-suites.txt"));
  execFileSync("git", ["init", "-q", "-b", "dev/build", repo]);
  git(repo, "add", "-A");
  git(repo, "commit", "-q", "-m", "first");
  const sha = git(repo, "rev-parse", "HEAD");
  const state = path.join(root, "gate-state");
  fs.writeFileSync(state, gates.join("\n") + "\n");
  const gate = path.join(root, "gate-running.sh");
  fs.writeFileSync(gate, [
    "#!/bin/bash",
    'f="' + state + '"',
    ...(gateOpensOn ? ['[ ! -e "' + gateOpensOn(root, repo) + '" ] || exit 0'] : []),
    ...(gatePrints ? ['p="$(' + gatePrints.replace(/@ROOT@/g, root) + ')"', '[ -z "$p" ] || { [ "${1:-}" = --source ] || p="$(sed "s/^[a-z]* //" <<<"$p")"; echo "$p"; exit 0; }'] : []),
    'rc="$(sed -n 1p "$f")"',
    '[ "$(wc -l < "$f")" -le 1 ] || { tail -n +2 "$f" > "$f.n"; mv "$f.n" "$f"; }',
    'exit "$rc"', "",
  ].join("\n"), { mode: 0o755 });
  const out = path.join(root, "out");
  const latestDir = path.join(root, "lanes", "nightly-replays");
  for (const [id, body] of suites) {
    const command = ownTable ? { replays: "scripts/verify/nightly-replays.sh", "harness-sweep": "scripts/build/nightly-harness-sweep.sh" }[id] : "suites/" + id + ".sh";
    fs.mkdirSync(path.dirname(path.join(repo, command)), { recursive: true });
    fs.writeFileSync(path.join(repo, command), "#!/bin/bash\nset -e\n" + body.replace(/@OUT@/g, out).replace(/@ROOT@/g, root).replace(/@REPO@/g, repo) + "\n", { mode: 0o755 });
  }
  const tableFile = path.join(root, "suites.txt");
  fs.writeFileSync(tableFile, table ?? suites.map(([id]) => `${id} suites/${id}.sh\n`).join(""));
  const issue = path.join(root, "issue.sh");
  fs.writeFileSync(issue, `#!/bin/bash\necho "$*" >> "${root}/issue.log"\n[ -e "${latestDir}/latest.txt" ] && echo recorded >> "${root}/issue.order" || echo unrecorded >> "${root}/issue.order"\nexit ${issueRc}\n`, { mode: 0o755 });
  const r = spawnSync("bash", [path.join(repo, "scripts", "build", "nightly-replays-job.sh")], {
    encoding: "utf8",
    env: sealedEnv({
      PARENTODO_NIGHTLY_GATE_CMD: gateCmd ?? gate, PARENTODO_NIGHTLY_ISSUE_CMD: issue, PARENTODO_NIGHTLY_DIR: out,
      ...(ownTable ? {} : { PARENTODO_NIGHTLY_SUITES: tableFile }),
      PARENTODO_NIGHTLY_LATEST_DIR: latestDir, PARENTODO_NIGHTLY_POLL_SECONDS: "0.1", PARENTODO_NIGHTLY_WATCH_SECONDS: "0.1",
      PARENTODO_NIGHTLY_MAX_WAIT_SECONDS: "60", ...env,
    }),
  });
  const read = (file) => (fs.existsSync(file) ? fs.readFileSync(file, "utf8") : null);
  const issueLog = read(path.join(root, "issue.log"));
  return {
    ...r, sha, root, out, repo, issueCalls: issueLog === null ? [] : issueLog.trim().split("\n"),
    latest: read(path.join(latestDir, "latest.txt")), verdict: read(path.join(latestDir, "last-verdict.txt")),
    issueOrder: read(path.join(root, "issue.order"))?.trim().split("\n") ?? [],
    ran: (name) => fs.existsSync(path.join(root, name)),
  };
}
const field = (line) => line.trim().match(/^\S+ (\S+) (\S+) (\S+) (.*) log=(\S+)$/).slice(1);

test("PASS: waits through a gate, then runs, and writes the PASS line with the head", (t) => {
  const r = job(t, { gates: [0, 0, 1], suites: [["replays", 'touch "@ROOT@/replays.ran"']] });
  assert.equal(r.status, 0, r.stderr);
  assert.match(r.latest.trim(), LINE);
  const [status, sha, secs, what, log] = field(r.latest);
  assert.equal(status, "PASS");
  assert.equal(sha, r.sha);
  assert.match(secs, /^\d+s$/);
  assert.match(what, /^replays PASS \d+s$/);
  assert.equal(log, r.out);
  assert.ok(r.ran("replays.ran"));
  assert.deepEqual(r.issueCalls, []);
});

test("the shipped table runs replays, then harness-sweep, when no table is named", (t) => {
  const r = job(t, { gates: [1], ownTable: true, suites: [["replays", 'echo replays >> "@ROOT@/order"'], ["harness-sweep", 'echo harness-sweep >> "@ROOT@/order"']] });
  assert.equal(r.status, 0, r.stderr);
  assert.equal(fs.readFileSync(path.join(r.root, "order"), "utf8"), "replays\nharness-sweep\n");
  assert.match(field(r.latest)[3], /^replays PASS \d+s, harness-sweep PASS \d+s$/);
});

test("two suites both pass: one PASS line names both, in table order, and no issue is opened", (t) => {
  const r = job(t, { gates: [1], suites: [["replays", "echo first"], ["harness-sweep", "echo second"]] });
  assert.equal(r.status, 0, r.stderr);
  assert.match(field(r.latest)[3], /^replays PASS \d+s, harness-sweep PASS \d+s$/);
  assert.deepEqual(r.issueCalls, []);
  assert.equal(fs.readFileSync(path.join(r.out, "replays.log"), "utf8"), "first\n");
  assert.equal(fs.readFileSync(path.join(r.out, "harness-sweep.log"), "utf8"), "second\n");
});

test("the line names the commit nightly-replays.sh tested, not the branch head at the end", (t) => {
  const record = 'echo "$PARENTODO_NIGHTLY_BRANCH" > "@ROOT@/$(basename "$0").branch"';
  const r = job(t, {
    gates: [1],
    suites: [["replays", record + '\ngit -C "@REPO@" -c user.name=t -c user.email=t@example.invalid commit -q --allow-empty -m moved'], ["harness-sweep", record]],
  });
  assert.equal(r.status, 0, r.stderr);
  for (const f of ["replays.sh.branch", "harness-sweep.sh.branch"]) assert.equal(fs.readFileSync(path.join(r.root, f), "utf8").trim(), r.sha);
  assert.equal(field(r.latest)[1], r.sha);
  assert.notEqual(git(r.repo, "rev-parse", "dev/build"), r.sha, "the branch did move");
});

test("a gate process that the running suite started (a script test's fixture gate) does not stop the suite", (t) => {
  const r = job(t, {
    gates: [1],
    gatePrints: 'p="$(cat "@ROOT@/fixture-gate.pid" 2>/dev/null)"; [ -z "$p" ] || ! kill -0 "$p" 2>/dev/null || echo "ps $p"',
    suites: [["harness-sweep", 'set -m\nsleep 30 &\necho $! > "@ROOT@/fixture-gate.pid"\nsleep 1\nkill $!\ntouch "@ROOT@/sweep.done"']],
  });
  assert.equal(r.status, 0, r.stderr);
  assert.match(field(r.latest)[3], /^harness-sweep PASS \d+s$/);
  assert.ok(r.ran("sweep.done"));
});

test("a gate process outside the running suite stops it, even when the suite runs a fixture gate too", (t) => {
  const r = job(t, {
    gates: [1],
    gatePrints: `p="$(cat "@ROOT@/fixture-gate.pid" 2>/dev/null)"; [ -z "$p" ] || printf "ps %s\\nps %s\\n" "$p" ${process.pid}`,
    suites: [["harness-sweep", 'set -m\nsleep 30 &\necho $! > "@ROOT@/fixture-gate.pid"\nsleep 5\nkill $!\ntouch "@ROOT@/sweep.done"']],
  });
  assert.equal(r.status, 0, r.stderr);
  assert.match(r.latest, / SKIPPED [0-9a-f]{40} \d+s gate started, so the nightly run was stopped during harness-sweep log=/);
  assert.ok(!r.ran("sweep.done"));
});

test("exit 127 from gate-running.sh means unknown: it keeps waiting and never starts early", (t) => {
  const r = job(t, { gates: [127, 127, 1], suites: [["replays", PASS]] });
  assert.equal(r.status, 0, r.stderr);
  assert.match(r.latest, / PASS /);
});

test("FAIL: a failing nightly gives a FAIL line and exit 1", (t) => {
  const r = job(t, { gates: [1], suites: [["replays", "echo local-build exit 65; exit 1"]] });
  assert.equal(r.status, 1);
  assert.match(r.latest.trim(), LINE);
  const [status, sha, , what, log] = field(r.latest);
  assert.equal(status, "FAIL");
  assert.equal(sha, r.sha);
  assert.match(what, /^replays FAIL \d+s$/);
  assert.equal(log, path.join(r.out, "replays.log"));
  assert.deepEqual(r.issueCalls, [`--suite replays --sha ${r.sha} --log ${path.join(r.out, "replays.log")}`]);
  assert.match(r.verdict, / FAIL /);
});

test("the second suite red: the line names both suites and only that suite gets an issue", (t) => {
  const r = job(t, { gates: [1], suites: [["replays", PASS], ["harness-sweep", "echo SCRIPT-TEST failed; exit 1"]] });
  assert.equal(r.status, 1);
  const [status, , , what, log] = field(r.latest);
  assert.equal(status, "FAIL");
  assert.match(what, /^replays PASS \d+s, harness-sweep FAIL \d+s$/);
  assert.equal(log, path.join(r.out, "harness-sweep.log"));
  assert.deepEqual(r.issueCalls, [`--suite harness-sweep --sha ${r.sha} --log ${path.join(r.out, "harness-sweep.log")}`]);
});

test("the first suite red does not stop the second: both run, each red one gets an issue, the line points at the first log", (t) => {
  const r = job(t, { gates: [1], suites: [["replays", "exit 3"], ["harness-sweep", "exit 4"]] });
  assert.equal(r.status, 1);
  const [, , , what, log] = field(r.latest);
  assert.match(what, /^replays FAIL \d+s, harness-sweep FAIL \d+s$/);
  assert.equal(log, path.join(r.out, "replays.log"));
  assert.equal(r.issueCalls.length, 2);
  assert.ok(r.issueCalls[0].startsWith("--suite replays "));
  assert.ok(r.issueCalls[1].startsWith("--suite harness-sweep "));
});

test("an issue command that fails is reported loudly and changes neither the verdict nor the exit code", (t) => {
  const r = job(t, { gates: [1], issueRc: 3, suites: [["replays", "exit 1"]] });
  assert.equal(r.status, 1);
  assert.match(r.stderr, /^NIGHTLY-ISSUE: .*replays.* \(exit 3\).* Fix: .+/m);
  assert.match(r.latest, / FAIL .* replays FAIL \d+s log=/);
});

test("FAIL: a nightly that wrote no result still gives a FAIL line", (t) => {
  const r = job(t, { gates: [1], suites: [["replays", "exit 2"]] });
  assert.equal(r.status, 1);
  assert.match(r.latest.trim(), LINE);
  assert.match(r.latest, / FAIL .*replays FAIL/);
});

test("a gate that starts mid-run stops the run (process group) and gives SKIPPED, not FAIL", (t) => {
  const r = job(t, { gates: [1], gateOpensOn: (root) => path.join(root, "second.armed"), suites: [["replays", PASS], ["harness-sweep", 'touch "@ROOT@/second.armed"; sleep 30; touch "@ROOT@/second.finished"']] });
  assert.equal(r.status, 0, r.stderr);
  assert.match(r.latest.trim(), LINE);
  assert.match(r.latest, / SKIPPED [0-9a-f]{40} \d+s gate started/);
  assert.deepEqual(r.issueCalls, []);
  assert.ok(!r.ran("second.finished"));
  const sleeping = spawnSync("pgrep", ["-f", r.repo + "/suites/harness-sweep.sh"], { encoding: "utf8" });
  assert.notEqual(sleeping.status, 0, "the suite process is gone");
});

test("a gate that starts during the first suite runs no further suite and opens no issue", (t) => {
  const r = job(t, { gates: [1], gateOpensOn: (root) => path.join(root, "first.armed"), suites: [["replays", 'touch "@ROOT@/first.armed"; sleep 30'], ["harness-sweep", 'touch "@ROOT@/second.ran"']] });
  assert.equal(r.status, 0, r.stderr);
  assert.match(r.latest, / SKIPPED /);
  assert.ok(!r.ran("second.ran"));
  assert.deepEqual(r.issueCalls, []);
});

test("a gate that lasts the whole wait gives SKIPPED", (t) => {
  const r = job(t, { gates: [0], suites: [["replays", 'touch "@ROOT@/replays.ran"']], env: { PARENTODO_NIGHTLY_MAX_WAIT_SECONDS: "1" } });
  assert.equal(r.status, 0, r.stderr);
  assert.match(r.latest.trim(), LINE);
  assert.match(r.latest, / SKIPPED /);
  assert.ok(!r.ran("replays.ran"), "no suite started");
});

test("last-verdict.txt holds only PASS and FAIL: a SKIPPED night leaves it alone", (t) => {
  const fail = job(t, { gates: [1], suites: [["replays", "exit 2"]] });
  assert.match(fail.verdict, / FAIL /);
  assert.equal(fail.verdict, fail.latest);
  const pass = job(t, { gates: [1], suites: [["replays", PASS]] });
  assert.match(pass.verdict, / PASS /);
  const skipped = job(t, { gates: [0], suites: [["replays", PASS]], env: { PARENTODO_NIGHTLY_MAX_WAIT_SECONDS: "1" } });
  assert.match(skipped.latest, / SKIPPED /);
  assert.equal(skipped.verdict, null, "a skipped night is no verdict");
});

test("a gate that starts mid-run gives the build its grace: TERM, wait for the whole group, then KILL", (t) => {
  // The leader (a suite script) has only an EXIT trap and ends at once on TERM; its child cleans up for 2 s.
  // The gate starts only once both traps are set: a TERM before that would kill a process that never armed them.
  const suite = 'trap \'touch "@ROOT@/leader-exit"\' EXIT\nbash -c \'trap "sleep 2; touch \\"$1\\"; exit 0" TERM; touch "$2"; while :; do sleep 0.2; done\' child "@ROOT@/cleaned" "@ROOT@/armed"';
  const r = job(t, { gates: [1], gateOpensOn: (root) => path.join(root, "armed"), suites: [["replays", suite]], env: { PARENTODO_NIGHTLY_KILL_GRACE_SECONDS: "20" } });
  assert.equal(r.status, 0, r.stderr);
  assert.match(r.latest, / SKIPPED .*gate started/);
  assert.ok(r.ran("leader-exit"));
  assert.ok(r.ran("cleaned"), "the child's TERM cleanup ran before the KILL");
});

const BAD_TABLES = {
  "a row with no command": "replays\n",
  "an id with capitals": "Replays suites/Replays.sh\n",
  "an id with an underscore": "harness_sweep suites/x.sh\n",
  "a row with a third field": "replays suites/replays.sh extra\n",
  "the same id twice": "replays suites/replays.sh\nreplays suites/replays.sh\n",
  "no row at all": "# only a comment\n\n",
};
for (const [name, table] of Object.entries(BAD_TABLES)) {
  test(`a malformed table (${name}) fails the job and runs nothing`, (t) => {
    const r = job(t, { gates: [1], table, suites: [["replays", 'touch "@ROOT@/replays.ran"']] });
    assert.equal(r.status, 1);
    assert.match(r.latest.trim(), LINE);
    assert.match(r.latest, / FAIL [0-9a-f]{40} \d+s nightly suites table .*suites\.txt/);
    assert.ok(!r.ran("replays.ran"));
    assert.deepEqual(r.issueCalls, []);
  });
}

test("a missing table fails the job", (t) => {
  const r = job(t, { gates: [1], suites: [], env: { PARENTODO_NIGHTLY_SUITES: "/nonexistent/suites.txt" } });
  assert.equal(r.status, 1);
  assert.match(r.latest, / FAIL .*nightly suites table \/nonexistent\/suites\.txt/);
});

test("comments and blank lines in the table are skipped", (t) => {
  const r = job(t, { gates: [1], table: "# the nightly suites\n\nreplays suites/replays.sh\n   \n# end\n", suites: [["replays", PASS]] });
  assert.equal(r.status, 0, r.stderr);
  assert.match(field(r.latest)[3], /^replays PASS \d+s$/);
});

test("a gate that starts mid-run also stops a process the suite moved to a group of its own", (t) => {
  const orphanPid = path.join(os.tmpdir(), `nightly-orphan-${process.pid}.pid`);
  t.after(() => {
    try { process.kill(Number(fs.readFileSync(orphanPid, "utf8")), "SIGKILL"); } catch {}
    fs.rmSync(orphanPid, { force: true });
  });
  const suite = [
    `perl -e 'setpgrp(0,0); exec "sleep", "300"' &`,
    `echo $! > "${orphanPid}"`,
    'while [ "$(ps -o pgid= -p $! | tr -d " ")" = "$(ps -o pgid= -p $$ | tr -d " ")" ]; do sleep 0.05; done',
    'touch "@ROOT@/armed"; sleep 30',
  ].join("\n");
  const r = job(t, { gates: [1], gateOpensOn: (root) => path.join(root, "armed"), suites: [["replays", suite]], env: { PARENTODO_NIGHTLY_KILL_GRACE_SECONDS: "2" } });
  assert.equal(r.status, 0, r.stderr);
  assert.match(r.latest, / SKIPPED /);
  const orphan = Number(fs.readFileSync(orphanPid, "utf8"));
  const alive = () => { try { process.kill(orphan, 0); return true; } catch { return false; } };
  for (let i = 0; i < 20 && alive(); i++) spawnSync("sleep", ["0.1"]);
  assert.ok(!alive(), "the process in its own group is gone");
});

test("a red suite stays FAIL when a gate stops a later suite: the line names both, the log is the red one, one issue", (t) => {
  const r = job(t, {
    gates: [1], gateOpensOn: (root) => path.join(root, "second.armed"),
    suites: [["replays", "exit 1"], ["harness-sweep", 'touch "@ROOT@/second.armed"; sleep 30']],
  });
  assert.equal(r.status, 1);
  assert.match(r.latest.trim(), LINE);
  const [status, , , what, log] = field(r.latest);
  assert.equal(status, "FAIL");
  assert.match(what, /^replays FAIL \d+s, harness-sweep stopped by a gate$/);
  assert.equal(log, path.join(r.out, "replays.log"));
  assert.equal(r.verdict, r.latest);
  assert.deepEqual(r.issueCalls, [`--suite replays --sha ${r.sha} --log ${path.join(r.out, "replays.log")}`]);
});

test("a gate process that already exited (a fixture gate the suite finished) is not a gate", (t) => {
  const r = job(t, {
    gates: [1],
    gatePrints: 'p="$(cat "@ROOT@/done.pid" 2>/dev/null)"; [ -z "$p" ] || echo "ps $p"',
    suites: [["harness-sweep", 'sleep 0 &\necho $! > "@ROOT@/done.pid"\nwait\nsleep 1\ntouch "@ROOT@/sweep.done"']],
  });
  assert.equal(r.status, 0, r.stderr);
  assert.match(field(r.latest)[3], /^harness-sweep PASS \d+s$/);
  assert.ok(r.ran("sweep.done"));
});

test("a gate that opens after a suite ended stops the night before the next suite starts", (t) => {
  const r = job(t, {
    gates: [1], gateOpensOn: (root) => path.join(root, "first.done"), env: { PARENTODO_NIGHTLY_WATCH_SECONDS: "5" },
    suites: [["replays", 'touch "@ROOT@/first.done"'], ["harness-sweep", 'touch "@ROOT@/second.ran"']],
  });
  assert.equal(r.status, 0, r.stderr);
  assert.match(r.latest, / SKIPPED [0-9a-f]{40} \d+s gate started, so the nightly run was stopped before harness-sweep log=/);
  assert.ok(!r.ran("second.ran"));
  assert.deepEqual(r.issueCalls, []);
});

test("the verdict line is written before the issue command runs, so a hanging gh cannot stop it", (t) => {
  const r = job(t, { gates: [1], suites: [["replays", "exit 1"], ["harness-sweep", "exit 1"]] });
  assert.equal(r.status, 1);
  assert.deepEqual(r.issueOrder, ["recorded", "recorded"]);
});

test("a gate stop after a red suite also records the verdict before the issue command runs", (t) => {
  const r = job(t, { gates: [1], gateOpensOn: (root) => path.join(root, "second.armed"), suites: [["replays", "exit 1"], ["harness-sweep", 'touch "@ROOT@/second.armed"; sleep 30']] });
  assert.equal(r.status, 1);
  assert.deepEqual(r.issueOrder, ["recorded"]);
});

test("a gate whose lock holder has exited but whose child still holds the lock stops the suite, whatever the process listing says", (t) => {
  const tree = scratchLockScripts(t);
  const perlPid = path.join(tree.dir, "holder.pid");
  t.after(() => { try { process.kill(Number(fs.readFileSync(perlPid, "utf8")), "SIGKILL"); } catch {} });
  const taker = `bash -c '. "$0"; lock_take gate fixture; perl -e "sleep 20" & echo $! > "$1"; kill -9 $$' "${tree.lib}" "${perlPid}" || true`;
  // The process listing must not see a real gate of this Mac (this test runs inside the merge gate): ps lists only
  // the gate-running.sh that called it, so only the lock can answer.
  const bin = fs.mkdtempSync(path.join(os.tmpdir(), "nightly-ps-"));
  t.after(() => fs.rmSync(bin, { recursive: true, force: true }));
  fs.writeFileSync(path.join(bin, "ps"), '#!/bin/sh\necho "$PPID /bin/bash scripts/build/gate-running.sh --source"\n', { mode: 0o755 });
  const r = job(t, {
    gateCmd: tree.gateRunning, env: { PATH: `${bin}:${process.env.PATH}`, PARENTODO_DEV_LOCK_PATH: tree.thisMac, PARENTODO_NIGHTLY_KILL_GRACE_SECONDS: "2" },
    suites: [["harness-sweep", `${taker}\nsleep 8\ntouch "@ROOT@/sweep.done"`]],
  });
  assert.equal(r.status, 0, r.stderr);
  assert.match(r.latest, / SKIPPED [0-9a-f]{40} \d+s gate started, so the nightly run was stopped during harness-sweep log=/);
  assert.ok(!r.ran("sweep.done"));
});

test("a lock pid that a process of the running suite now holds (pid reuse) is still a gate", (t) => {
  const r = job(t, {
    gatePrints: 'p="$(cat "@ROOT@/fixture-gate.pid" 2>/dev/null)"; [ -z "$p" ] || echo "lock $p"',
    suites: [["harness-sweep", 'set -m\nsleep 30 &\necho $! > "@ROOT@/fixture-gate.pid"\nsleep 5\nkill $!\ntouch "@ROOT@/sweep.done"']],
  });
  assert.equal(r.status, 0, r.stderr);
  assert.match(r.latest, / SKIPPED .* stopped during harness-sweep log=/);
  assert.ok(!r.ran("sweep.done"));
});

test("an answer that is neither gate nor no gate (exit 127) stops the running suite too", (t) => {
  const r = job(t, { gates: [1, 127], suites: [["replays", 'sleep 3\ntouch "@ROOT@/replays.done"']] });
  assert.equal(r.status, 0, r.stderr);
  assert.match(r.latest, / SKIPPED .* stopped during replays log=/);
  assert.ok(!r.ran("replays.done"));
});

test("a TERM to the job stops the suite and every process it moved to a group of its own", (t) => {
  const orphanPid = path.join(os.tmpdir(), `nightly-term-orphan-${process.pid}.pid`);
  const alive = (pid) => { try { process.kill(pid, 0); return true; } catch { return false; } };
  t.after(() => {
    try { process.kill(Number(fs.readFileSync(orphanPid, "utf8")), "SIGKILL"); } catch {}
    fs.rmSync(orphanPid, { force: true });
  });
  const suite = [
    `perl -e 'setpgrp(0,0); exec "sleep", "300"' &`,
    `echo $! > "${orphanPid}"`,
    'while [ "$(ps -o pgid= -p $! | tr -d " ")" = "$(ps -o pgid= -p $$ | tr -d " ")" ]; do sleep 0.05; done',
    "kill -TERM $PPID",
    "sleep 30",
  ].join("\n");
  const r = job(t, { suites: [["replays", suite]], env: { PARENTODO_NIGHTLY_KILL_GRACE_SECONDS: "2" } });
  const orphan = Number(fs.readFileSync(orphanPid, "utf8"));
  for (let i = 0; i < 20 && alive(orphan); i++) spawnSync("sleep", ["0.1"]);
  assert.ok(!alive(orphan), "the process in its own group is gone after the job ended: " + r.stderr);
});
