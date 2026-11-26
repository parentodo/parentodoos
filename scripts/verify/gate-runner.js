#!/usr/bin/env node
// Runs the merge gate rows that 'merge-gate.js --plan <base>' prints, all at once except a row diff-risk.js AFTER
// orders after another (diff-risk.js GATES and AFTER stay the one table). Each row writes its own log; the first
// failing row stops the rest. A row that passed on this exact tree and toolchain is not run again, so a rerun after one
// flaky row runs only the rows that did not pass.
//   node scripts/verify/gate-runner.js --base <branch> [--push]     run-merge-gate.sh calls this on a clean tree
// PARENTODO_GATE_JOBS: rows at once (default: all). PARENTODO_GATE_NO_CACHE=1: run every row.
"use strict";
const { spawn, spawnSync } = require("node:child_process");
const crypto = require("node:crypto");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");

// local-build.sh's EXIT trap must finish before the KILL: its stop (BG_STOP_SECONDS + BG_KILL_REAP_SECONDS in
// build/lib/background-jobs.sh), the replay simulator release and the emulator stop. background-jobs.test.js checks the sum.
const KILL_GRACE_MS = 180000;

function sh(cwd, cmd, args, env = process.env) {
  const r = spawnSync(cmd, args, { cwd, env, encoding: "utf8", maxBuffer: 64 * 1024 * 1024 });
  return r.status === 0 ? r.stdout.trim() : null;
}

function parsePlan(text) {
  const plan = { tier: null, reasons: [], steps: [], after: {} };
  for (const line of text.split("\n")) {
    if (line.startsWith("TIER=")) plan.tier = line.slice(5);
    else if (line.startsWith("REASON=")) plan.reasons.push(line.slice(7));
    else if (line.startsWith("STEP=")) plan.steps.push(line.slice(5));
    else if (line.startsWith("AFTER=")) {
      if (!plan.steps.length) throw new Error("merge-gate.js --plan printed an AFTER line before any STEP line");
      plan.after[plan.steps[plan.steps.length - 1]] = line.slice(6);
    }
  }
  return plan;
}

// The row stamp key: what a row's result depends on beyond its command.
function toolchain(cwd, env) {
  const probe = (cmd, args) => {
    const r = spawnSync(cmd, args, { cwd, env, encoding: "utf8" });
    return r.status === 0 ? r.stdout.trim() : "unavailable (" + (r.error ? r.error.code : "exit " + r.status) + ")";
  };
  return { node: probe("node", ["--version"]), xcode: probe("xcodebuild", ["-version"]), runtimes: probe("xcrun", ["simctl", "list", "runtimes"]) };
}

// HEAD's tree at the start, and row stamps for it under the git common dir. off: why rows are neither looked up nor
// stamped (a tree with uncommitted changes, or PARENTODO_GATE_NO_CACHE=1). unchanged(): HEAD still has that tree and
// no tracked file differs from it; a row stamp and the tier stamp are written only then.
function gateCache(cwd, env = process.env) {
  const tree = sh(cwd, "git", ["rev-parse", "HEAD^{tree}"], env);
  const unchanged = () => sh(cwd, "git", ["rev-parse", "HEAD^{tree}"], env) === tree && sh(cwd, "git", ["status", "--porcelain", "--untracked-files=no"], env) === "";
  if (sh(cwd, "git", ["status", "--porcelain"], env) !== "") return { tree, unchanged, clean: false, off: "the tree has uncommitted changes" };
  if (env.PARENTODO_GATE_NO_CACHE === "1") return { tree, unchanged, clean: true, off: "PARENTODO_GATE_NO_CACHE=1" };
  const dir = path.resolve(cwd, sh(cwd, "git", ["rev-parse", "--git-common-dir"], env), "parentodo-gate-rows");
  const tools = toolchain(cwd, env);
  const key = (cmd) => crypto.createHash("sha256").update(JSON.stringify([tree, cmd, tools.node, tools.xcode, tools.runtimes])).digest("hex");
  return {
    tree,
    unchanged,
    clean: true,
    hit(cmd) {
      try {
        const stamp = JSON.parse(fs.readFileSync(path.join(dir, key(cmd)), "utf8"));
        return stamp.row === cmd && stamp.tree === tree ? { digest: key(cmd), passed: stamp.passed } : null;
      } catch {
        return null;
      }
    },
    record(cmd) {
      if (!unchanged()) return false;
      fs.mkdirSync(dir, { recursive: true });
      const tmp = path.join(dir, key(cmd) + ".tmp." + process.pid);
      fs.writeFileSync(tmp, JSON.stringify({ row: cmd, tree, passed: new Date().toISOString() }) + "\n");
      fs.renameSync(tmp, path.join(dir, key(cmd)));
      return true;
    },
  };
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
function runRows({ rows, after = {}, cwd, logDir, jobs = rows.length, cache = null, say = console.log, graceMs = KILL_GRACE_MS, onStop = () => {} }) {
  checkOrder(rows, after);
  const state = rows.map((cmd, i) => ({ cmd, n: i + 1, state: "queued", log: path.join(logDir, String(i + 1) + "-" + cmd.replace(/[^A-Za-z0-9.]+/g, "-").replace(/^-|-$/g, "").slice(0, 60) + ".log") }));
  const tag = (row) => row.n + "/" + rows.length + " " + row.cmd;
  for (const row of state) {
    const hit = cache && cache.hit ? cache.hit(row.cmd) : null;
    if (hit) {
      row.state = "hit";
      say("[gate] cache hit: " + row.cmd + " (digest " + hit.digest.slice(0, 12) + ", passed " + hit.passed + ")");
    }
  }
  return new Promise((resolve) => {
    let stopping = false;
    const running = () => state.filter((r) => r.state === "running");
    const finish = () => {
      if (running().length || state.some((r) => r.stopping)) return;
      if (!stopping && state.some((r) => r.state === "queued")) return;
      resolve({ ok: state.every((r) => r.state === "passed" || r.state === "hit"), rows: state });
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
        if (awaited && awaited.state !== "passed" && awaited.state !== "hit") {
          if (!row.waiting) say("[gate] " + row.n + " waits for row " + awaited.n);
          row.waiting = true;
          continue;
        }
        if (running().length >= jobs) continue;
        const fd = fs.openSync(row.log, "w");
        const child = spawn("bash", ["-c", 'read -r _ <&3 || exit 1; exec 3<&-; exec bash -c "$1"', "gate-row", row.cmd], { cwd, detached: true, stdio: ["ignore", fd, fd, "pipe"] });
        fs.closeSync(fd);
        const dismissWatcher = watchRow(child.pid, graceMs);
        child.stdio[3].on("error", () => {});
        child.stdio[3].end("\n");
        Object.assign(row, { state: "running", pid: child.pid, started: Date.now() });
        say("[gate] start   " + tag(row));
        child.on("exit", (code, signal) => {
          dismissWatcher();
          row.ended = Date.now();
          row.exit = code === null ? signal : code;
          if (row.stopping) row.state = "stopped";
          else row.state = code === 0 ? "passed" : "failed";
          say("[gate] " + row.state.padEnd(7) + " " + tag(row) + "  " + secs(row) + " exit " + row.exit + (row.state === "failed" ? "  log " + row.log : ""));
          if (row.state === "passed" && cache && cache.record && !cache.record(row.cmd)) say("[gate] no row stamp for " + row.cmd + ": HEAD or a tracked file changed while it ran");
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

async function main(argv) {
  const base = argv[argv.indexOf("--base") + 1];
  if (!argv.includes("--base") || !base) {
    console.error("usage: gate-runner.js --base <branch> [--push]");
    return 2;
  }
  const cwd = sh(process.cwd(), "git", ["rev-parse", "--show-toplevel"]);
  const mergeGate = (...args) => {
    const r = spawnSync("node", [path.join(__dirname, "merge-gate.js"), ...args], { cwd, encoding: "utf8", stdio: ["ignore", "pipe", "inherit"] });
    return r.status === 0 ? r.stdout.trim() : null;
  };
  const planText = mergeGate("--plan", base);
  if (planText === null) {
    console.error("run-merge-gate: merge-gate.js --plan " + base + " failed (see above), at scripts/verify/merge-gate.js:1. Fix: check that " + base + " exists here (git fetch), then rerun.");
    return 2;
  }
  let plan;
  try {
    plan = parsePlan(planText);
    checkOrder(plan.steps, plan.after);
  } catch (e) {
    console.error("run-merge-gate: " + e.message);
    return 2;
  }
  for (const reason of plan.reasons) console.log("run-merge-gate: full gate because " + reason);
  console.log("run-merge-gate: tier=" + plan.tier);
  // A doc that adds or changes its cites-at marker leaves the drift check; the gate log names it for the reviewer.
  const policy = spawnSync("node", [path.join(__dirname, "check-doc-line-cites.js"), "--policy", base], { cwd, encoding: "utf8" });
  for (const line of (policy.stdout || "").split("\n").filter(Boolean)) console.log("run-merge-gate: " + line);
  if (policy.status !== 0) console.error("run-merge-gate: check-doc-line-cites.js --policy " + base + " failed, so cites-at changes are not listed: " + (policy.stderr || "").trim());
  const cache = gateCache(cwd);
  if (!cache.clean) {
    console.error("run-merge-gate: the tree has uncommitted changes, so a stamp would not describe what merges. Fix: commit or stash them, then rerun.");
    return 2;
  }
  if (cache.off) console.log("[gate] row cache off: " + cache.off);
  const logDir = fs.mkdtempSync(path.join(os.tmpdir(), "parentodo-gate-" + (cache.tree || "").slice(0, 12) + "-"));
  console.log("[gate] logs: " + logDir);
  const jobs = Number(process.env.PARENTODO_GATE_JOBS) > 0 ? Number(process.env.PARENTODO_GATE_JOBS) : plan.steps.length;
  let stop = null;
  const signals = { SIGINT: 130, SIGTERM: 143, SIGHUP: 129 };
  let interrupted = 0;
  for (const [sig, code] of Object.entries(signals)) process.on(sig, () => {
    interrupted = code;
    if (!stop) process.exit(code);
    stop("run-merge-gate got " + sig);
  });
  const result = await runRows({ rows: plan.steps, after: plan.after, cwd, logDir, jobs: Math.max(jobs, 1), cache: cache.off ? null : cache, onStop: (fn) => (stop = fn) });
  console.log(table(result.rows));
  if (interrupted) return interrupted;
  if (!result.ok) {
    const failed = result.rows.find((r) => r.state === "failed");
    console.error("run-merge-gate: row failed: " + (failed ? failed.cmd + " (log " + failed.log + ")" : "none") + ". Fix: make it pass, commit, and rerun; rows that passed on this tree are not run again, and no tier stamp was written.");
    return 1;
  }
  if (!cache.unchanged()) {
    console.error("run-merge-gate: HEAD or a tracked file changed while the gate ran, so no tier stamp was written. Fix: commit, then rerun.");
    return 1;
  }
  const ref = mergeGate("--record", plan.tier);
  if (!ref) return 1;
  console.log("run-merge-gate: recorded " + ref);
  if (argv.includes("--push")) {
    if (spawnSync("git", ["push", "origin", ref], { cwd, stdio: "inherit" }).status !== 0) return 1;
    console.log("run-merge-gate: on the merging Mac run: git fetch origin 'refs/gates/*:refs/gates/*'");
  }
  return 0;
}

module.exports = { parsePlan, gateCache, runRows };

if (require.main === module) main(process.argv.slice(2)).then((code) => process.exit(code));
