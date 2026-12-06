#!/usr/bin/env node
// Runs the merge gate rows that 'merge-gate.js --plan <base>' prints, all at once except a row diff-risk.js AFTER
// Runs the merge gate rows that 'merge-gate.js --plan <base>' prints, one at a time except that a row diff-risk.js AFTER
// orders after another runs only once that row has passed (the tier tool's short rows and diff-risk.js GATES and AFTER
// stay the tables). One row at a time is deliberate: the rows compete for the same cores, disk and simulators, and on a
// Mac the parallel run measured about six times slower per row (2026-12-01). Each row writes
// its own log; the first failing row stops the rest. Every row runs, also on a tree that passed before: a pass is a file
// or ref its own user can write, so no check could make a gate skip trustworthy. Every row starts with MERGE_GATE=true,
// only the caller variables scripts/build/lib/clean-env.allow passes, its credential fence, and PATH and HOME from this
// Mac, so what it runs (run-checks.sh, verify-arch.sh, local-build.sh --gate) reads no pass either, and still records the
// passes lane builds read.
//   node scripts/verify/gate-runner.js --base <branch> [--delta <gated-head>] [--record-out <file>]
//     run-merge-gate.sh calls this on a clean tree; --delta reuses the parent's stamp and runs the delta plan's rows
// --record-out: the file that gets the name of the recorded tier ref; run-merge-gate.sh --push pushes that ref.
"use strict";
const { spawn, spawnSync } = require("node:child_process");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { recordStamp } = require("./merge-gate.js");
const { GATES } = require("./diff-risk.js");
const { machineIsM4 } = require("../build/lib/m4-simulator.js");
const impact = require("./lib/impact-manifest.js");
const quarantine = require("./lib/flaky-quarantine.js");
const { cleanEnv } = require("../build/lib/clean-env.js");
const { treeChanges } = require("./lib/tree-bytes.js");
const { changedPaths } = require("./lib/changed-paths.js");

// local-build.sh's EXIT trap must finish before the KILL: its stop (BG_STOP_SECONDS + BG_KILL_REAP_SECONDS in
// build/lib/background-jobs.sh), the replay simulator release and the emulator stop. background-jobs.test.js checks the sum.
const KILL_GRACE_MS = 180000;

// A row never sees a dev/build lock setting: node passes no inherited fd to a child, so it holds no lock, and with the
// gate's lock path it would wait for its own gate.
const rowEnv = (env, configHome) => {
  const clean = Object.fromEntries(Object.entries(cleanEnv(env, "row")).filter(([name]) => !name.startsWith("PARENTODO_DEV_LOCK_")));
  return { ...clean, XDG_CONFIG_HOME: configHome, MERGE_GATE: "true" };
};

function sh(cwd, cmd, args, env = process.env) {
  const r = spawnSync(cmd, args, { cwd, env: { ...env, GIT_NO_REPLACE_OBJECTS: "1" }, encoding: "utf8", maxBuffer: 64 * 1024 * 1024 });
  return r.status === 0 ? r.stdout.trim() : null;
}

// The gate's changed-path read runs git itself (changed-paths.js), so the switch is set for the synchronous call.
function changedForGate(root, base, head) {
  const saved = process.env.GIT_NO_REPLACE_OBJECTS;
  process.env.GIT_NO_REPLACE_OBJECTS = "1";
  try {
    return changedPaths({ root, from: base + ".." + head });
  } finally {
    if (saved === undefined) delete process.env.GIT_NO_REPLACE_OBJECTS; else process.env.GIT_NO_REPLACE_OBJECTS = saved;
  }
}

// The quarantine entries active on this run, from the tree under check. Throws on a malformed registry.
function activeSkips(root) {
  const file = path.join(root, quarantine.REGISTRY);
  if (!fs.existsSync(file)) return [];
  return quarantine.activeIds(quarantine.parse(fs.readFileSync(file, "utf8"), { exists: quarantine.existsIn(root) }));
}

// The track a plan names must fit its gate: A is the product gate, B and MIXED run the harness gate, and a plan from a
// base before TRACK (null) is A. Anything else refuses before a row runs, so a hand-written plan cannot pair the harness
// rows with a product track or skip the harness gate for a harness range.
function planTrackProblem(plan) {
  const track = plan.track === null ? "A" : plan.track;
  if (!["A", "B", "MIXED"].includes(track)) {
    return "run-merge-gate: the plan names the track '" + plan.track + "', which is not A, B or MIXED, at scripts/verify/merge-gate.js:1. Fix: make risk-tier.js print TRACK=A, B or MIXED for this range.";
  }
  if (plan.gate === "harness" && track === "A") {
    return "run-merge-gate: the plan names the harness gate for track A, and the harness gate runs only for track B or MIXED, at scripts/verify/merge-gate.js:1. Fix: plan the range as B or MIXED, or take a product gate.";
  }
  if (plan.gate !== "harness" && track !== "A") {
    return "run-merge-gate: the plan names track " + track + " with the " + plan.gate + " gate, and track B or MIXED runs only the harness gate, at scripts/verify/merge-gate.js:1. Fix: plan the harness gate for this range.";
  }
  return null;
}

// Off the M4 only the rows of GATES.harness run: the app gate, the unit build row and the product rows of a MIXED plan
// need the M4's simulator and builds.
function machineProblem(plan, onM4) {
  if (onM4) return null;
  const where = "at scripts/verify/gate-runner.js:1. Fix: run this gate on the M4, or take a plan of the harness rows only.";
  if (plan.gate !== "harness") return "run-merge-gate: this Mac is not the M4, and the plan names the " + plan.gate + " gate, which only the M4 runs, " + where;
  const allowed = GATES.harness.map((row) => row.replace("{base}", plan.base));
  const row = plan.steps.find((step) => !allowed.includes(step));
  return row === undefined ? null : "run-merge-gate: this Mac is not the M4, and the plan has the row '" + row + "', which only the M4 runs, " + where;
}

function parsePlan(text) {
  const plan = { tier: null, gate: null, track: null, base: null, reasons: [], steps: [], after: {}, delta: null };
  const delta = { parent: null, parentStamp: null, wholeGate: null, fallback: null, base: null, skipped: [] };
  let deltaLine = false;
  let skipRow = null;
  for (const line of text.split("\n")) {
    if (line.startsWith("DELTA-") || line.startsWith("SKIP-")) deltaLine = true;
    if (line.startsWith("TIER=")) plan.tier = line.slice(5);
    else if (line.startsWith("TRACK=")) plan.track = line.slice(6);
    else if (line.startsWith("GATE=")) plan.gate = line.slice(5);
    else if (line.startsWith("BASE=")) plan.base = line.slice(5);
    else if (line.startsWith("REASON=")) plan.reasons.push(line.slice(7));
    else if (line.startsWith("STEP=")) plan.steps.push(line.slice(5));
    else if (line.startsWith("AFTER=")) {
      if (!plan.steps.length) throw new Error("merge-gate.js --plan printed an AFTER line before any STEP line");
      plan.after[plan.steps[plan.steps.length - 1]] = line.slice(6);
    } else if (line.startsWith("DELTA-PARENT=")) delta.parent = line.slice("DELTA-PARENT=".length);
    else if (line.startsWith("DELTA-STAMP=")) delta.parentStamp = line.slice("DELTA-STAMP=".length);
    else if (line.startsWith("DELTA-WHOLE-GATE=")) delta.wholeGate = line.slice("DELTA-WHOLE-GATE=".length);
    else if (line.startsWith("DELTA-FALLBACK=")) delta.fallback = line.slice("DELTA-FALLBACK=".length);
    else if (line.startsWith("SKIP-ROW=")) skipRow = line.slice("SKIP-ROW=".length);
    else if (line.startsWith("SKIP-WHY=")) delta.skipped.push({ row: skipRow, reason: line.slice("SKIP-WHY=".length) });
  }
  if (deltaLine) plan.delta = delta;
  return plan;
}

// HEAD's tree at the start. clean: no uncommitted change. unchanged(): HEAD still has that tree and no tracked file
// differs from it; the tier stamp is written only then.
function headTree(cwd, env = process.env) {
  const safe = { ...env, GIT_NO_REPLACE_OBJECTS: "1" };
  const tree = sh(cwd, "git", ["rev-parse", "HEAD^{tree}"], safe);
  const holds = (untracked) => {
    const changes = treeChanges(cwd, safe, { untracked });
    return changes !== null && changes.length === 0;
  };
  const unchanged = () => sh(cwd, "git", ["rev-parse", "HEAD^{tree}"], safe) === tree && holds("no");
  return { tree, unchanged, clean: holds("normal") };
}

const groupAlive = (pgid) => {
  try {
    process.kill(-pgid, 0);
    return true;
  } catch (e) {
    return e.code === "EPERM";
  }
};
const signalGroup = (pgid, sig) => {
  try {
    process.kill(-pgid, sig);
  } catch {}
};
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

// TERM first, so build-slot.sh and local-build.sh run their traps (slot release, emulator stop); KILL what is left.
async function stopGroup(pgid, graceMs) {
  signalGroup(pgid, "SIGTERM");
  const until = Date.now() + graceMs;
  while (groupAlive(pgid) && Date.now() < until) await sleep(100);
  if (groupAlive(pgid)) signalGroup(pgid, "SIGKILL");
  for (let i = 0; i < 200 && groupAlive(pgid); i++) await sleep(50);
}

// A row's process group outlives the runner, so each row gets a watcher in a group of its own that holds a pipe from
// the runner. The row waits on its fd 3 until the watcher exists, so a runner killed between the two spawns leaves no
// unwatched row: EOF there ends the row before its command runs. EOF on the pipe means the runner died (SIGKILL, a kill of its group, a crash): the watcher stops the row
// group as stopGroup does. A line on the pipe means the row ended, and the watcher exits.
const WATCHER = 'read -r _ && exit 0; kill -TERM -- "-$1" 2>/dev/null || exit 0; end=$((SECONDS + $2)); ' +
  'while kill -0 -- "-$1" 2>/dev/null && [ "$SECONDS" -lt "$end" ]; do /bin/sleep 0.1; done; kill -KILL -- "-$1" 2>/dev/null; exit 0';
function watchRow(pgid, graceMs) {
  const watcher = spawn("bash", ["-c", WATCHER, "row-watcher", String(pgid), String(Math.ceil(graceMs / 1000))], { detached: true, stdio: ["pipe", "ignore", "ignore"] });
  watcher.stdin.on("error", () => {});
  watcher.unref();
  return () => watcher.stdin.end("\n");
}

// after: a waiting row's command to the command of the row it waits for. A name that is not a row, or a wait that
// comes back to its own row, would leave a row queued for good, so either throws before any row starts.
function checkOrder(rows, after) {
  for (const [row, awaited] of Object.entries(after)) {
    for (const name of [row, awaited]) {
      if (!rows.includes(name)) throw new Error("gate-runner: the row order names '" + name + "', which is not a row of this gate. Fix: in diff-risk.js AFTER, name a GATES row exactly.");
    }
    for (let at = awaited, seen = new Set([row]); at !== undefined; at = after[at]) {
      if (seen.has(at)) throw new Error("gate-runner: '" + row + "' waits for itself through diff-risk.js AFTER. Fix: remove an entry of that cycle.");
      seen.add(at);
    }
  }
}

const secs = (row) => (row.ended && row.started ? ((row.ended - row.started) / 1000).toFixed(1) + "s" : "-");

// rows: command strings. Resolves { ok, rows } once every started row's process group has exited.
function runRows({ rows, after = {}, cwd, logDir, say = console.log, graceMs = KILL_GRACE_MS, onStop = () => {}, shell = "/bin/bash" }) {
  checkOrder(rows, after);
  const state = rows.map((cmd, i) => ({ cmd, n: i + 1, state: "queued", log: path.join(logDir, String(i + 1) + "-" + cmd.replace(/[^A-Za-z0-9.]+/g, "-").replace(/^-|-$/g, "").slice(0, 60) + ".log") }));
  const tag = (row) => row.n + "/" + rows.length + " " + row.cmd;
  return new Promise((resolve) => {
    let stopping = false;
    const running = () => state.filter((r) => r.state === "running");
    const finish = () => {
      if (running().length || state.some((r) => r.stopping)) return;
      if (!stopping && state.some((r) => r.state === "queued")) return;
      resolve({ ok: state.every((r) => r.state === "passed"), rows: state });
    };
    const stopAll = async (why) => {
      if (stopping) return;
      stopping = true;
      say("[gate] stopping the other rows: " + why);
      await Promise.all(state.filter((r) => r.state === "running" || r.state === "failed").map(async (row) => {
        row.stopping = true;
        await stopGroup(row.pid, graceMs);
        row.stopping = false;
      }));
      finish();
    };
    onStop(stopAll);
    const start = () => {
      if (stopping) return finish();
      for (const row of state) {
        if (row.state !== "queued") continue;
        const awaited = row.cmd in after ? state.find((r) => r.cmd === after[row.cmd]) : null;
        if (awaited && awaited.state !== "passed") {
          if (!row.waiting) say("[gate] " + row.n + " waits for row " + awaited.n);
          row.waiting = true;
          continue;
        }
        if (running().length) return finish();
        const fd = fs.openSync(row.log, "w");
        const configHome = fs.mkdtempSync(path.join(logDir, row.n + "-config-"));
        const child = spawn(shell, ["-c", 'read -r _ <&3 || exit 1; exec 3<&-; exec "$2" -c "$1"', "gate-row", row.cmd, shell], { cwd, env: rowEnv(process.env, configHome), detached: true, stdio: ["ignore", fd, fd, "pipe"] });
        fs.closeSync(fd);
        const dismissWatcher = watchRow(child.pid, graceMs);
        child.stdio[3].on("error", () => {});
        child.stdio[3].end("\n");
        Object.assign(row, { state: "running", pid: child.pid, started: Date.now() });
        say("[gate] start   " + tag(row));
        child.on("exit", (code, signal) => {
          dismissWatcher();
          fs.rmSync(configHome, { recursive: true, force: true });
          row.ended = Date.now();
          row.exit = code === null ? signal : code;
          if (row.stopping) row.state = "stopped";
          else row.state = code === 0 ? "passed" : "failed";
          say("[gate] " + row.state.padEnd(7) + " " + tag(row) + "  " + secs(row) + " exit " + row.exit + (row.state === "failed" ? "  log " + row.log : ""));
          if (row.state === "failed") stopAll("row " + row.n + " failed");
          else start();
          finish();
        });
      }
      finish();
    };
    start();
  });
}

function table(rows) {
  const lines = ["[gate] row  result   time      exit  command"];
  for (const r of rows) lines.push("[gate] " + String(r.n).padEnd(4) + " " + (r.state === "queued" ? "not run" : r.state).padEnd(8) + " " + secs(r).padEnd(9) + " " + String(r.exit ?? "-").padEnd(5) + " " + r.cmd);
  return lines.join("\n");
}

// A red or stale nightly run, loud at the start and in the summary of a gate. Never fails the gate.
function nightlyStatus() {
  spawnSync("bash", [path.join(__dirname, "nightly-status.sh")], { stdio: ["ignore", 2, 2] });
}

async function main(argv) {
  const base = argv[argv.indexOf("--base") + 1];
  if (!argv.includes("--base") || !base) {
    console.error("usage: gate-runner.js --base <branch> [--delta <gated-head>] [--record-out <file>]");
    return 2;
  }
  const deltaAt = argv.indexOf("--delta");
  const deltaParent = deltaAt >= 0 ? argv[deltaAt + 1] : null;
  if (deltaAt >= 0 && !deltaParent) {
    console.error("usage: gate-runner.js --base <branch> [--delta <gated-head>] [--record-out <file>]");
    return 2;
  }
  if (argv.includes("--push")) {
    console.error("gate-runner: --push is not an option of gate-runner.js any more: the push of the tier record needs the dev/build lock, and only the shell that holds it can hand it to git. Fix: run scripts/verify/run-merge-gate.sh --push");
    return 2;
  }
  nightlyStatus();
  const cwd = sh(process.cwd(), "git", ["rev-parse", "--show-toplevel"]);
  const mergeGate = (...args) => {
    const r = spawnSync("node", [path.join(__dirname, "merge-gate.js"), ...args], { cwd, env: { ...process.env, GIT_NO_REPLACE_OBJECTS: "1" }, encoding: "utf8", stdio: ["ignore", "pipe", "inherit"] });
    return r.status === 0 ? r.stdout.trim() : null;
  };
  const planText = deltaParent ? mergeGate("--delta-plan", deltaParent, "--base", base) : mergeGate("--plan", base);
  if (planText === null) {
    const what = deltaParent ? "--delta-plan " + deltaParent + " --base " + base : "--plan " + base;
    console.error("run-merge-gate: merge-gate.js " + what + " failed (see above), at scripts/verify/merge-gate.js:1. Fix: check that the parent and the base exist here (git fetch), then rerun.");
    return 2;
  }
  let plan;
  try {
    plan = parsePlan(planText);
    if (plan.delta) {
      if (!plan.delta.parent || !plan.delta.parentStamp || !plan.base || !plan.delta.wholeGate) throw new Error("merge-gate.js --delta-plan printed no DELTA-PARENT, DELTA-STAMP, BASE or DELTA-WHOLE-GATE line, so the delta cannot be recorded");
      plan.delta.base = plan.base;
    }
    const trackProblem = planTrackProblem(plan);
    if (trackProblem) {
      console.error(trackProblem);
      return 2;
    }
    const machineRefusal = machineProblem(plan, machineIsM4());
    if (machineRefusal) {
      console.error(machineRefusal);
      return 2;
    }
    if (plan.track === null) plan.track = "A";
    if (!plan.gate || !plan.base) throw new Error("merge-gate.js --plan printed no GATE or no BASE line, so the gate cannot be sized or recorded");
    checkOrder(plan.steps, plan.after);
  } catch (e) {
    console.error("run-merge-gate: " + e.message);
    return 2;
  }
  console.log("run-merge-gate: tier=" + plan.tier + " gate=" + plan.gate + " base=" + plan.base.slice(0, 12) + (plan.reasons.length ? ": " + plan.reasons.join(" ") : ""));
  if (plan.delta) {
    for (const skip of plan.delta.skipped) console.log("[gate] skip    " + skip.row + "  " + skip.reason);
    const headSha = sh(cwd, "git", ["rev-parse", "HEAD"]) || "";
    console.log("run-merge-gate: delta " + plan.delta.parent.slice(0, 12) + ".." + headSha.slice(0, 12) + " parent=" + plan.delta.parentStamp + " rows=" + plan.steps.length + " skipped=" + plan.delta.skipped.length);
    if (plan.delta.fallback) console.log("run-merge-gate: delta fallback: " + plan.delta.fallback + "; the whole-range gate runs.");
  }
  // A doc that adds or changes its cites-at marker leaves the drift check; the gate log names it for the reviewer.
  const policy = spawnSync("node", [path.join(__dirname, "check-doc-line-cites.js"), "--policy", base], { cwd, encoding: "utf8" });
  for (const line of (policy.stdout || "").split("\n").filter(Boolean)) console.log("run-merge-gate: " + line);
  if (policy.status !== 0) console.error("run-merge-gate: check-doc-line-cites.js --policy " + base + " failed, so cites-at changes are not listed: " + (policy.stderr || "").trim());
  const head = headTree(cwd);
  if (!head.clean) {
    console.error("run-merge-gate: the tree has uncommitted changes, so a stamp would not describe what merges. Fix: commit or stash them, then rerun.");
    return 2;
  }
  const logDir = fs.mkdtempSync(path.join(os.tmpdir(), "parentodo-gate-" + (head.tree || "").slice(0, 12) + "-"));
  console.log("[gate] logs: " + logDir);
  let stop = null;
  const signals = { SIGINT: 130, SIGTERM: 143, SIGHUP: 129 };
  let interrupted = 0;
  for (const [sig, code] of Object.entries(signals)) process.on(sig, () => {
    interrupted = code;
    if (!stop) process.exit(code);
    stop("run-merge-gate got " + sig);
  });
  const result = await runRows({ rows: plan.steps, after: plan.after, cwd, logDir, onStop: (fn) => (stop = fn) });
  console.log(table(result.rows));
  nightlyStatus();
  if (interrupted) return interrupted;
  if (!result.ok) {
    const failed = result.rows.find((r) => r.state === "failed");
    console.error("run-merge-gate: row failed: " + (failed ? failed.cmd + " (log " + failed.log + ")" : "none") + ". Fix: make it pass, commit, and rerun; no tier stamp was written.");
    return 1;
  }
  if (!head.unchanged()) {
    console.error("run-merge-gate: HEAD or a tracked file changed while the gate ran, so no tier stamp was written. Fix: commit, then rerun.");
    return 1;
  }
  // The evidence is built from the plan the rows ran, on the tree that passed, and its sha goes into the tag. The
  // quarantine registry decides which script tests every gate kind would run, so one that cannot be read closes the
  // record for every gate kind: a t0 gate that runs no script test must not be recorded green off a malformed one.
  // The impact manifest is still a warning: a product record stands without it.
  let manifest = null;
  let skipped;
  try {
    skipped = activeSkips(cwd);
  } catch (error) {
    console.error("run-merge-gate: the quarantine registry could not be read (" + String(error.message).split("\n")[0] + "); no tier record was written. Fix: repair scripts/verify/flaky-quarantine.txt, then rerun.");
    return 1;
  }
  const recordedBase = plan.delta ? plan.delta.base : plan.base;
  const manifestBase = plan.delta && !plan.delta.fallback ? plan.delta.parent : recordedBase;
  try {
    const headSha = sh(cwd, "git", ["rev-parse", "HEAD"]);
    const changed = changedForGate(cwd, manifestBase, headSha);
    manifest = impact.build({ root: cwd, base: manifestBase, head: headSha, tree: sh(cwd, "git", ["rev-parse", "HEAD^{tree}"]), tier: plan.tier, gate: plan.gate, track: plan.track || "A", rows: plan.steps, delta: plan.delta || undefined, changed }).manifest;
  } catch (error) {
    console.error("run-merge-gate: warning: the impact manifest could not be built (" + String(error.message).split("\n")[0] + "); the tier record has no impact line.");
  }
  // A harness record and a delta record are defined by their manifest: the delta record's tag carries that evidence so
  // a reviewer on another Mac reads what it skipped. A product record that is not a delta still stands without one.
  if ((plan.gate === "harness" || (plan.delta && !plan.delta.fallback)) && !manifest) {
    console.error("run-merge-gate: the " + (plan.delta && !plan.delta.fallback ? "delta" : "harness") + " record needs the impact manifest, and it could not be built; no tier record was written. Fix: repair scripts/verify/lib/impact-manifest.js, then rerun.");
    return 1;
  }
  if (skipped !== undefined) console.log("run-merge-gate: skipped " + (skipped.length ? skipped.join(",") : "none"));
  const deltaMeta = plan.delta ? (plan.delta.fallback ? undefined : { delta: { parent: plan.delta.parent, stamp: plan.delta.parentStamp } }) : undefined;
  const ref = recordStamp(cwd, plan.gate, recordedBase, manifest, skipped, plan.track, deltaMeta);
  console.log("run-merge-gate: recorded " + ref + (manifest ? " (impact " + impact.digest(manifest) + ")" : ""));
  if (argv.includes("--record-out")) fs.writeFileSync(argv[argv.indexOf("--record-out") + 1], ref + "\n");
  return 0;
}

module.exports = { planTrackProblem, machineProblem, parsePlan, headTree, changedForGate, runRows };

if (require.main === module) main(process.argv.slice(2)).then((code) => process.exit(code));
