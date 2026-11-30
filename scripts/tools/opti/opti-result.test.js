"use strict";
const { describe, it } = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const {
  TOOLS, fixture, cleanup, run, optiRun, until, startJob, installOldJob, hasSleepPid, stillWaiting, jobId, finishedLog, exitFile, clone,
} = require("./opti-fixture.js");

const opts = { concurrency: true, timeout: 900_000 };
const read = (p) => (fs.existsSync(p) ? fs.readFileSync(p, "utf8") : "");

describe("opti-run job ids", opts, () => {
  it("a waiter gets its own failed job's code when another start of the same name and sha passes during its poll", async () => {
    const fx = fixture();
    try {
      const a = await optiRun(fx, ["shared", fx.sha, "--", "true"], { FAKE_JOB: "held" });
      assert.equal(a.code, 0, a.stderr);
      const idA = jobId(a);
      const waiting = optiRun(fx, ["--wait", idA], { OPTI_RUN_POLL: "120" });
      await until(() => fs.existsSync(path.join(fx.logs, `${idA}.log`)), 300_000, "A's --wait polled once");
      fs.writeFileSync(path.join(fx.opti, "release-held"), "");
      await until(() => /^exit=7$/m.test(read(fx.jobLog(idA))), 300_000, "A's job failed");
      const b = await optiRun(fx, ["shared", fx.sha, "--", "true"], { FAKE_JOB: "ok" });
      assert.equal(b.code, 0, b.stderr);
      const idB = jobId(b);
      await until(() => /^exit=0$/m.test(read(fx.jobLog(idB))), 300_000, "B's job passed");
      const r = await waiting;
      assert.equal(r.code, 7, `A's own code: ${r.stdout} ${r.stderr}`);
      assert.notEqual(idA, idB, "each start has its own id");
      assert.match(read(path.join(fx.logs, `${idA}.log`)), new RegExp(`^# stub job ${idA}$`, "m"), "the copied log is A's");
    } finally { cleanup(fx); }
  });

  it("a --wait after another start of the same name passed gives the first job's failure", async () => {
    const fx = fixture();
    try {
      const a = await optiRun(fx, ["shared", fx.sha, "--", "true"], { FAKE_JOB: "fail" });
      const idA = jobId(a);
      await until(() => /^exit=7$/m.test(read(fx.jobLog(idA))), 300_000, "A's job failed");
      const b = await optiRun(fx, ["shared", fx.sha, "--", "true"], { FAKE_JOB: "ok" });
      const idB = jobId(b);
      await until(() => /^exit=0$/m.test(read(fx.jobLog(idB))), 300_000, "B's job passed");
      const r = await optiRun(fx, ["--wait", idA]);
      assert.equal(r.code, 7, `A's own code: ${r.stdout} ${r.stderr}`);
    } finally { cleanup(fx); }
  });

  for (const what of ["--wait", "--log"]) {
    it(`${what} on a bare job name exits 2 and asks for the id`, async () => {
      const fx = fixture();
      try {
        finishedLog(fx, "shared", 0);
        const r = await optiRun(fx, [what, "shared"]);
        assert.equal(r.code, 2, r.stderr);
        assert.match(r.stderr, /shared is a job name, not a job id; pass the id=<id> the start printed/);
      } finally { cleanup(fx); }
    });
  }

  it("start prints the job id first and uses it for the hc name and the log", async () => {
    const fx = fixture();
    try {
      const r = await optiRun(fx, ["named", fx.sha, "--", "true"]);
      assert.equal(r.code, 0, r.stderr);
      assert.match(r.stdout, /^id=named-[0-9a-f]{6}\n/, "the first stdout line is the id");
      const id = jobId(r);
      assert.match(read(path.join(fx.opti, "hc-argv")), new RegExp(`^run .*--name opti-job-${id} `, "m"));
      assert.ok(fs.existsSync(fx.jobLog(id)), "the log is named by the id");
    } finally { cleanup(fx); }
  });

  it("start refuses when the new id's log already exists on opti", async () => {
    const fx = fixture();
    try {
      finishedLog(fx, "taken-0a0b0c", 0);
      const r = await optiRun(fx, ["taken", fx.sha, "--", "true"], { OPTI_RUN_SUFFIX: "0a0b0c" });
      assert.equal(r.code, 3, r.stderr);
      assert.match(r.stderr, /job id taken-0a0b0c is taken on opti/);
      assert.ok(!fs.existsSync(path.join(fx.opti, "hc-names")), "no job was started");
    } finally { cleanup(fx); }
  });

  for (const bad of ["abcdefghijklmnopq", "fix-0a0b0c"]) {
    it(`start refuses the name ${bad}`, async () => {
      const fx = fixture();
      try {
        const r = await optiRun(fx, [bad, fx.sha, "--", "true"]);
        assert.equal(r.code, 2, r.stderr);
        assert.match(r.stderr, /name must be/);
      } finally { cleanup(fx); }
    });
  }
});

describe("opti-run results", opts, () => {
  it("a piped command whose first stage fails ends non-zero and --wait exits non-zero", async () => {
    const fx = fixture();
    try {
      clone(fx);
      const env = { OPTI_JOB_RUN: path.join(TOOLS, "opti-job-run"), USER: "opti" };
      const s = await optiRun(fx, ["piped", fx.sha, "--", "false | echo piped-ran"], env);
      assert.equal(s.code, 0, s.stderr);
      const r = await optiRun(fx, ["--wait", jobId(s)]);
      assert.match(read(path.join(fx.logs, `${jobId(s)}.log`)), /^piped-ran$/m, "the real opti-job-run ran the command");
      assert.equal(r.code, 1, r.stdout);
    } finally { cleanup(fx); }
  });

  it("a command list whose first command fails ends non-zero and --wait exits non-zero", async () => {
    const fx = fixture();
    try {
      clone(fx);
      const env = { OPTI_JOB_RUN: path.join(TOOLS, "opti-job-run"), USER: "opti" };
      const s = await optiRun(fx, ["listed", fx.sha, "--", "false; echo listed-ran"], env);
      assert.equal(s.code, 0, s.stderr);
      const r = await optiRun(fx, ["--wait", jobId(s)]);
      assert.match(read(path.join(fx.logs, `${jobId(s)}.log`)), /^# worktree /m, "the real opti-job-run ran the command");
      assert.equal(r.code, 1, r.stdout);
    } finally { cleanup(fx); }
  });

  it("a failing pipe and a failing list end non-zero under an opti-job-run that sets no shell options", async () => {
    const fx = fixture();
    try {
      const env = { OPTI_JOB_RUN: path.join(fx.opti, "old-bin", "opti-job-run") };
      for (const [cmd, out] of [["false | echo plain-piped", "plain-piped"], ["false; echo plain-listed", null]]) {
        const s = await optiRun(fx, [out ? "plainpipe" : "plainlist", fx.sha, "--", cmd], env);
        assert.equal(s.code, 0, s.stderr);
        const r = await optiRun(fx, ["--wait", jobId(s)]);
        if (out) assert.match(read(path.join(fx.logs, `${jobId(s)}.log`)), new RegExp(`^${out}$`, "m"), "the command ran");
        assert.equal(r.code, 1, `${cmd}: ${r.stdout}`);
      }
    } finally { cleanup(fx); }
  });

  it("opti-job called the way an older opti-run calls it refuses and ends exit=2", async () => {
    const fx = fixture();
    try {
      const r = await run(path.join(fx.optiBin, "opti-job"), ["oldcall", fx.sha, "true"], {
        env: { ...fx.env, HOME: fx.opti, FAKE_JOB: "ok" }, boundMs: 300_000, groups: fx.groups,
      });
      assert.equal(r.code, 2, "opti-job exits 2");
      const log = read(fx.jobLog("oldcall"));
      assert.match(log, /^exit=2$/m, `the log ends exit=2: ${log}`);
      assert.doesNotMatch(log, /^exit=0$/m);
      assert.doesNotMatch(log, /^# stub job/m, "the job did not run");
    } finally { cleanup(fx); }
  });

  it("a job that leaves a read-only exit file holding 0 still gets its own code", async () => {
    const fx = fixture();
    try {
      const { exited } = startJob(fx, "ro-0a0b0c", "ro");
      await exited;
      const r = await optiRun(fx, ["--wait", "ro-0a0b0c"]);
      assert.equal(r.code, 1, r.stdout + r.stderr);
    } finally { cleanup(fx); }
  });

  it("--wait keeps waiting when hc's output cap cuts the exit marker", async () => {
    const fx = fixture();
    try {
      finishedLog(fx, "capped-0a0b0c", 10);
      const waiting = optiRun(fx, ["--wait", "capped-0a0b0c"], { FAKE_HC_CAP: "35" });
      await stillWaiting(fx, waiting, "the reply has no log delimiter");
      process.kill(-fx.groups.at(-1), "SIGKILL");
      await waiting;
    } finally { cleanup(fx); }
  });

  it("a job started under an older opti-job is waited on while it runs and then exits 6, even after exit=0", async () => {
    const fx = fixture();
    try {
      installOldJob(fx);
      const s = await optiRun(fx, ["mixed", fx.sha, "--", "true"]);
      assert.equal(s.code, 0, s.stderr);
      const waiting = optiRun(fx, ["--wait", jobId(s)]);
      await stillWaiting(fx, waiting, "the old opti-job runs");
      fs.writeFileSync(path.join(fx.opti, "old-release"), "");
      const r = await waiting;
      assert.match(read(fx.jobLog(jobId(s))), /^exit=0$/m, "fixture: the old opti-job ended exit=0");
      assert.equal(r.code, 6, r.stderr);
      assert.match(r.stderr, /ran under an older opti-job.*cannot be trusted/);
    } finally { cleanup(fx); }
  });

  it("a forged pid-tagged ending, then SIGKILL of opti-job, gives non-zero", async () => {
    const fx = fixture();
    try {
      const { job, exited } = startJob(fx, "forgekill-0a0b0c", "forge");
      await until(() => hasSleepPid(fx), 300_000, "the job started its sleep child");
      assert.match(read(fx.jobLog("forgekill-0a0b0c")), /^# ended \S+ pid=\d+\nexit=0$/m, "fixture: the log holds a pid-tagged ending");
      process.kill(job.pid, "SIGKILL");
      await exited;
      const r = await optiRun(fx, ["--wait", "forgekill-0a0b0c"]);
      assert.equal(r.code, 5, r.stderr);
      assert.match(r.stderr, /gone with no exit file/);
    } finally { cleanup(fx); }
  });

  it("a stale exit file from before the start never gives a result for a killed job", async () => {
    const fx = fixture();
    try {
      fs.writeFileSync(exitFile(fx, "stale-0a0b0c"), "0\n");
      const { job, exited } = startJob(fx, "stale-0a0b0c", "sleep");
      await until(() => hasSleepPid(fx), 300_000, "the job started its sleep child");
      process.kill(job.pid, "SIGKILL");
      await exited;
      const r = await optiRun(fx, ["--wait", "stale-0a0b0c"]);
      assert.equal(r.code, 5, r.stderr);
    } finally { cleanup(fx); }
  });

  for (const bad of ["256", "abc", ""]) {
    it(`an exit file holding ${JSON.stringify(bad)} gives exit 5`, async () => {
      const fx = fixture();
      try {
        finishedLog(fx, "badexit-0a0b0c", bad);
        const r = await optiRun(fx, ["--wait", "badexit-0a0b0c"]);
        assert.equal(r.code, 5, r.stderr);
      } finally { cleanup(fx); }
    });
  }

  it("--wait takes the code from the exit file, not the log's ending", async () => {
    const fx = fixture();
    try {
      finishedLog(fx, "split-0a0b0c", 0);
      fs.writeFileSync(exitFile(fx, "split-0a0b0c"), "3\n");
      const r = await optiRun(fx, ["--wait", "split-0a0b0c"]);
      assert.equal(r.code, 3, r.stderr);
    } finally { cleanup(fx); }
  });

  it("--log refuses a line count that is not a number", async () => {
    const fx = fixture();
    try {
      finishedLog(fx, "tail-0a0b0c", 0);
      const r = await optiRun(fx, ["--log", "tail-0a0b0c", "1 /dev/null; echo INJECTED #"]);
      assert.equal(r.code, 2, r.stdout);
      assert.doesNotMatch(r.stdout, /INJECTED/);
      const ok = await optiRun(fx, ["--log", "tail-0a0b0c", "1"]);
      assert.equal(ok.stdout, "exit=0\n");
    } finally { cleanup(fx); }
  });
});
