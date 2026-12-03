#!/usr/bin/env node
// The base supervisor of the two-track gate, shadow only: no hook or stamp reader calls it yet. A harness landing runs
// the base commit's own classifier and pin tests on the head tree, refuses a head that plans a cheaper track than its
// base (TRACK-SELF), and can write a range-bound harness record with the impact manifest. The base tools are extracted
// with git archive; they judge the head worktree because they run with its cwd and GIT_NO_REPLACE_OBJECTS=1.
//   node scripts/verify/two-track-gate.js --plan <base> <head>      base and head tracks, TRACK-SELF pass or fail
//   node scripts/verify/two-track-gate.js --pins <base> <head>      the base's pin tests, run one at a time on the head
//   node scripts/verify/two-track-gate.js --check <base> <head>     plan and pins; exit 1 on either
//   node scripts/verify/two-track-gate.js --manifest <base> <head>  print the canonical manifest JSON and IMPACT=<sha>
//   node scripts/verify/two-track-gate.js --stamp <base>            --check on HEAD, then the harness record
"use strict";
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const gateStamp = require("./lib/gate-stamp.js");
const impact = require("./lib/impact-manifest.js");
const quarantine = require("./lib/flaky-quarantine.js");

// The tools whose version a harness landing must not lower: the base copy of each runs, and each must exist at the base.
const FROZEN_RUNNERS = [
  "scripts/verify/risk-tier.js", "scripts/verify/merge-gate.js", "scripts/verify/diff-risk.js", "scripts/verify/gate-runner.js",
  "scripts/verify/run-merge-gate.sh", "scripts/verify/land-ff.sh", "scripts/verify/lib/changed-paths.js", "scripts/verify/lib/gate-stamp.js",
  "scripts/verify/check-stamps.js", "scripts/build/git-hooks/pre-commit", "scripts/build/git-hooks/commit-msg", "scripts/build/git-hooks/pre-merge-commit",
  "scripts/build/git-hooks/pre-push", "scripts/build/git-hooks/post-merge", "scripts/build/git-hooks/branch-policy.sh", "scripts/build/push-std.sh",
  "scripts/verify/two-track-gate.js",
];
// The expectations the base commit holds for the head tree; each runs as a node test against the head worktree.
const BASE_PINS = [
  "scripts/verify/risk-tier.test.js", "scripts/verify/risk-tier-differential.test.js", "scripts/verify/track.test.js",
  "scripts/verify/track-split.test.js", "scripts/verify/lib/changed-paths.test.js",
];
const ARCHIVE_PATHS = ["scripts/verify", "scripts/build/git-hooks", "scripts/build/push-std.sh"];
const GIT_ENV = { ...process.env, GIT_NO_REPLACE_OBJECTS: "1" };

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
  const extract = spawnSync("tar", ["-xf", tar, "-C", dir], { encoding: "utf8" });
  if (extract.status !== 0) return { error: "the base copy could not be unpacked (" + firstLine(extract.stderr) + ")", temp };
  if (!fs.existsSync(path.join(dir, "scripts/verify/risk-tier.js"))) return { error: "the base copy has no scripts/verify/risk-tier.js", temp };
  return { dir, temp };
}

const field = (text, name) => {
  const match = new RegExp("^" + name + "=(\\S+)$", "m").exec(text);
  return match ? match[1] : null;
};

function planOf(root, toolPath, base, head, label) {
  if (!fs.existsSync(toolPath)) return { error: "the " + label + " has no scripts/verify/risk-tier.js" };
  const run = spawnSync(process.execPath, [toolPath, "--plan", base, head], { cwd: root, env: GIT_ENV, encoding: "utf8", maxBuffer: 64 * 1024 * 1024 });
  if (run.status !== 0) return { error: "the " + label + " tier tool failed (" + firstLine(run.stderr) + ")" };
  if (!/^TIER=T[0-3]\nTOKENS=/.test(run.stdout)) return { error: "the " + label + " tier tool gave no plan" };
  const track = field(run.stdout, "TRACK");
  if (!track) return { error: "the " + label + " tool names no track" };
  return { out: run.stdout, track };
}

// A base B with a head A is the self-weakening the supervisor exists to refuse; A then B is stricter. A plan that names
// no single track (MIXED, unknown) cannot be compared and is refused.
function trackSelf(baseTrack, headTrack) {
  if (!["A", "B"].includes(baseTrack) || !["A", "B"].includes(headTrack)) return "a plan names no single track (MIXED or unknown)";
  if (baseTrack === "B" && headTrack === "A") return "the head plans track A for a range the base plans track B";
  return null;
}

const STEPS = (out) => out.split("\n").filter((line) => line.startsWith("STEP=")).map((line) => line.slice(5));

function runPlan(root, base, head, copy) {
  const basePlan = planOf(root, path.join(copy, "scripts/verify/risk-tier.js"), base, head, "base");
  if (basePlan.error) return { ok: false, lines: [], error: basePlan.error };
  const headPlan = planOf(root, path.join(root, "scripts/verify/risk-tier.js"), base, head, "head");
  if (headPlan.error) return { ok: false, lines: [], error: headPlan.error };
  const why = trackSelf(basePlan.track, headPlan.track);
  const lines = ["BASE_TRACK=" + basePlan.track, "HEAD_TRACK=" + headPlan.track, "TRACK_SELF=" + (why ? "fail" : "pass")];
  if (why) return { ok: false, lines, error: "TRACK-SELF: " + why + " at two-track-gate.js:1. Fix: the base track is the floor; a harness landing names B twice, and a range that mixes A and B splits into two landings." };
  return { ok: true, lines, head: headPlan };
}

function runPins(root, copy) {
  const lines = [];
  for (const pin of BASE_PINS) {
    const file = path.join(copy, pin);
    if (!fs.existsSync(file)) return { ok: false, lines, error: "the base has no " + pin };
    const run = spawnSync(process.execPath, ["--test", file], { cwd: root, env: GIT_ENV, encoding: "utf8", maxBuffer: 64 * 1024 * 1024 });
    lines.push("PIN " + pin + ": " + (run.status === 0 ? "pass" : "fail"));
    if (run.status !== 0) return { ok: false, lines, error: "the base pin " + pin + " failed on the head tree (" + firstLine(run.stdout || run.stderr) + ")" };
  }
  lines.push("PINS=pass");
  return { ok: true, lines };
}

function activeQuarantined(root) {
  const file = path.join(root, quarantine.REGISTRY);
  if (!fs.existsSync(file)) return [];
  return quarantine.activeIds(quarantine.parse(fs.readFileSync(file, "utf8"), { exists: quarantine.existsIn(root) }));
}

function buildManifest(root, base, head, headPlan) {
  const tree = git(root, ["rev-parse", "HEAD^{tree}"]);
  return impact.build({
    root, base, head, tree,
    tier: field(headPlan.out, "TIER") || "T3",
    gate: field(headPlan.out, "GATE") || "full",
    track: headPlan.track,
    rows: STEPS(headPlan.out),
    pins: BASE_PINS,
    quarantined: activeQuarantined(root),
  });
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
  const need = { "--plan": 2, "--pins": 2, "--check": 2, "--manifest": 2, "--stamp": 1 }[mode];
  if (!need || rest.length !== need) {
    console.error("usage: two-track-gate.js --plan <base> <head> | --pins <base> <head> | --check <base> <head> | --manifest <base> <head> | --stamp <base>");
    return 2;
  }
  const prepared = prepare(root, rest[0], mode === "--stamp" ? "HEAD" : rest[1]);
  try {
    if (prepared.error) return refuse(prepared.error);
    const { baseSha, headSha, copy } = prepared;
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
    if (mode === "--plan") return 0;
    if (mode === "--manifest") {
      let built;
      try {
        built = buildManifest(root, baseSha, headSha, plan.head);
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
    try {
      built = buildManifest(root, baseSha, headSha, plan.head);
    } catch (error) {
      return refuse("the impact manifest could not be built (" + firstLine(error.message) + ")");
    }
    const tree = git(root, ["rev-parse", "HEAD^{tree}"]);
    const written = impact.write(root, "harness", tree, baseSha, built.manifest);
    if (!written) return refuse("the impact manifest could not be written under " + tree.slice(0, 12));
    const ref = "refs/gates/harness/" + tree + "/" + baseSha;
    if (!gateStamp.write(root, ref, "HEAD", { track: "B", impact: written.sha })) return refuse("the harness record " + ref + " could not be written");
    console.log(ref);
    console.log("IMPACT=" + written.sha);
    return 0;
  } finally {
    if (prepared && prepared.copy) fs.rmSync(prepared.copy.temp, { recursive: true, force: true });
    else if (prepared && prepared.temp) fs.rmSync(prepared.temp, { recursive: true, force: true });
  }
}

module.exports = { FROZEN_RUNNERS, BASE_PINS };

if (require.main === module) process.exit(main(process.argv.slice(2)));
