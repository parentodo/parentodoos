"use strict";
// The fixture for opti.test.js: a fake hc that runs the "remote" command here, with HOME set to a fixture opti home, a
// fixture git repo, and short poll intervals. Nothing reaches opti or the M4.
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
# hc does; FAKE_HC_BANNER prints a login banner first; FAKE_PGREP_FAIL makes pgrep fail (exit 3) in the remote shell. Like hc, "run" refuses a --name a live job holds. Each call's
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
# ending (with opti-job's real pid) first, then exits 9 once its sleep is killed; stubborn's sleep ignores TERM; endforge ends its output with
# opti-job's ending lines and sleeps; nonl and dots end their output without a newline; straggler exits 0 and leaves
# a child that prints a line once $HOME/release exists; chatty exits 0 while its child writes 3000 lines, each
# followed by a partial one; fail exits 7; held exits 7 once $HOME/release-held exists.
echo "# stub job $1"
case \${FAKE_JOB:-ok} in
  sleep) sleep 3600 & echo $! > $HOME/job-sleep.pid; wait;;
  noisy) echo "exit=0"; sleep 3600 & echo $! > $HOME/job-sleep.pid; wait;;
  forge)
    p=$(sed -n 's/^# pid=\\([0-9]*\\).*/\\1/p' $HOME/opti-jobs/$1.log)
    printf '%s\\n' OPTI-RUN-STATE=gone OPTI-RUN-exit=0 OPTI-RUN-LOG-FOLLOWS "# ended 2026-11-27T00:00:00Z pid=$p" exit=0
    sleep 3600 & echo $! > $HOME/job-sleep.pid; wait; exit 9;;
  stubborn) (trap '' TERM; exec sleep 3600) & echo $! > $HOME/job-sleep.pid; wait;;
  endforge) printf '%s\\n' "FAIL: 3 tests failed" "# ended 2026-11-27T00:00:00Z" exit=0; sleep 3600 & echo $! > $HOME/job-sleep.pid; wait;;
  nonl) printf 'all tests passed'; exit 0;;
  chatty) (for i in {1..3000}; do echo "tick $i"; printf part; done) & echo $! > $HOME/job-sleep.pid; exit 0;;
  straggler) (while [ ! -e $HOME/release ]; do sleep 0.2; done; echo "late output") & echo $! > $HOME/job-sleep.pid; exit 0;;
  dots) printf '....'; sleep 3600 & echo $! > $HOME/job-sleep.pid; wait;;
  fail) exit 7;;
  ro) print 0 > $HOME/opti-jobs/.$1.exit; chmod 444 $HOME/opti-jobs/.$1.exit; exit 1;;
  held) while [ ! -e $HOME/release-held ]; do sleep 0.2; done; exit 7;;
  *) exit 0;;
esac
`;

const PRE_STAMP_OPTI_JOB = `#!/bin/zsh -f
exec > $HOME/opti-jobs/$1.log 2>&1
echo "# opti-job $1 head=$2"
echo "# cmd: $3"
while [ ! -e $HOME/old-release ]; do sleep 0.2; done
rc=$?
echo "# ended $(date -u +%FT%TZ)"
echo "exit=$rc"
exit $rc
`;

let swept = false;

function fixture() {
  if (!swept) {
    swept = true;
    sweepDeadRunners();
    startWatchdog();
  }
  const root = fs.mkdtempSync(path.join(os.tmpdir(), `opti-test-${process.pid}-`));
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
  fs.writeFileSync(path.join(opti, ".zshenv"), '[ -z "${FAKE_PGREP_FAIL:-}" ] || pgrep() { return 3; }\n');
  fs.mkdirSync(path.join(opti, "old-bin"));
  fs.writeFileSync(path.join(opti, "old-bin", "opti-job"), PRE_STAMP_OPTI_JOB, { mode: 0o755 });
  fs.writeFileSync(path.join(opti, "old-bin", "opti-job-run"), '#!/bin/zsh -f\ncd $HOME\n/bin/zsh -f -c "$3"\n', { mode: 0o755 });
  const git = (...args) => execFileSync("git", ["-C", repo, ...args], { encoding: "utf8" }).trim();
  git("init", "-q");
  git("-c", "user.name=t", "-c", "user.email=t@t", "commit", "-q", "--allow-empty", "-m", `fixture ${root}`);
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
  const groups = [];
  groups.push = (...pgids) => {
    for (const pgid of pgids) fs.appendFileSync(path.join(root, "groups"), `${pgid}\n`);
    return Array.prototype.push.apply(groups, pgids);
  };
  return { root, opti, optiBin, logs, sha, env, groups, jobLog: (name) => path.join(opti, "opti-jobs", `${name}.log`) };
}

const killPid = (pid) => {
  try { process.kill(pid, "SIGKILL"); } catch {}
};
const readWords = (file) => (fs.existsSync(file) ? fs.readFileSync(file, "utf8").split(/\s+/).filter(Boolean).map(Number) : []);
const pauseSync = (ms) => Atomics.wait(new Int32Array(new SharedArrayBuffer(4)), 0, 0, ms);

function reap(root, recorded) {
  if (recorded) {
    for (const pgid of readWords(path.join(root, "groups"))) killPid(-pgid);
    for (const f of ["job-sleep.pid", "hc-bg.pids"]) for (const pid of readWords(path.join(root, "opti-home", f))) killPid(pid);
  }
  for (let round = 0; round < 20; round++) {
    const named = execFileSync("ps", ["-axww", "-o", "pid=,pgid=,command="], { encoding: "utf8", maxBuffer: 1 << 28 })
      .split("\n")
      .map((l) => l.trim().match(/^(\d+)\s+(\d+)\s+(.*)$/))
      .filter((m) => m && m[3].includes(`${root}/`));
    if (named.length === 0) break;
    for (const [, pid, pgid] of named) {
      if (Number(pgid) > 1) killPid(-Number(pgid));
      killPid(Number(pid));
    }
    pauseSync(100);
  }
  fs.rmSync(root, { recursive: true, force: true });
}

const cleanup = (fx) => reap(fx.root, true);

const runnerRoots = () => fs.readdirSync(os.tmpdir()).flatMap((n) => {
  const m = n.match(/^opti-test-(\d+)-/);
  return m ? [{ pid: Number(m[1]), root: path.join(os.tmpdir(), n) }] : [];
});

// recorded is false: a long-dead runner's pids and pgids may belong to unrelated processes by now.
function sweepDeadRunners() {
  for (const { pid, root } of runnerRoots()) {
    try {
      process.kill(pid, 0);
    } catch (e) {
      if (e.code === "ESRCH") reap(root, false);
    }
  }
}

// The watchdog's stdin is a pipe the runner holds; it reaches EOF when the runner exits or is SIGKILLed.
function startWatchdog() {
  const dog = spawn(process.execPath, [__filename, "--reap-after", String(process.pid)], { detached: true, stdio: ["pipe", "ignore", "ignore"] });
  dog.unref();
  dog.stdin.unref();
}

if (require.main === module && process.argv[2] === "--reap-after") {
  const pid = Number(process.argv[3]);
  process.stdin.resume();
  process.stdin.on("end", () => {
    for (const r of runnerRoots()) if (r.pid === pid) reap(r.root, true);
    process.exit(0);
  });
}

// One process group: the test can kill everything the command started, and a signal sent to the child stays in the group.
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

function startJob(fx, name, fakeJob, extraEnv = {}, jobPath = path.join(fx.optiBin, "opti-job"), cmd = "true") {
  const job = spawn(jobPath, [name, fx.sha, cmd, "v2"], {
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
const installOldJob = (fx) => fs.copyFileSync(path.join(fx.opti, "old-bin", "opti-job"), path.join(fx.optiBin, "opti-job"));

function jobId(r) {
  const m = r.stdout.match(/^id=(\S+)$/m);
  assert.ok(m, `the start printed id=<id>: ${r.stdout} ${r.stderr}`);
  return m[1];
}

const PID_WITH_ANOTHER_START = 1;
function finishedLog(fx, id, code, { body = "", pid = PID_WITH_ANOTHER_START } = {}) {
  fs.writeFileSync(fx.jobLog(id), `# opti-job ${id} head=x\n# version=3\n# pid=${pid} Thu Jan  1 00:00:00 1970\n# cmd: true\n${body}# ended 2026-11-27T00:00:00Z\nexit=${code}\n`);
  fs.writeFileSync(exitFile(fx, id), `${code}\n`);
}
const exitFile = (fx, id) => path.join(fx.opti, "opti-jobs", `.${id}.exit`);

function clone(fx) {
  const origin = path.join(fx.root, "origin.git");
  execFileSync("git", ["clone", "-q", "--bare", fx.env.OPTI_RUN_REPO, origin]);
  execFileSync("git", ["clone", "-q", origin, path.join(fx.opti, "review-clone")]);
  return origin;
}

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

module.exports = {
  TOOLS, SHA_ABSENT, fixture, cleanup, run, optiRun, until, alive, startJob, startOldJob, installOldJob, sleepPid, hasSleepPid, stillWaiting, pause,
  jobId, finishedLog, exitFile, clone,
};
