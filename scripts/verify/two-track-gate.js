#!/usr/bin/env node
// The base supervisor of the two-track gate, live: it is the first harness row, so every harness landing runs the base
// commit's own classifier and pin tests on the head tree, refuses a head plan cheaper than its base (TRACK-SELF), and
// can write a range-bound harness record with the impact manifest. The base tools are extracted with git archive; they
// judge the head worktree because they run with its cwd and GIT_NO_REPLACE_OBJECTS=1.
// The base plan is the floor: the head may add rows, never drop one, and may not lower its tier or gate. A head at the
// harness gate may replace the base's product rows with the harness rows, but a base that already names harness keeps
// the exact row check. Until the supervisor itself and these pins land on the base, --base-check judges a harness
// landing with the head's rules once, and says BOOTSTRAP= so the exception is visible.
//   node scripts/verify/two-track-gate.js --plan <base> <head>      base and head plans, TRACK-SELF pass or fail
//   node scripts/verify/two-track-gate.js --pins <base> <head>      the base's pin tests, run one at a time on the head
//   node scripts/verify/two-track-gate.js --check <base> <head>     plan and pins; exit 1 on either
//   node scripts/verify/two-track-gate.js --manifest <base> <head>  print the canonical manifest JSON and IMPACT=<sha>
//   node scripts/verify/two-track-gate.js --stamp <base>            --check on HEAD, then the harness record
//   node scripts/verify/two-track-gate.js --base-check <base> <head>  the pins, then the base supervisor's own plan;
//                                                                   the head's plan once if the base predates harness
"use strict";
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const gateStamp = require("./lib/gate-stamp.js");
const impact = require("./lib/impact-manifest.js");

// The tools whose version a harness landing must not lower: the base copy of each runs, and each must exist at the base.
// The supervisor itself is the entry point, so the future wiring must invoke the BASE copy; it is not a frozen runner.
const FROZEN_RUNNERS = [
  "scripts/verify/risk-tier.js", "scripts/verify/merge-gate.js", "scripts/verify/diff-risk.js", "scripts/verify/gate-runner.js",
  "scripts/verify/run-merge-gate.sh", "scripts/verify/land-ff.sh", "scripts/verify/lib/changed-paths.js", "scripts/verify/lib/gate-stamp.js",
  "scripts/verify/check-stamps.js", "scripts/verify/lib/flaky-quarantine.js", "scripts/verify/lib/impact-manifest.js", "scripts/verify/lib/track-select.sh",
  "scripts/build/git-hooks/pre-commit", "scripts/build/git-hooks/commit-msg", "scripts/build/git-hooks/pre-merge-commit",
  "scripts/build/git-hooks/pre-push", "scripts/build/git-hooks/post-merge", "scripts/build/git-hooks/branch-policy.sh", "scripts/build/push-std.sh",
];
// The expectations the base commit holds for the head tree; each runs as a node test against the head worktree.
const BASE_PINS = [
  "scripts/verify/risk-tier.test.js", "scripts/verify/risk-tier-differential.test.js", "scripts/verify/track.test.js",
  "scripts/verify/track-split.test.js", "scripts/verify/lib/changed-paths.test.js",
];
// build-paths.sh is self-contained and the changed-paths pin resolves it from the copy, so the copy carries it.
const ARCHIVE_PATHS = ["scripts/verify", "scripts/build/git-hooks", "scripts/build/push-std.sh", "scripts/build/build-paths.sh"];
const TIER_RANK = { T0: 0, T1: 1, T2: 2, T3: 3 };
const GATE_RANK = { t0: 0, t1: 1, t2: 2, design: 3, full: 4, calendar: 5, harness: 6 };
const GIT_ENV = { ...process.env, GIT_NO_REPLACE_OBJECTS: "1" };
for (const name of ["GIT_DIR", "GIT_INDEX_FILE", "GIT_WORK_TREE", "GIT_PREFIX"]) delete GIT_ENV[name];

const git = (root, args, allowFail = false) => {
  const result = spawnSync("git", args, { cwd: root, env: GIT_ENV, encoding: "utf8", maxBuffer: 64 * 1024 * 1024 });
  if (result.status !== 0) return allowFail ? null : "";
  return result.stdout.trim();
};
const firstLine = (text) => String(text || "").split("\n")[0];

function refuse(why, fix = "merge the base into the lane, or restore the base tools, then rerun") {
  console.error("TWO-TRACK-GATE: " + why + " at scripts/verify/two-track-gate.js:1. Fix: " + fix + ".");
  return 1;
}

function verifyRunners(root, base) {
  return FROZEN_RUNNERS.find((rel) => spawnSync("git", ["cat-file", "-e", base + ":" + rel], { cwd: root, env: GIT_ENV }).status !== 0) || null;
}

// An archive entry may not be absolute or climb out of the tree.
function unsafeEntry(tar) {
  const listed = spawnSync("tar", ["-tf", tar], { encoding: "utf8" });
  if (listed.status !== 0) return "the base archive could not be listed";
  for (const entry of listed.stdout.split("\n").filter(Boolean)) {
    if (path.posix.isAbsolute(entry) || entry.split("/").includes("..")) return "the base archive holds " + entry + ", which is outside the tree";
  }
  return null;
}

// The extracted copy holds directories and regular files only: a symlink or a device file is refused before any tool runs.
// root is the extraction root, so the message names the repo-relative path.
function unsafeTree(dir, root) {
  for (const entry of fs.readdirSync(dir, { withFileTypes: true })) {
    const next = path.join(dir, entry.name);
    if (entry.isDirectory()) {
      const bad = unsafeTree(next, root);
      if (bad) return bad;
    } else if (!entry.isFile()) {
      return "the base copy holds " + path.relative(root, next) + ", which is not a regular file";
    }
  }
  return null;
}

// The base copy of the tools, extracted to a temp folder. Caller removes it.
function baseCopy(root, base) {
  const missing = verifyRunners(root, base);
  if (missing) return { error: "the base " + base.slice(0, 12) + " has no " + missing };
  const temp = fs.mkdtempSync(path.join(os.tmpdir(), "two-track-gate-"));
  const dir = path.join(temp, "base");
  fs.mkdirSync(dir, { recursive: true });
  const tar = path.join(temp, "base.tar");
  const archive = spawnSync("git", ["archive", "--format=tar", "--output=" + tar, base, "--", ...ARCHIVE_PATHS], { cwd: root, env: GIT_ENV, encoding: "utf8" });
  if (archive.status !== 0) return { error: "the base " + base.slice(0, 12) + " could not be copied (" + firstLine(archive.stderr) + ")", temp };
  const unsafe = unsafeEntry(tar);
  if (unsafe) return { error: unsafe, temp };
  const extract = spawnSync("tar", ["-xf", tar, "-C", dir], { encoding: "utf8" });
  if (extract.status !== 0) return { error: "the base copy could not be unpacked (" + firstLine(extract.stderr) + ")", temp };
  const link = unsafeTree(dir, dir);
  if (link) return { error: link, temp };
  if (!fs.existsSync(path.join(dir, "scripts/verify/risk-tier.js"))) return { error: "the base copy has no scripts/verify/risk-tier.js", temp };
  return { dir, temp };
}

const field = (text, name) => {
  const match = new RegExp("^" + name + "=(\\S+)$", "m").exec(text);
  return match ? match[1] : null;
};
const STEPS = (out) => out.split("\n").filter((line) => line.startsWith("STEP=")).map((line) => line.slice(5));

function planOf(root, toolPath, base, head, label) {
  if (!fs.existsSync(toolPath)) return { error: "the " + label + " has no scripts/verify/risk-tier.js" };
  const run = spawnSync(process.execPath, [toolPath, "--plan", base, head], { cwd: root, env: GIT_ENV, encoding: "utf8", maxBuffer: 64 * 1024 * 1024 });
  if (run.status !== 0) return { error: "the " + label + " tier tool failed (" + firstLine(run.stderr) + ")" };
  if (!/^TIER=T[0-3]\nTOKENS=/.test(run.stdout)) return { error: "the " + label + " tier tool gave no plan" };
  const track = field(run.stdout, "TRACK");
  if (!track) return { error: "the " + label + " tool names no track" };
  const tier = field(run.stdout, "TIER");
  const gate = field(run.stdout, "GATE");
  if (!(tier in TIER_RANK) || !(gate in GATE_RANK)) return { error: "the " + label + " plan names no known tier or gate" };
  return { out: run.stdout, track, tier, gate, steps: STEPS(run.stdout) };
}

// The base plan is the floor. A head may add rows, never drop one, and may not lower the tier or the gate. A base B with
// a head A is the track weakening this exists for; A then B is stricter. The harness gate serves B and MIXED, and its
// rows replace the base's product rows, so those are not a floor for it; once both plans name harness, they are.
function trackSelf(base, head, baseMerge, headMerge) {
  const harnessHead = headMerge.gate === "harness";
  if (harnessHead) {
    if (!["B", "MIXED"].includes(head.track)) return "the harness gate needs a head plan of track B or MIXED, and this head plans " + head.track;
  } else if (!["A", "B"].includes(base.track) || !["A", "B"].includes(head.track)) {
    return "a plan names no single track (MIXED or unknown)";
  }
  if (base.track === "B" && head.track === "A") return "the head plans track A for a range the base plans track B";
  if (TIER_RANK[head.tier] < TIER_RANK[base.tier]) return "the head plans " + head.tier + " for a range the base plans " + base.tier;
  if (GATE_RANK[head.gate] < GATE_RANK[base.gate]) return "the head plans the " + head.gate + " gate for a range the base plans the " + base.gate + " gate";
  if (GATE_RANK[headMerge.gate] < GATE_RANK[baseMerge.gate]) return "the head plans the " + headMerge.gate + " gate for a range the base merge-gate plans the " + baseMerge.gate + " gate";
  const missing = base.steps.filter((row) => !head.steps.includes(row));
  if (missing.length) return "the head drops base row(s): " + missing.join("; ");
  const missingMerge = harnessHead && baseMerge.gate !== "harness" ? [] : baseMerge.steps.filter((row) => !headMerge.steps.includes(row));
  if (missingMerge.length) return "the head drops base merge-gate row(s): " + missingMerge.join("; ");
  return null;
}

// The merge-gate rows: the risk-tier tool prints STEP only for the short gates, while the real full, design and calendar
// rows live in merge-gate.js. Each copy's own merge-gate brings its risk-tier, GATES and neededRows, and its GATE and
// TIER are the post-raiseForDocs answers. The four spawns build advisory manifests they discard; the supervisor is a
// gate, not a hook, so that cost is accepted.
function mergeGatePlan(root, toolPath, base, head, label) {
  if (!fs.existsSync(toolPath)) return { error: "the " + label + " has no scripts/verify/merge-gate.js" };
  const run = spawnSync(process.execPath, [toolPath, "--plan", base, head], { cwd: root, env: GIT_ENV, encoding: "utf8", maxBuffer: 64 * 1024 * 1024 });
  if (run.status !== 0) return { error: "the " + label + " merge-gate plan failed (" + firstLine(run.stderr) + ")" };
  const gate = field(run.stdout, "GATE");
  const tier = field(run.stdout, "TIER");
  if (!gate) return { error: "the " + label + " merge-gate plan names no gate" };
  if (!(gate in GATE_RANK)) return { error: "the " + label + " merge-gate plan names the gate '" + gate + "', which is not one of " + Object.keys(GATE_RANK).join(", ") };
  if (!(tier in TIER_RANK)) return { error: "the " + label + " merge-gate plan names no known tier" };
  return { tier, gate, steps: STEPS(run.stdout) };
}

function runPlan(root, base, head, copy) {
  const basePlan = planOf(root, path.join(copy, "scripts/verify/risk-tier.js"), base, head, "base");
  if (basePlan.error) return { ok: false, lines: [], error: basePlan.error };
  const headPlan = planOf(root, path.join(root, "scripts/verify/risk-tier.js"), base, head, "head");
  if (headPlan.error) return { ok: false, lines: [], error: headPlan.error };
  const baseMerge = mergeGatePlan(root, path.join(copy, "scripts/verify/merge-gate.js"), base, head, "base");
  if (baseMerge.error) return { ok: false, lines: [], error: baseMerge.error };
  const headMerge = mergeGatePlan(root, path.join(root, "scripts/verify/merge-gate.js"), base, head, "head");
  if (headMerge.error) return { ok: false, lines: [], error: headMerge.error };
  const why = trackSelf(basePlan, headPlan, baseMerge, headMerge);
  const lines = ["BASE_TRACK=" + basePlan.track, "HEAD_TRACK=" + headPlan.track, "TRACK_SELF=" + (why ? "fail" : "pass")];
  if (why) return { ok: false, lines, error: "TRACK-SELF: " + why + " at two-track-gate.js:1. Fix: the base plan is the floor; the head may add a row but not lower the tier, gate or rows." };
  return { ok: true, lines, base: basePlan, head: headPlan, baseMerge, headMerge };
}

// The base commit's own supervisor, from the copy: its plan is the authority once the base knows the harness gate.
function runBaseSupervisor(root, copy, baseSha, headSha) {
  const tool = path.join(copy, "scripts/verify/two-track-gate.js");
  if (!fs.existsSync(tool)) return { ok: false, lines: [], error: "the base " + baseSha.slice(0, 12) + " has no scripts/verify/two-track-gate.js" };
  const run = spawnSync(process.execPath, [tool, "--plan", baseSha, headSha], { cwd: root, env: GIT_ENV, encoding: "utf8", maxBuffer: 64 * 1024 * 1024 });
  const lines = run.stdout.split("\n").filter(Boolean);
  return { ok: run.status === 0, lines, error: run.status === 0 ? null : firstLine(run.stderr) || "the base supervisor refused the plan" };
}

function runPins(root, copy) {
  const lines = [];
  const env = { ...GIT_ENV, PARENTODO_PIN_ROOT: root };
  for (const pin of BASE_PINS) {
    const file = path.join(copy, pin);
    if (!fs.existsSync(file)) return { ok: false, lines, error: "the base has no " + pin };
    const run = spawnSync(process.execPath, ["--test", file], { cwd: root, env, encoding: "utf8", maxBuffer: 64 * 1024 * 1024 });
    lines.push("PIN " + pin + ": " + (run.status === 0 ? "pass" : "fail"));
    if (run.status !== 0) return { ok: false, lines, error: "the base pin " + pin + " failed on the head tree (" + firstLine(run.stdout || run.stderr) + ")" };
  }
  lines.push("PINS=pass");
  return { ok: true, lines };
}

// The head registry read by the BASE copy's parser: the evidence must not come from the code it judges.
function baseQuarantine(copy, root, mode) {
  const tool = path.join(copy, "scripts/verify/lib/flaky-quarantine.js");
  if (!fs.existsSync(tool)) throw new Error("the base copy has no scripts/verify/lib/flaky-quarantine.js");
  const run = spawnSync(process.execPath, [tool, mode, root], { cwd: root, env: GIT_ENV, encoding: "utf8", maxBuffer: 64 * 1024 * 1024 });
  if (run.status !== 0) throw new Error(firstLine(run.stderr) || "the base quarantine module failed");
  return run.stdout.split("\n").filter(Boolean).map((line) => line.split("\t"));
}

function buildManifest(root, copy, base, head, plan) {
  const tree = git(root, ["rev-parse", "HEAD^{tree}"]);
  const quarantine = baseQuarantine(copy, root, "entries").map(([id, owner, expiry]) => [id, owner, expiry]);
  return impact.build({
    root, base, head, tree,
    tier: plan.baseMerge.tier || plan.base.tier, gate: plan.baseMerge.gate, track: plan.head.track, rows: plan.baseMerge.steps,
    pins: BASE_PINS, quarantine,
  });
}

// --manifest and --stamp describe this checkout: the head is HEAD and nothing is uncommitted or untracked.
function checkoutProblem(root, mode, headSha) {
  if (mode === "--manifest" && git(root, ["rev-parse", "HEAD"]) !== headSha) return "the head " + headSha.slice(0, 12) + " is not HEAD; --manifest names the checkout's HEAD";
  const status = spawnSync("git", ["status", "--porcelain", "--untracked-files=all"], { cwd: root, env: GIT_ENV, encoding: "utf8" });
  if (status.status !== 0) return "the checkout status could not be read";
  if (status.stdout.trim()) return "the tree has uncommitted or untracked files, so the evidence would not describe what lands";
  return null;
}

function prepare(root, base, head) {
  const baseSha = git(root, ["rev-parse", "--verify", "--quiet", base + "^{commit}"], true);
  const headSha = git(root, ["rev-parse", "--verify", "--quiet", head + "^{commit}"], true);
  if (!baseSha) return { error: "'" + base + "' is not a commit here (git fetch?)" };
  if (!headSha) return { error: "'" + head + "' is not a commit here" };
  const copy = baseCopy(root, baseSha);
  if (copy.error) return { error: copy.error, temp: copy.temp };
  return { baseSha, headSha, copy };
}

function main(argv) {
  const [mode, ...rest] = argv;
  const root = process.cwd();
  const need = { "--plan": 2, "--pins": 2, "--check": 2, "--manifest": 2, "--stamp": 1, "--base-check": 2 }[mode];
  if (!need || rest.length !== need) {
    console.error("usage: two-track-gate.js --plan <base> <head> | --pins <base> <head> | --check <base> <head> | --manifest <base> <head> | --stamp <base> | --base-check <base> <head>");
    return 2;
  }
  const prepared = prepare(root, rest[0], mode === "--stamp" ? "HEAD" : rest[1]);
  try {
    if (prepared.error) return refuse(prepared.error);
    const { baseSha, headSha, copy } = prepared;
    if (mode === "--manifest" || mode === "--stamp") {
      const problem = checkoutProblem(root, mode, headSha);
      if (problem) return refuse(problem);
    }
    // --pins is the base expectations alone; a range whose plan is MIXED still has pins worth running.
    if (mode === "--pins") {
      const pins = runPins(root, copy.dir);
      for (const line of pins.lines) console.log(line);
      if (!pins.ok) {
        console.error(pins.error);
        return 1;
      }
      return 0;
    }
    // The harness gate's first row: the base's pins, then the base's own supervisor. A base that predates the harness
    // gate cannot judge a harness plan, so the head's rules may judge it once, behind a loud BOOTSTRAP line.
    if (mode === "--base-check") {
      const pins = runPins(root, copy.dir);
      for (const line of pins.lines) console.log(line);
      if (!pins.ok) {
        console.error(pins.error);
        return 1;
      }
      const baseRun = runBaseSupervisor(root, copy.dir, baseSha, headSha);
      for (const line of baseRun.lines) console.log(line);
      if (baseRun.ok) return 0;
      const headPlan = runPlan(root, baseSha, headSha, copy.dir);
      if (headPlan.ok) {
        for (const line of headPlan.lines) console.log(line);
        console.log("BOOTSTRAP=the base " + baseSha.slice(0, 12) + " predates the harness gate; this landing is judged by the head supervisor once");
        return 0;
      }
      console.error(baseRun.error);
      console.error(headPlan.error);
      return 1;
    }
    if (mode === "--stamp" && git(root, ["merge-base", "--is-ancestor", baseSha, headSha], true) === null) {
      return refuse("the base " + baseSha.slice(0, 12) + " is not an ancestor of HEAD, so this is not a fast-forward range");
    }
    const plan = runPlan(root, baseSha, headSha, copy.dir);
    if (mode !== "--manifest") for (const line of plan.lines) console.log(line);
    if (!plan.ok) {
      if (mode === "--manifest") for (const line of plan.lines) console.error(line);
      console.error(plan.error);
      return 1;
    }
    if (mode === "--stamp" && plan.head.track !== "B") {
      return refuse("a harness record needs the head plan to be track B, and this head plans " + plan.head.track, "land the range as product through the product gate, or plan it as B at the head, then rerun");
    }
    if (mode === "--plan") return 0;
    if (mode === "--manifest") {
      let built;
      try {
        built = buildManifest(root, copy.dir, baseSha, headSha, plan);
      } catch (error) {
        return refuse("the impact manifest could not be built (" + firstLine(error.message) + ")");
      }
      console.log(built.canonical);
      console.log("IMPACT=" + built.sha);
      return 0;
    }
    const pins = runPins(root, copy.dir);
    for (const line of pins.lines) console.log(line);
    if (!pins.ok) {
      console.error(pins.error);
      return 1;
    }
    if (mode !== "--stamp") return 0;
    let built;
    let skipped;
    try {
      built = buildManifest(root, copy.dir, baseSha, headSha, plan);
      skipped = baseQuarantine(copy.dir, root, "active").map(([id]) => id).sort();
    } catch (error) {
      return refuse("the impact manifest or quarantine could not be built (" + firstLine(error.message) + ")");
    }
    const tree = git(root, ["rev-parse", "HEAD^{tree}"]);
    const written = impact.write(root, "harness", tree, baseSha, built.manifest);
    if (!written) return refuse("the impact manifest could not be written under " + tree.slice(0, 12));
    const ref = "refs/gates/harness/" + tree + "/" + baseSha;
    if (!gateStamp.write(root, ref, "HEAD", { track: "B", impact: written.sha, skipped })) return refuse("the harness record " + ref + " could not be written");
    console.log("SKIPPED=" + (skipped.length ? skipped.join(",") : "none"));
    console.log(ref);
    console.log("IMPACT=" + written.sha);
    return 0;
  } finally {
    if (prepared && prepared.copy) fs.rmSync(prepared.copy.temp, { recursive: true, force: true });
    else if (prepared && prepared.temp) fs.rmSync(prepared.temp, { recursive: true, force: true });
  }
}

module.exports = { FROZEN_RUNNERS, BASE_PINS, ARCHIVE_PATHS };

if (require.main === module) process.exit(main(process.argv.slice(2)));
