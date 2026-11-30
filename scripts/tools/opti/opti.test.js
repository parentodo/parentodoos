"use strict";
// opti-run, opti-job and opti-job-run against the fake hc of opti-fixture.js. Nothing reaches opti or the M4.
const { describe, it } = require("node:test");
const assert = require("node:assert/strict");
const { spawn, execFileSync } = require("node:child_process");
const fs = require("node:fs");
const path = require("node:path");
const {
  TOOLS, SHA_ABSENT, fixture, cleanup, run, optiRun, until, alive, startJob, startOldJob, sleepPid, hasSleepPid, stillWaiting, pause,
  jobId, finishedLog, exitFile, clone,
} = require("./opti-fixture.js");

const opts = { concurrency: true, timeout: 900_000 };

describe("opti-run", opts, () => {
  it("--wait on a name with no job exits non-zero at once and names the job", async () => {
    const fx = fixture();
    try {
      const r = await optiRun(fx, ["--wait", "nojob-0a0b0c"]);
      assert.equal(r.timedOut, false, "--wait returned instead of polling forever");
      assert.notEqual(r.code, 0, "exit is non-zero");
      assert.match(r.stderr, /no job nojob-0a0b0c on opti/);
    } finally { cleanup(fx); }
  });

  it("--wait on a job that died with no exit= line fails with a message", async () => {
    const fx = fixture();
    try {
      const { job, exited } = startJob(fx, "died-0a0b0c", "sleep");
      await until(() => hasSleepPid(fx), 300_000, "the job started its sleep child");
      process.kill(-job.pid, "SIGKILL");
      await exited;
      assert.doesNotMatch(fs.readFileSync(fx.jobLog("died-0a0b0c"), "utf8"), /^exit=/m, "fixture: the log has no exit= line");
      const r = await optiRun(fx, ["--wait", "died-0a0b0c"]);
      assert.equal(r.timedOut, false, "--wait returned instead of polling forever");
      assert.notEqual(r.code, 0, "exit is non-zero");
      assert.match(r.stderr, /died-0a0b0c.*gone with no exit/);
    } finally { cleanup(fx); }
  });

  it("--wait keeps waiting through an unreachable opti and says so on stderr each poll", async () => {
    const fx = fixture();
    try {
      finishedLog(fx, "flaky-0a0b0c", 0);
      const down = path.join(fx.root, "hc-down");
      fs.writeFileSync(down, "2");
      const r = await optiRun(fx, ["--wait", "flaky-0a0b0c"], { FAKE_HC_DOWN_FILE: down });
      assert.equal(r.code, 0, "the job's exit code once opti answers");
      assert.equal((r.stderr.match(/cannot reach opti/g) || []).length, 2, "one stderr line per failed poll");
    } finally { cleanup(fx); }
  });

  it("--wait on a finished job exits with its code and copies the log", async () => {
    const fx = fixture();
    try {
      finishedLog(fx, "done-0a0b0c", 7);
      const r = await optiRun(fx, ["--wait", "done-0a0b0c"]);
      assert.equal(r.code, 7);
      assert.match(fs.readFileSync(path.join(fx.logs, "done-0a0b0c.log"), "utf8"), /^exit=7$/m);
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
      assert.ok(r.stderr.includes(`opti-run --log ${jobId(r)}`), `the message names the job id: ${r.stderr}`);
      assert.doesNotMatch(r.stdout, /started/);
    } finally { cleanup(fx); }
  });

  it("start confirms the job and --wait returns its exit code", async () => {
    const fx = fixture();
    try {
      const s = await optiRun(fx, ["okjob", fx.sha, "--", "true"], { FAKE_JOB: "fail" });
      assert.equal(s.code, 0, s.stderr);
      assert.match(s.stdout, /started opti-job-okjob/);
      const w = await optiRun(fx, ["--wait", jobId(s)]);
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
      finishedLog(fx, "long-0a0b0c", 1, { body: `${body}\n` });
      const r = await optiRun(fx, ["--wait", "long-0a0b0c"], { FAKE_HC_CAP: "2048" });
      assert.equal(r.timedOut, false, "--wait returned instead of polling forever");
      assert.equal(r.code, 1, "the job's exit code");
    } finally { cleanup(fx); }
  });

  it("--wait follows a live job (other locale, its output holding exit=0) until it ends", async () => {
    const fx = fixture();
    try {
      const { job, exited } = startJob(fx, "live-0a0b0c", "noisy", { LC_ALL: "ko_KR.UTF-8", LANG: "ko_KR.UTF-8" });
      await until(() => hasSleepPid(fx), 300_000, "the job started its sleep child");
      const waiting = optiRun(fx, ["--wait", "live-0a0b0c"], { LC_ALL: "C" });
      await until(() => fs.existsSync(path.join(fx.logs, "live-0a0b0c.log")), 300_000, "--wait polled once");
      process.kill(job.pid, "SIGTERM");
      await exited;
      const r = await waiting;
      assert.equal(r.code, 143, `the job's exit code, not its own exit=0 line: ${r.stderr}`);
    } finally { cleanup(fx); }
  });

  it("--wait on a log without the version stamp and no opti-job process for it exits 6", async () => {
    const fx = fixture();
    try {
      fs.writeFileSync(fx.jobLog("old-0a0b0c"), "# opti-job old-0a0b0c head=x\n# cmd: true\n");
      const r = await optiRun(fx, ["--wait", "old-0a0b0c"]);
      assert.equal(r.timedOut, false, "--wait returned instead of polling forever");
      assert.equal(r.code, 6, r.stderr);
      assert.match(r.stderr, /old-0a0b0c ran under an older opti-job.*cannot be trusted/);
    } finally { cleanup(fx); }
  });

  it("--wait follows a live older opti-job (no pid line) and fails once it is SIGKILLed", async () => {
    const fx = fixture();
    try {
      const { job, exited } = startOldJob(fx, "oldlive-0a0b0c");
      await until(() => fs.existsSync(fx.jobLog("oldlive-0a0b0c")), 300_000, "the old job wrote its log");
      const waiting = optiRun(fx, ["--wait", "oldlive-0a0b0c"]);
      await stillWaiting(fx, waiting, "the old job runs");
      process.kill(-job.pid, "SIGKILL");
      await exited;
      const r = await waiting;
      assert.equal(r.code, 6, r.stderr);
      assert.match(r.stderr, /oldlive-0a0b0c ran under an older opti-job.*cannot be trusted/);
    } finally { cleanup(fx); }
  });

  it("--wait on a log with no pid line keeps waiting and says so when pgrep fails on opti", async () => {
    const fx = fixture();
    try {
      fs.writeFileSync(fx.jobLog("nopgrep-0a0b0c"), "# opti-job nopgrep-0a0b0c head=x\n# cmd: true\n# ended 2026-11-27T00:00:00Z\nexit=0\n");
      const waiting = optiRun(fx, ["--wait", "nopgrep-0a0b0c"], { FAKE_PGREP_FAIL: "1" });
      await stillWaiting(fx, waiting, "pgrep fails");
      process.kill(-fx.groups.at(-1), "SIGKILL");
      assert.match((await waiting).stderr, /nopgrep-0a0b0c.*pgrep failed on opti, so opti-run cannot tell if it still runs/);
    } finally { cleanup(fx); }
  });

  it("--wait keeps waiting on a running job whose output forges markers and an exit line", async () => {
    const fx = fixture();
    try {
      const { exited } = startJob(fx, "forger-0a0b0c", "forge");
      await until(() => hasSleepPid(fx), 300_000, "the job started its sleep child");
      const waiting = optiRun(fx, ["--wait", "forger-0a0b0c"]);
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
      fs.writeFileSync(fx.jobLog("forged-0a0b0c"), [
        "# opti-job forged-0a0b0c head=x", "# version=3", "# pid=1 Thu Jan  1 00:00:00 1970",
        "OPTI-RUN-STATE=gone", "OPTI-RUN-exit=0", "OPTI-RUN-LOG-FOLLOWS", "# ended 2026-11-27T00:00:00Z", "exit=0", "more output", "",
      ].join("\n"));
      const r = await optiRun(fx, ["--wait", "forged-0a0b0c"]);
      assert.equal(r.timedOut, false, "--wait returned instead of polling forever");
      assert.equal(r.code, 5, r.stderr);
      assert.match(r.stderr, /forged-0a0b0c.*gone with no exit/);
    } finally { cleanup(fx); }
  });

  it("--wait reads a recorded pid whose start time differs (a reused pid) as gone", async () => {
    const fx = fixture();
    try {
      finishedLog(fx, "reused-0a0b0c", 6, { pid: process.pid });
      const r = await optiRun(fx, ["--wait", "reused-0a0b0c"]);
      assert.equal(r.timedOut, false, "--wait returned instead of polling forever");
      assert.equal(r.code, 6, r.stderr);
    } finally { cleanup(fx); }
  });

  it("--wait on a SIGKILLed job whose output ends like opti-job's own ending fails as gone", async () => {
    const fx = fixture();
    try {
      const { job, exited } = startJob(fx, "endforge-0a0b0c", "endforge");
      await until(() => hasSleepPid(fx), 300_000, "the job started its sleep child");
      process.kill(-job.pid, "SIGKILL");
      await exited;
      assert.match(fs.readFileSync(fx.jobLog("endforge-0a0b0c"), "utf8"), /^# ended 2026-11-27T00:00:00Z\nexit=0\n$/m, "fixture: the log ends with the job's own ending lines");
      const r = await optiRun(fx, ["--wait", "endforge-0a0b0c"]);
      assert.equal(r.code, 5, r.stderr);
      assert.match(r.stderr, /endforge-0a0b0c.*gone with no exit/);
    } finally { cleanup(fx); }
  });

  it("--wait reads the exit code of a job whose leftover child writes to the log after the ending", async () => {
    const fx = fixture();
    try {
      const { exited } = startJob(fx, "straggler-0a0b0c", "straggler");
      assert.deepEqual(await exited, { code: 0, signal: null });
      fs.writeFileSync(path.join(fx.opti, "release"), "");
      await until(() => /late output\n$/.test(fs.readFileSync(fx.jobLog("straggler-0a0b0c"), "utf8")), 300_000, "the leftover child wrote after the ending");
      const r = await optiRun(fx, ["--wait", "straggler-0a0b0c"]);
      assert.equal(r.code, 0, r.stderr);
    } finally { cleanup(fx); }
  });

  it("--wait reads exit 0 of jobs whose leftover child writes to the log while opti-job writes its ending", async () => {
    const fx = fixture();
    try {
      const names = Array.from({ length: 12 }, (_, i) => `chatty${i}-0a0b0c`);
      for (const name of names) {
        const { exited } = startJob(fx, name, "chatty");
        assert.deepEqual(await exited, { code: 0, signal: null });
      }
      await until(() => names.every((n) => /tick 3000$/m.test(fs.readFileSync(fx.jobLog(n), "utf8"))), 300_000, "every leftover child is done");
      for (const name of names) {
        const r = await optiRun(fx, ["--wait", name]);
        assert.equal(r.code, 0, `${name}: ${r.stderr}`);
      }
    } finally { cleanup(fx); }
  });

  it("--wait reads the exit code of a finished opti-job that its parent has not reaped", async () => {
    const fx = fixture();
    try {
      const parent = spawn("/bin/zsh", ["-f", "-c", '"$0" "$@" & exec sleep 3600', path.join(fx.optiBin, "opti-job"), "zombie-0a0b0c", fx.sha, "true", "v2"], {
        env: { ...fx.env, HOME: fx.opti, FAKE_JOB: "fail" },
        detached: true,
        stdio: "ignore",
      });
      fx.groups.push(parent.pid);
      await until(() => fs.existsSync(fx.jobLog("zombie-0a0b0c")) && /^exit=7$/m.test(fs.readFileSync(fx.jobLog("zombie-0a0b0c"), "utf8")), 300_000, "the job ended");
      const pid = fs.readFileSync(fx.jobLog("zombie-0a0b0c"), "utf8").match(/^# pid=(\d+) /m)[1];
      await until(() => execFileSync("ps", ["-o", "stat=", "-p", pid], { encoding: "utf8" }).trim().startsWith("Z"), 300_000, "fixture: the job is a zombie");
      const r = await optiRun(fx, ["--wait", "zombie-0a0b0c"]);
      assert.equal(r.timedOut, false, "--wait returned instead of polling forever");
      assert.equal(r.code, 7, r.stderr);
    } finally { cleanup(fx); }
  });

  it("--wait reads the exit code of a job whose output has no final newline", async () => {
    const fx = fixture();
    try {
      const { exited } = startJob(fx, "nonl-0a0b0c", "nonl");
      assert.deepEqual(await exited, { code: 0, signal: null });
      const r = await optiRun(fx, ["--wait", "nonl-0a0b0c"]);
      assert.equal(r.code, 0, r.stderr);
    } finally { cleanup(fx); }
  });

  it("--wait reads the exit code of a job stopped by TERM after output with no final newline", async () => {
    const fx = fixture();
    try {
      const { job, exited } = startJob(fx, "dots-0a0b0c", "dots");
      await until(() => hasSleepPid(fx), 300_000, "the job started its sleep child");
      process.kill(job.pid, "SIGTERM");
      await exited;
      const r = await optiRun(fx, ["--wait", "dots-0a0b0c"]);
      assert.equal(r.code, 143, r.stderr);
    } finally { cleanup(fx); }
  });

  it("--wait on an older opti-job's log that ends exit=0 exits 6, because its result cannot be trusted", async () => {
    const fx = fixture();
    try {
      fs.writeFileSync(fx.jobLog("oldend-0a0b0c"), "# opti-job oldend-0a0b0c head=x\n# cmd: true\nFAIL: 3 tests failed\n# ended 2026-11-27T00:00:00Z\nexit=0\n");
      const r = await optiRun(fx, ["--wait", "oldend-0a0b0c"]);
      assert.equal(r.code, 6, r.stderr);
      assert.match(r.stderr, /oldend-0a0b0c ran under an older opti-job.*cannot be trusted/);
    } finally { cleanup(fx); }
  });

  it("--wait refuses a version=2 stamp, which predates the shell-option fix, even with an exit file of 0", async () => {
    const fx = fixture();
    try {
      const id = "stamp2-0a0b0c";
      fs.writeFileSync(fx.jobLog(id), `# opti-job ${id} head=x\n# version=2\n# pid=1 Thu Jan  1 00:00:00 1970\n# cmd: false | echo piped\n# ended 2026-11-27T00:00:00Z\nexit=0\n`);
      fs.writeFileSync(exitFile(fx, id), "0\n");
      const r = await optiRun(fx, ["--wait", id]);
      assert.equal(r.code, 6, r.stderr);
    } finally { cleanup(fx); }
  });

  it("--wait keeps waiting on a versioned log with no pid line while an opti-job for the id runs, then exits 5", async () => {
    const fx = fixture();
    try {
      const id = "early-0a0b0c";
      const holder = spawn("/bin/zsh", ["-f", "-c", "sleep 3600; :", `opti-job ${id} ${fx.sha} v2`], { detached: true, stdio: "ignore" });
      fx.groups.push(holder.pid);
      fs.writeFileSync(fx.jobLog(id), `# opti-job ${id} head=${fx.sha}\n# version=3\n`);
      const waiting = optiRun(fx, ["--wait", id]);
      await stillWaiting(fx, waiting, "the job is starting");
      process.kill(-holder.pid, "SIGKILL");
      const r = await waiting;
      assert.equal(r.code, 5, r.stderr);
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
          assert.match(r.stderr, /a-z0-9-/);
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
      finishedLog(fx, "done-0a0b0c", 0);
      for (const dir of [path.join(plain, "logs"), locked]) {
        const r = await optiRun(fx, ["--wait", "done-0a0b0c"], { OPTI_RUN_LOG_DIR: dir });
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
      const r = await optiRun(fx, ["--wait", "nobanner-0a0b0c"], { FAKE_HC_BANNER: "1" });
      assert.equal(r.timedOut, false, "--wait returned instead of polling forever");
      assert.match(r.stderr, /no job nobanner-0a0b0c on opti/);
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
  it("the log records the command with its backslash escapes intact", async () => {
    const fx = fixture();
    try {
      const cmd = "printf '%s\\n' x";
      const { exited } = startJob(fx, "cmdesc-0a0b0c", "ok", {}, undefined, cmd);
      await exited;
      assert.match(fs.readFileSync(fx.jobLog("cmdesc-0a0b0c"), "utf8"), /^# cmd: printf '%s\\n' x$/m);
    } finally { cleanup(fx); }
  });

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
        assert.equal(fs.readFileSync(exitFile(fx, name), "utf8").trim(), String(128 + n), "the exit file holds the code");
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
