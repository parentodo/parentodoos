// nightly-replays-job.sh: waits while a gate runs, stops its run when a gate starts, and writes one result line.
const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { execFileSync, spawnSync } = require("node:child_process");
const test = require("node:test");
const { sealedEnv } = require("./lib/test-env");

const LINE = /^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d (PASS|FAIL|SKIPPED) [0-9a-f]{40} \d+s .+ log=\S+$/;

// gates: the exit codes the fake gate-running.sh returns, one per call; the last one repeats.
// gateOpensOn: a file; once it exists the fake reports a running gate (exit 0), whatever gates says.
// nightly: the body of the fake nightly-replays.sh.
function job(t, { gates, gateOpensOn, nightly, env = {} }) {
  const root = fs.realpathSync(fs.mkdtempSync(path.join(os.tmpdir(), "nightly-job-")));
  t.after(() => fs.rmSync(root, { recursive: true, force: true }));
  const repo = path.join(root, "repo");
  fs.mkdirSync(path.join(repo, "scripts", "build"), { recursive: true });
  for (const f of ["nightly-replays-job.sh", "build-paths.sh"]) fs.copyFileSync(path.join(__dirname, f), path.join(repo, "scripts", "build", f));
  execFileSync("git", ["init", "-q", "-b", "dev/build", repo]);
  execFileSync("git", ["-C", repo, "add", "-A"]);
  execFileSync("git", ["-C", repo, "-c", "user.name=t", "-c", "user.email=t@example.invalid", "commit", "-q", "-m", "first"]);
  const sha = execFileSync("git", ["-C", repo, "rev-parse", "HEAD"], { encoding: "utf8" }).trim();
  const state = path.join(root, "gate-state");
  fs.writeFileSync(state, gates.join("\n") + "\n");
  const gate = path.join(root, "gate-running.sh");
  fs.writeFileSync(gate, [
    "#!/bin/bash",
    'f="' + state + '"',
    ...(gateOpensOn ? ['[ ! -e "' + gateOpensOn(root) + '" ] || exit 0'] : []),
    'rc="$(sed -n 1p "$f")"',
    '[ "$(wc -l < "$f")" -le 1 ] || { tail -n +2 "$f" > "$f.n"; mv "$f.n" "$f"; }',
    'exit "$rc"', "",
  ].join("\n"), { mode: 0o755 });
  const out = path.join(root, "out");
  const latestDir = path.join(root, "lanes", "nightly-replays");
  const fakeNightly = path.join(root, "nightly.sh");
  fs.writeFileSync(fakeNightly, "#!/bin/bash\nset -e\n" + nightly.replace(/OUT/g, out) + "\n", { mode: 0o755 });
  const r = spawnSync("bash", [path.join(repo, "scripts", "build", "nightly-replays-job.sh")], {
    encoding: "utf8",
    env: sealedEnv({
      PARENTODO_NIGHTLY_GATE_CMD: gate, PARENTODO_NIGHTLY_CMD: fakeNightly, PARENTODO_NIGHTLY_DIR: out,
      PARENTODO_NIGHTLY_LATEST_DIR: latestDir, PARENTODO_NIGHTLY_POLL_SECONDS: "0.1", PARENTODO_NIGHTLY_WATCH_SECONDS: "0.1",
      PARENTODO_NIGHTLY_MAX_WAIT_SECONDS: "60", ...env,
    }),
  });
  const latestFile = path.join(latestDir, "latest.txt");
  const latest = fs.existsSync(latestFile) ? fs.readFileSync(latestFile, "utf8") : null;
  const verdictFile = path.join(latestDir, "last-verdict.txt");
  const verdict = fs.existsSync(verdictFile) ? fs.readFileSync(verdictFile, "utf8") : null;
  return { ...r, latest, verdict, sha, root, out };
}
const PASSING = 'mkdir -p OUT; touch "$0.ran"; echo "x PASS y 1s Replay runs passed: 3 run, 0 not run log=/tmp/n.log" > OUT/last-result.txt';

test("PASS: waits through a gate, then runs, and writes the PASS line with the head", (t) => {
  const r = job(t, { gates: [0, 0, 1], nightly: PASSING });
  assert.equal(r.status, 0, r.stderr);
  assert.match(r.latest.trim(), LINE);
  const [, status, sha, , what] = r.latest.trim().match(/^\S+ (\S+) (\S+) (\S+) (.*) log=/);
  assert.equal(status, "PASS");
  assert.equal(sha, r.sha);
  assert.equal(what, "Replay runs passed: 3 run, 0 not run");
  assert.ok(r.latest.trim().endsWith("log=/tmp/n.log"));
  assert.ok(fs.existsSync(path.join(r.root, "nightly.sh.ran")));
});

test("the line names the commit nightly-replays.sh tested, not the branch head at the end", (t) => {
  const tested = "abcdef0123456789abcdef0123456789abcdef01";
  const r = job(t, { gates: [1], nightly: PASSING.replace("x PASS y 1s", "x PASS " + tested + " 1s") });
  assert.equal(r.status, 0, r.stderr);
  assert.equal(r.latest.trim().split(" ")[2], tested);
});

test("exit 127 from gate-running.sh means unknown: it keeps waiting and never starts early", (t) => {
  const r = job(t, { gates: [127, 127, 1], nightly: PASSING });
  assert.equal(r.status, 0, r.stderr);
  assert.match(r.latest, / PASS /);
});

test("FAIL: a failing nightly gives a FAIL line and exit 1", (t) => {
  const r = job(t, { gates: [1], nightly: 'mkdir -p OUT; echo "x FAIL y 1s local-build exit 65 log=/tmp/f.log" > OUT/last-result.txt; exit 1' });
  assert.equal(r.status, 1);
  assert.match(r.latest.trim(), LINE);
  assert.match(r.latest.trim(), / FAIL [0-9a-f]{40} \d+s local-build exit 65 log=\/tmp\/f\.log$/);
});

test("FAIL: a nightly that wrote no result still gives a FAIL line", (t) => {
  const r = job(t, { gates: [1], nightly: "exit 2" });
  assert.equal(r.status, 1);
  assert.match(r.latest.trim(), LINE);
  assert.match(r.latest, / FAIL .*nightly-replays exit 2/);
});

test("a gate that starts mid-run stops the run (process group) and gives SKIPPED, not FAIL", (t) => {
  const r = job(t, { gates: [1, 1, 0], nightly: 'sleep 30; touch "$0.finished"' });
  assert.equal(r.status, 0, r.stderr);
  assert.match(r.latest.trim(), LINE);
  assert.match(r.latest, / SKIPPED [0-9a-f]{40} \d+s gate started/);
  const sleeping = spawnSync("pgrep", ["-f", r.root + "/nightly.sh"], { encoding: "utf8" });
  assert.notEqual(sleeping.status, 0, "the nightly process is gone");
});

test("a gate that lasts the whole wait gives SKIPPED", (t) => {
  const r = job(t, { gates: [0], nightly: PASSING, env: { PARENTODO_NIGHTLY_MAX_WAIT_SECONDS: "1" } });
  assert.equal(r.status, 0, r.stderr);
  assert.match(r.latest.trim(), LINE);
  assert.match(r.latest, / SKIPPED /);
  assert.ok(!fs.existsSync(path.join(r.root, "nightly.sh.ran")), "the nightly never started");
});

test("last-verdict.txt holds only PASS and FAIL: a SKIPPED night leaves it alone", (t) => {
  const fail = job(t, { gates: [1], nightly: "exit 2" });
  assert.match(fail.verdict, / FAIL /);
  assert.equal(fail.verdict, fail.latest);
  const pass = job(t, { gates: [1], nightly: PASSING });
  assert.match(pass.verdict, / PASS /);
  const skipped = job(t, { gates: [0], nightly: PASSING, env: { PARENTODO_NIGHTLY_MAX_WAIT_SECONDS: "1" } });
  assert.match(skipped.latest, / SKIPPED /);
  assert.equal(skipped.verdict, null, "a skipped night is no verdict");
});

test("a gate that starts mid-run gives the build its grace: TERM, wait for the whole group, then KILL", (t) => {
  // The leader (nightly-replays.sh) has only an EXIT trap and ends at once on TERM; its child cleans up for 2 s.
  // The gate starts only once both traps are set: a TERM before that would kill a process that never armed them.
  const nightly = 'trap \'touch "$0.leader-exit"\' EXIT\nbash -c \'trap "sleep 2; touch \\"$1\\"; exit 0" TERM; touch "$2"; while :; do sleep 0.2; done\' child "$0.cleaned" "$0.armed"';
  const r = job(t, { gates: [1], gateOpensOn: (root) => path.join(root, "nightly.sh.armed"), nightly, env: { PARENTODO_NIGHTLY_KILL_GRACE_SECONDS: "20" } });
  assert.equal(r.status, 0, r.stderr);
  assert.match(r.latest, / SKIPPED .*gate started/);
  assert.ok(fs.existsSync(path.join(r.root, "nightly.sh.leader-exit")));
  assert.ok(fs.existsSync(path.join(r.root, "nightly.sh.cleaned")), "the child's TERM cleanup ran before the KILL");
});
