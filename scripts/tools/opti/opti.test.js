"use strict";
// opti-run, opti-job and opti-job-run against a fake hc that runs the "remote" command here, with HOME set to a
// fixture opti home, a fixture git repo, and short poll intervals. Nothing reaches opti or the M4.
const { describe, it } = require("node:test");
const assert = require("node:assert/strict");
const { spawn, execFileSync } = require("node:child_process");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");

const TOOLS = __dirname;
const SHA_ABSENT = "0123456789abcdef0123456789abcdef01234567";

const FAKE_HC = `#!/bin/bash
# Test stand-in for hc: runs the remote command here with HOME=$FAKE_OPTI_HOME. FAKE_HC_DOWN_FILE holds how many
# more calls (only those holding FAKE_HC_DOWN_MATCH, when set) fail as unreachable; FAKE_HC_RUN=fail|noop makes
# "hc run" fail or return 0 without starting anything; FAKE_HC_CAP keeps only the first N bytes of exec output, as
# hc does; FAKE_HC_BANNER prints a login banner first. Like hc, "run" refuses a --name a live job holds. Each call's
# argv goes to $FAKE_OPTI_HOME/hc-argv.
set -uo pipefail
printf '%s\n' "$*" >> "$FAKE_OPTI_HOME/hc-argv"
if [ -n "\${FAKE_HC_DOWN_FILE:-}" ] && [ -s "$FAKE_HC_DOWN_FILE" ] && [[ "$*" == *"\${FAKE_HC_DOWN_MATCH:-}"* ]]; then
  n=$(cat "$FAKE_HC_DOWN_FILE")
  if [ "$n" -gt 0 ]; then echo $((n - 1)) > "$FAKE_HC_DOWN_FILE"; echo "hc: opti: host unreachable" >&2; exit 255; fi
fi
verb=$1; shift
bg= job=
while [ $# -gt 0 ]; do case $1 in --bg) bg=1; shift;; --no-notify|--outlive-parent) shift;; --on) shift 2;; --name) job=$2; shift 2;; *) break;; esac; done
if [ "$verb" = run ]; then
  case \${FAKE_HC_RUN:-} in fail) echo "hc: run refused" >&2; exit 1;; noop) exit 0;; esac
  held=$(awk -v n="$job" '$1 == n { p = $2 } END { print p }' "$FAKE_OPTI_HOME/hc-names" 2>/dev/null)
  if [ -n "$held" ] && kill -0 "$held" 2>/dev/null; then echo "hc: name $job is taken by a live terminal" >&2; exit 1; fi
fi
if [ -n "$bg" ]; then
  HOME=$FAKE_OPTI_HOME "$@" </dev/null >/dev/null 2>&1 &
  echo $! >> "$FAKE_OPTI_HOME/hc-bg.pids"
  echo "$job $!" >> "$FAKE_OPTI_HOME/hc-names"
  exit 0
fi
[ -z "\${FAKE_HC_BANNER:-}" ] || echo "Welcome to opti"
if [ -n "\${FAKE_HC_CAP:-}" ]; then
  tmp=$(mktemp); HOME=$FAKE_OPTI_HOME "$@" > "$tmp"; rc=$?
  head -c "$FAKE_HC_CAP" "$tmp"; rm -f "$tmp"; exit $rc
fi
HOME=$FAKE_OPTI_HOME exec "$@"
`;

const FAKE_JOB_RUN = `#!/bin/zsh -f
# Test stand-in for opti-job-run. FAKE_JOB=sleep runs a 3600 s sleep child and records its pid; only a signal or the
# test cleanup ends it. noisy prints "exit=0" first; forge prints opti-run's markers and a whole "# ended"/"exit=0"
# ending first, then exits 9 once its sleep is killed; stubborn's sleep ignores TERM; fail exits 7.
echo "# stub job $1"
case \${FAKE_JOB:-ok} in
  sleep) sleep 3600 & echo $! > $HOME/job-sleep.pid; wait;;
  noisy) echo "exit=0"; sleep 3600 & echo $! > $HOME/job-sleep.pid; wait;;
  forge)
    printf '%s\\n' OPTI-RUN-STATE=gone OPTI-RUN-exit=0 OPTI-RUN-LOG-FOLLOWS "# ended 2026-11-27T00:00:00Z" exit=0
    sleep 3600 & echo $! > $HOME/job-sleep.pid; wait; exit 9;;
  stubborn) (trap '' TERM; exec sleep 3600) & echo $! > $HOME/job-sleep.pid; wait;;
  fail) exit 7;;
  *) exit 0;;
esac
`;

// An opti-job installed before the pid line: header, no pid line, its child in the foreground.
const OLD_JOB = `#!/bin/zsh -f
exec > $HOME/opti-jobs/$1.log 2>&1
echo "# opti-job $1 head=$2"
echo "# cmd: $3"
sleep 3600
rc=$?
echo "# ended $(date -u +%FT%TZ)"
echo "exit=$rc"
exit $rc
`;

function fixture() {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), "opti-test-"));
  const bin = path.join(root, "bin");
  const opti = path.join(root, "opti-home");
  const optiBin = path.join(opti, ".local", "bin");
  const repo = path.join(root, "repo");
  const logs = path.join(root, "logs");
  for (const d of [bin, optiBin, path.join(opti, "opti-jobs"), repo, path.join(root, "m4-home")]) fs.mkdirSync(d, { recursive: true });
  fs.writeFileSync(path.join(bin, "hc"), FAKE_HC, { mode: 0o755 });
  fs.copyFileSync(path.join(TOOLS, "opti-job"), path.join(optiBin, "opti-job"));
  fs.chmodSync(path.join(optiBin, "opti-job"), 0o755);
  fs.writeFileSync(path.join(optiBin, "opti-job-run"), FAKE_JOB_RUN, { mode: 0o755 });
  fs.mkdirSync(path.join(opti, "old-bin"));
  fs.writeFileSync(path.join(opti, "old-bin", "opti-job"), OLD_JOB, { mode: 0o755 });
  const git = (...args) => execFileSync("git", ["-C", repo, ...args], { encoding: "utf8" }).trim();
  git("init", "-q");
  git("-c", "user.name=t", "-c", "user.email=t@t", "commit", "-q", "--allow-empty", "-m", "fixture");
  const sha = git("rev-parse", "HEAD");
  git("update-ref", "refs/remotes/origin/dev/build", sha);
  const env = {
    PATH: `${bin}:/usr/bin:/bin:/usr/sbin:/sbin`,
    HOME: path.join(root, "m4-home"),
    LANG: "en_US.UTF-8",
    TMPDIR: root,
    FAKE_OPTI_HOME: opti,
    OPTI_RUN_REPO: repo,
    OPTI_RUN_LOG_DIR: logs,
    OPTI_RUN_POLL: "1",
    OPTI_RUN_START_POLL: "1",
    OPTI_JOB_SLOT_POLL: "1",
  };
  return { root, opti, optiBin, logs, sha, env, groups: [], jobLog: (name) => path.join(opti, "opti-jobs", `${name}.log`) };
}

function cleanup(fx) {
  for (const pgid of fx.groups) {
    try { process.kill(-pgid, "SIGKILL"); } catch {}
  }
  for (const f of ["job-sleep.pid", "hc-bg.pids"]) {
    const p = path.join(fx.opti, f);
    if (!fs.existsSync(p)) continue;
    for (const pid of fs.readFileSync(p, "utf8").split(/\s+/).filter(Boolean)) {
      try { process.kill(Number(pid), "SIGKILL"); } catch {}
    }
  }
  fs.rmSync(fx.root, { recursive: true, force: true });
}

// Runs a command in its own process group; past boundMs the group is killed and timedOut is set.
function run(cmd, args, { env, boundMs, groups = [] }) {
  return new Promise((resolve) => {
    const child = spawn(cmd, args, { env, detached: true, stdio: ["ignore", "pipe", "pipe"] });
    groups.push(child.pid);
    let stdout = "";
    let stderr = "";
    child.stdout.on("data", (d) => { stdout += d; });
    child.stderr.on("data", (d) => { stderr += d; });
    let timedOut = false;
    const timer = setTimeout(() => {
      timedOut = true;
      try { process.kill(-child.pid, "SIGKILL"); } catch {}
    }, boundMs);
    child.on("error", (error) => {
      clearTimeout(timer);
      resolve({ code: null, signal: null, stdout, stderr: String(error), timedOut });
    });
    child.on("close", (code, signal) => {
      clearTimeout(timer);
      resolve({ code, signal, stdout, stderr, timedOut });
    });
  });
}

const optiRun = (fx, args, extraEnv = {}) =>
  run(path.join(TOOLS, "opti-run"), args, { env: { ...fx.env, ...extraEnv }, boundMs: 300_000, groups: fx.groups });

// Resolves once pred() holds, polled every 200 ms; rejects past boundMs.
function until(pred, boundMs, what) {
  return new Promise((resolve, reject) => {
    const started = process.hrtime.bigint();
    const iv = setInterval(() => {
      if (pred()) { clearInterval(iv); resolve(); return; }
      if (Number(process.hrtime.bigint() - started) / 1e6 > boundMs) { clearInterval(iv); reject(new Error(`never: ${what}`)); }
    }, 200);
  });
}

const alive = (pid) => {
  try {
    return !/^Z/.test(execFileSync("ps", ["-o", "stat=", "-p", String(pid)], { encoding: "utf8" }).trim());
  } catch {
    return false;
  }
};

function startJob(fx, name, fakeJob, extraEnv = {}, jobPath = path.join(fx.optiBin, "opti-job")) {
  const job = spawn(jobPath, [name, fx.sha, "true"], {
    env: { ...fx.env, HOME: fx.opti, FAKE_JOB: fakeJob, ...extraEnv },
    detached: true,
    stdio: "ignore",
  });
  fx.groups.push(job.pid);
  const exited = new Promise((resolve) => job.on("exit", (code, signal) => resolve({ code, signal })));
  return { job, exited };
}

const sleepPid = (fx) => Number(fs.readFileSync(path.join(fx.opti, "job-sleep.pid"), "utf8").trim());
const hasSleepPid = (fx) => {
  const p = path.join(fx.opti, "job-sleep.pid");
  return fs.existsSync(p) && fs.readFileSync(p, "utf8").trim() !== "";
};

const startOldJob = (fx, name) => startJob(fx, name, "", {}, path.join(fx.opti, "old-bin", "opti-job"));

// The number of status reads (hc exec calls) opti-run has made so far.
const polls = (fx) => {
  const p = path.join(fx.opti, "hc-argv");
  return fs.existsSync(p) ? fs.readFileSync(p, "utf8").split("\n").filter((l) => l.startsWith("exec ")).length : 0;
};

// Asserts that a --wait run is still waiting after three more status reads.
async function stillWaiting(fx, waiting, what) {
  let settled = false;
  waiting.then(() => { settled = true; });
  const seen = polls(fx);
  await until(() => settled || polls(fx) >= seen + 3, 300_000, `three more polls: ${what}`);
  assert.equal(settled, false, `--wait is still waiting: ${what}`);
}

const pause = (ms) => new Promise((resolve) => setTimeout(resolve, ms)); // bound-ok: a pause between two signals, limits no work

const opts = { concurrency: true, timeout: 900_000 };

describe("opti-run", opts, () => {
  it("--wait on a name with no job exits non-zero at once and names the job", async () => {
    const fx = fixture();
    try {
      const r = await optiRun(fx, ["--wait", "nojob"]);
      assert.equal(r.timedOut, false, "--wait returned instead of polling forever");
      assert.notEqual(r.code, 0, "exit is non-zero");
      assert.match(r.stderr, /no job nojob on opti/);
    } finally { cleanup(fx); }
  });

  it("--wait on a job that died with no exit= line fails with a message", async () => {
    const fx = fixture();
    try {
      const { job, exited } = startJob(fx, "died", "sleep");
      await until(() => hasSleepPid(fx), 300_000, "the job started its sleep child");
      process.kill(-job.pid, "SIGKILL");
      await exited;
      assert.doesNotMatch(fs.readFileSync(fx.jobLog("died"), "utf8"), /^exit=/m, "fixture: the log has no exit= line");
      const r = await optiRun(fx, ["--wait", "died"]);
      assert.equal(r.timedOut, false, "--wait returned instead of polling forever");
      assert.notEqual(r.code, 0, "exit is non-zero");
      assert.match(r.stderr, /died.*gone with no exit= line/);
    } finally { cleanup(fx); }
  });

  it("--wait keeps waiting through an unreachable opti and says so on stderr each poll", async () => {
    const fx = fixture();
    try {
      fs.writeFileSync(fx.jobLog("flaky"), "# opti-job flaky head=x\n# ended 2026-11-27T00:00:00Z\nexit=0\n");
      const down = path.join(fx.root, "hc-down");
      fs.writeFileSync(down, "2");
      const r = await optiRun(fx, ["--wait", "flaky"], { FAKE_HC_DOWN_FILE: down });
      assert.equal(r.code, 0, "the job's exit code once opti answers");
      assert.equal((r.stderr.match(/cannot reach opti/g) || []).length, 2, "one stderr line per failed poll");
    } finally { cleanup(fx); }
  });

  it("--wait on a finished job exits with its code and copies the log", async () => {
    const fx = fixture();
    try {
      fs.writeFileSync(fx.jobLog("done"), "# opti-job done head=x\n# ended 2026-11-27T00:00:00Z\nexit=7\n");
      const r = await optiRun(fx, ["--wait", "done"]);
      assert.equal(r.code, 7);
      assert.match(fs.readFileSync(path.join(fx.logs, "done.log"), "utf8"), /^exit=7$/m);
    } finally { cleanup(fx); }
  });

  it("start refuses on stderr when hc run fails", async () => {
    const fx = fixture();
    try {
      const r = await optiRun(fx, ["hcfail", fx.sha, "--", "true"], { FAKE_HC_RUN: "fail" });
      assert.notEqual(r.code, 0);
      assert.match(r.stderr, /hcfail.*not started/);
      assert.doesNotMatch(r.stdout, /started/);
    } finally { cleanup(fx); }
  });

  it("start fails naming the job when hc run returns 0 but the job never writes its log", async () => {
    const fx = fixture();
    try {
      const r = await optiRun(fx, ["nolog", fx.sha, "--", "true"], { FAKE_HC_RUN: "noop", OPTI_RUN_START_WAIT: "3" }); // bound-ok: drives the no-start path
      assert.notEqual(r.code, 0);
      assert.match(r.stderr, /nolog.*did not start/);
      assert.doesNotMatch(r.stdout, /started/);
    } finally { cleanup(fx); }
  });

  it("start confirms the job and --wait returns its exit code", async () => {
    const fx = fixture();
    try {
      const s = await optiRun(fx, ["okjob", fx.sha, "--", "true"], { FAKE_JOB: "fail" });
      assert.equal(s.code, 0, s.stderr);
      assert.match(s.stdout, /started opti-job-okjob/);
      const w = await optiRun(fx, ["--wait", "okjob"]);
      assert.equal(w.code, 7, "the stub job exits 7");
    } finally { cleanup(fx); }
  });

  it("start keeps the job running after the caller's terminal program ends", async () => {
    const fx = fixture();
    try {
      const r = await optiRun(fx, ["outlive", fx.sha, "--", "true"]);
      assert.equal(r.code, 0, r.stderr);
      const runs = fs.readFileSync(path.join(fx.opti, "hc-argv"), "utf8").split("\n").filter((l) => l.startsWith("run "));
      assert.equal(runs.length, 1, "one hc run call");
      const argv = runs[0].split(" ");
      assert.ok(argv.includes("--outlive-parent"), `hc run gets --outlive-parent: ${runs[0]}`);
      assert.ok(argv.indexOf("--outlive-parent") < argv.indexOf("/bin/zsh"), "as an hc option, before the command");
    } finally { cleanup(fx); }
  });

  it("start of a name whose job still runs refuses and keeps the live job's log", async () => {
    const fx = fixture();
    try {
      const first = await optiRun(fx, ["busy", fx.sha, "--", "true"], { FAKE_JOB: "sleep" });
      assert.equal(first.code, 0, first.stderr);
      await until(() => hasSleepPid(fx), 300_000, "the first job started its sleep child");
      const again = await optiRun(fx, ["busy", fx.sha, "--", "true"], { FAKE_JOB: "sleep" });
      assert.notEqual(again.code, 0);
      assert.match(again.stderr, /busy is still running on opti/);
      assert.ok(fs.existsSync(fx.jobLog("busy")), "the live job's log is still there");
    } finally { cleanup(fx); }
  });

  it("start confirms the job through a missed hc call and says so on stderr", async () => {
    const fx = fixture();
    try {
      const down = path.join(fx.root, "hc-down");
      fs.writeFileSync(down, "2");
      const r = await optiRun(fx, ["blip", fx.sha, "--", "true"], { FAKE_HC_DOWN_FILE: down, FAKE_HC_DOWN_MATCH: "grep -qx" });
      assert.equal(r.code, 0, r.stderr);
      assert.match(r.stdout, /started opti-job-blip/);
      assert.equal((r.stderr.match(/cannot reach opti while confirming/g) || []).length, 2, "one stderr line per missed check");
    } finally { cleanup(fx); }
  });

  it("--wait finds the exit code when hc cuts a long log", async () => {
    const fx = fixture();
    try {
      const body = Array.from({ length: 400 }, (_, i) => `test line ${i} ok`).join("\n");
      fs.writeFileSync(fx.jobLog("long"), `# opti-job long head=x\n${body}\n# ended 2026-11-27T00:00:00Z\nexit=1\n`);
      const r = await optiRun(fx, ["--wait", "long"], { FAKE_HC_CAP: "2048" });
      assert.equal(r.timedOut, false, "--wait returned instead of polling forever");
      assert.equal(r.code, 1, "the job's exit code");
    } finally { cleanup(fx); }
  });

  it("--wait follows a live job (other locale, its output holding exit=0) until it ends", async () => {
    const fx = fixture();
    try {
      const { job, exited } = startJob(fx, "live", "noisy", { LC_ALL: "ko_KR.UTF-8", LANG: "ko_KR.UTF-8" });
      await until(() => hasSleepPid(fx), 300_000, "the job started its sleep child");
      const waiting = optiRun(fx, ["--wait", "live"], { LC_ALL: "C" });
      await until(() => fs.existsSync(path.join(fx.logs, "live.log")), 300_000, "--wait polled once");
      process.kill(job.pid, "SIGTERM");
      await exited;
      const r = await waiting;
      assert.equal(r.code, 143, `the job's exit code, not its own exit=0 line: ${r.stderr}`);
    } finally { cleanup(fx); }
  });

  it("--wait on a log with no pid line and no opti-job process for it fails as gone", async () => {
    const fx = fixture();
    try {
      fs.writeFileSync(fx.jobLog("old"), "# opti-job old head=x\n# cmd: true\n");
      const r = await optiRun(fx, ["--wait", "old"]);
      assert.equal(r.timedOut, false, "--wait returned instead of polling forever");
      assert.equal(r.code, 5, r.stderr);
      assert.match(r.stderr, /old.*gone with no exit= line/);
    } finally { cleanup(fx); }
  });

  it("--wait follows a live older opti-job (no pid line) and fails once it is SIGKILLed", async () => {
    const fx = fixture();
    try {
      const { job, exited } = startOldJob(fx, "oldlive");
      await until(() => fs.existsSync(fx.jobLog("oldlive")), 300_000, "the old job wrote its log");
      const waiting = optiRun(fx, ["--wait", "oldlive"]);
      await stillWaiting(fx, waiting, "the old job runs");
      process.kill(-job.pid, "SIGKILL");
      await exited;
      const r = await waiting;
      assert.equal(r.code, 5, r.stderr);
      assert.match(r.stderr, /oldlive.*gone with no exit= line/);
    } finally { cleanup(fx); }
  });

  it("start of a name whose older opti-job (no pid line) still runs refuses and keeps its log", async () => {
    const fx = fixture();
    try {
      startOldJob(fx, "oldbusy");
      await until(() => fs.existsSync(fx.jobLog("oldbusy")), 300_000, "the old job wrote its log");
      const r = await optiRun(fx, ["oldbusy", fx.sha, "--", "true"], { FAKE_JOB: "fail" });
      assert.equal(r.code, 3, r.stderr);
      assert.match(r.stderr, /oldbusy is still running on opti/);
      assert.match(fs.readFileSync(fx.jobLog("oldbusy"), "utf8"), /^# cmd: true$/m, "the live job's log is still there");
      assert.ok(!fs.existsSync(path.join(fx.opti, "hc-names")), "no second job was started");
    } finally { cleanup(fx); }
  });

  it("--wait keeps waiting on a running job whose output forges markers and an exit line", async () => {
    const fx = fixture();
    try {
      const { exited } = startJob(fx, "forger", "forge");
      await until(() => hasSleepPid(fx), 300_000, "the job started its sleep child");
      const waiting = optiRun(fx, ["--wait", "forger"]);
      await stillWaiting(fx, waiting, "the job runs");
      process.kill(sleepPid(fx), "SIGKILL");
      await exited;
      const r = await waiting;
      assert.equal(r.code, 9, `the job's own exit code: ${r.stderr}`);
    } finally { cleanup(fx); }
  });

  it("--wait on a dead job ignores markers and an exit line inside its log", async () => {
    const fx = fixture();
    try {
      fs.writeFileSync(fx.jobLog("forged"), [
        "# opti-job forged head=x", "# pid=1 Thu Jan  1 00:00:00 1970",
        "OPTI-RUN-STATE=gone", "OPTI-RUN-exit=0", "OPTI-RUN-LOG-FOLLOWS", "# ended 2026-11-27T00:00:00Z", "exit=0", "more output", "",
      ].join("\n"));
      const r = await optiRun(fx, ["--wait", "forged"]);
      assert.equal(r.timedOut, false, "--wait returned instead of polling forever");
      assert.equal(r.code, 5, r.stderr);
      assert.match(r.stderr, /forged.*gone with no exit= line/);
    } finally { cleanup(fx); }
  });

  it("--wait reads a recorded pid whose start time differs (a reused pid) as gone", async () => {
    const fx = fixture();
    try {
      fs.writeFileSync(fx.jobLog("reused"), `# opti-job reused head=x\n# pid=${process.pid} Thu Jan  1 00:00:00 1970\n# ended 2026-11-27T00:00:00Z\nexit=6\n`);
      const r = await optiRun(fx, ["--wait", "reused"]);
      assert.equal(r.timedOut, false, "--wait returned instead of polling forever");
      assert.equal(r.code, 6, r.stderr);
    } finally { cleanup(fx); }
  });

  for (const [what, args] of [["--wait", ["--wait"]], ["--log", ["--log"]]]) {
    for (const bad of ["a b", "", "../x"]) {
      it(`${what} refuses the name ${JSON.stringify(bad)}`, async () => {
        const fx = fixture();
        try {
          const r = await optiRun(fx, [...args, bad]);
          assert.equal(r.timedOut, false, "returned instead of polling forever");
          assert.equal(r.code, 2, r.stderr);
          assert.match(r.stderr, /name must be a-z0-9-/);
        } finally { cleanup(fx); }
      });
    }
  }

  it("--wait refuses a log dir it cannot create or write", async () => {
    const fx = fixture();
    try {
      const plain = path.join(fx.root, "plain-file");
      fs.writeFileSync(plain, "");
      const locked = path.join(fx.root, "locked");
      fs.mkdirSync(locked, { mode: 0o555 });
      fs.writeFileSync(fx.jobLog("done"), "# opti-job done head=x\n# ended 2026-11-27T00:00:00Z\nexit=0\n");
      for (const dir of [path.join(plain, "logs"), locked]) {
        const r = await optiRun(fx, ["--wait", "done"], { OPTI_RUN_LOG_DIR: dir });
        assert.equal(r.timedOut, false, `returned instead of polling forever: ${dir}`);
        assert.equal(r.code, 2, r.stderr);
        assert.match(r.stderr, /cannot write the log dir/);
      }
    } finally { cleanup(fx); }
  });

  it("start of a name with a finished log of the same name and sha does not take the old log as the start", async () => {
    const fx = fixture();
    try {
      fs.writeFileSync(fx.jobLog("again"), `# opti-job again head=${fx.sha}\n# pid=1 Thu Jan  1 00:00:00 1970\n# ended 2026-11-27T00:00:00Z\nexit=0\n`);
      const r = await optiRun(fx, ["again", fx.sha, "--", "true"], { FAKE_HC_RUN: "noop", OPTI_RUN_START_WAIT: "3" }); // bound-ok: drives the no-start path
      assert.equal(r.code, 3, r.stderr);
      assert.match(r.stderr, /again.*did not start/);
      assert.doesNotMatch(r.stdout, /started/);
    } finally { cleanup(fx); }
  });

  it("--wait reads its markers past a login banner", async () => {
    const fx = fixture();
    try {
      const r = await optiRun(fx, ["--wait", "nobanner"], { FAKE_HC_BANNER: "1" });
      assert.equal(r.timedOut, false, "--wait returned instead of polling forever");
      assert.match(r.stderr, /no job nobanner on opti/);
    } finally { cleanup(fx); }
  });

  it("an unknown commit is refused on stderr", async () => {
    const fx = fixture();
    try {
      const r = await optiRun(fx, ["badsha", SHA_ABSENT, "--", "true"]);
      assert.equal(r.code, 2);
      assert.equal(r.stdout, "");
      assert.match(r.stderr, /unknown commit/);
    } finally { cleanup(fx); }
  });
});

describe("opti-job", opts, () => {
  for (const [signal, n] of [["SIGTERM", 15], ["SIGHUP", 1], ["SIGINT", 2]]) {
    it(`${signal} stops the job's children and ends the log with exit=${128 + n}`, async () => {
      const fx = fixture();
      try {
        const name = `sig${n}`;
        const { job, exited } = startJob(fx, name, "sleep");
        await until(() => hasSleepPid(fx), 300_000, "the job started its sleep child");
        const child = sleepPid(fx);
        process.kill(job.pid, signal);
        const end = await Promise.race([
          exited,
          new Promise((resolve) => setTimeout(() => resolve("still running"), 300_000).unref()),
        ]);
        assert.deepEqual(end, { code: 128 + n, signal: null }, "opti-job exits 128+signal");
        const lines = fs.readFileSync(fx.jobLog(name), "utf8").trim().split("\n");
        assert.match(lines.at(-2), /^# ended /);
        assert.equal(lines.at(-1), `exit=${128 + n}`);
        await until(() => !alive(child), 300_000, "the sleep child is gone");
      } finally { cleanup(fx); }
    });
  }

  const ended = (exited) => Promise.race([
    exited,
    new Promise((resolve) => setTimeout(() => resolve("still running"), 300_000).unref()),
  ]);

  it("TERM, then INT during the stop, still stops a TERM-ignoring child and ends the log with exit=143", async () => {
    const fx = fixture();
    try {
      const { job, exited } = startJob(fx, "twice", "stubborn");
      await until(() => hasSleepPid(fx), 300_000, "the job started its sleep child");
      const child = sleepPid(fx);
      process.kill(job.pid, "SIGTERM");
      await pause(1000);
      process.kill(job.pid, "SIGINT");
      assert.deepEqual(await ended(exited), { code: 143, signal: null }, "opti-job exits with the first signal's code");
      assert.equal(fs.readFileSync(fx.jobLog("twice"), "utf8").trim().split("\n").at(-1), "exit=143");
      await until(() => !alive(child), 300_000, "the TERM-ignoring child is gone");
    } finally { cleanup(fx); }
  });

  it("TERM during the wait for a free slot ends the job at once with exit=143", async () => {
    const fx = fixture();
    try {
      const J = path.join(fx.opti, "opti-jobs");
      for (const s of [0, 1]) {
        const ready = path.join(fx.root, `slot${s}-held`);
        const holder = spawn("lockf", ["-k", path.join(J, `.lock${s}`), "/bin/sh", "-c", 'touch "$0"; exec sleep 3600', ready], { detached: true, stdio: "ignore" });
        fx.groups.push(holder.pid);
        await until(() => fs.existsSync(ready), 300_000, `slot ${s} is held`);
      }
      const { job, exited } = startJob(fx, "queued", "ok", { OPTI_JOB_SLOT_POLL: "3600" });
      const slotSleep = () => { try { execFileSync("pgrep", ["-P", String(job.pid), "-x", "sleep"]); return true; } catch { return false; } };
      await until(slotSleep, 300_000, "the job sleeps until a slot frees");
      process.kill(job.pid, "SIGTERM");
      assert.deepEqual(await ended(exited), { code: 143, signal: null }, "opti-job exits 143");
      assert.equal(fs.readFileSync(fx.jobLog("queued"), "utf8").trim().split("\n").at(-1), "exit=143");
    } finally { cleanup(fx); }
  });
});

describe("opti-job-run", opts, () => {
  function clone(fx) {
    const origin = path.join(fx.root, "origin.git");
    execFileSync("git", ["clone", "-q", "--bare", fx.env.OPTI_RUN_REPO, origin]);
    execFileSync("git", ["clone", "-q", origin, path.join(fx.opti, "review-clone")]);
    return origin;
  }
  const jobRun = (fx) =>
    run(path.join(TOOLS, "opti-job-run"), ["j", SHA_ABSENT, "true"], { env: { ...fx.env, HOME: fx.opti }, boundMs: 300_000 });

  it("a sha missing from the clone after fetch is refused with a message", async () => {
    const fx = fixture();
    try {
      clone(fx);
      const r = await jobRun(fx);
      assert.equal(r.code, 95);
      assert.match(r.stdout, new RegExp(`^# REFUSED: sha ${SHA_ABSENT} not on the opti clone after fetch$`, "m"));
    } finally { cleanup(fx); }
  });

  it("no review clone is refused with a message", async () => {
    const fx = fixture();
    try {
      const r = await jobRun(fx);
      assert.equal(r.code, 98);
      assert.match(r.stdout, /^# REFUSED: .*review-clone/m);
    } finally { cleanup(fx); }
  });

  it("a failed fetch is refused with a message", async () => {
    const fx = fixture();
    try {
      fs.rmSync(clone(fx), { recursive: true });
      const r = await jobRun(fx);
      assert.equal(r.code, 96);
      assert.match(r.stdout, /^# REFUSED: git fetch/m);
    } finally { cleanup(fx); }
  });
});
