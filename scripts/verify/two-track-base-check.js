#!/usr/bin/env node
// The harness gate's first row: run the BASE commit's own supervisor on the head tree. It is a separate entry point, and
// it does not load the head's supervisor at all, so a lane that edits only two-track-gate.js cannot neuter the check.
// This file extracts the base copy and runs it. The head's rules judge only a base that predates the harness gate (the
// flip's first landing), behind a BOOTSTRAP line printed before the head's plan is read.
//   node scripts/verify/two-track-base-check.js <base> <head>
"use strict";
const fs = require("node:fs");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const { GIT_ENV, baseCopy } = require("./lib/base-copy.js");

const firstLine = (text) => String(text || "").split("\n")[0];
const git = (root, args) => {
  const result = spawnSync("git", args, { cwd: root, env: GIT_ENV, encoding: "utf8", maxBuffer: 64 * 1024 * 1024 });
  return result.status === 0 ? result.stdout.trim() : null;
};
const runNode = (args, options = {}) => spawnSync(process.execPath, args, { cwd: process.cwd(), env: GIT_ENV, encoding: "utf8", maxBuffer: 64 * 1024 * 1024, ...options });
const gateOf = (text) => {
  const match = /^GATE=(\S+)$/m.exec(text || "");
  return match ? match[1] : null;
};

function refuse(why, fix = "merge the base into the lane, or restore the base tools, then rerun") {
  console.error("TWO-TRACK-GATE: " + why + " at scripts/verify/two-track-base-check.js:1. Fix: " + fix + ".");
  return 1;
}

// The head's rules decide a base that predates the harness gate. The base merge-gate that named a product gate is the
// evidence: a base that names harness and refuses means the refusal is final, never a bootstrap. The BOOTSTRAP line goes
// out before the head supervisor is loaded, so the exception is visible in the gate log even if that load fails.
function headRules(root, copyDir, baseSha, headSha, why) {
  console.log("BOOTSTRAP=" + why + "; this landing is judged by the head supervisor once");
  const supervisor = require("./two-track-gate.js");
  const plan = supervisor.runPlan(root, baseSha, headSha, copyDir);
  for (const line of plan.lines) console.log(line);
  if (!plan.ok) {
    console.error(plan.error);
    return 1;
  }
  return 0;
}

function main(argv) {
  if (argv.length !== 2) {
    console.error("usage: two-track-base-check.js <base> <head>");
    return 2;
  }
  const root = process.cwd();
  const baseSha = git(root, ["rev-parse", "--verify", "--quiet", argv[0] + "^{commit}"]);
  if (!baseSha) return refuse("'" + argv[0] + "' is not a commit here");
  const headSha = git(root, ["rev-parse", "--verify", "--quiet", argv[1] + "^{commit}"]);
  if (!headSha) return refuse("'" + argv[1] + "' is not a commit here");
  const copy = baseCopy(root, baseSha);
  try {
    if (copy.error) return refuse(copy.error);
    const tool = path.join(copy.dir, "scripts/verify/two-track-gate.js");
    if (!fs.existsSync(tool)) return headRules(root, copy.dir, baseSha, headSha, "the base " + baseSha.slice(0, 12) + " has no harness supervisor");

    // The base expectations and the base plan run the base copy, never the head's. A pin failure is final.
    const pins = runNode([tool, "--pins", baseSha, headSha], { stdio: "inherit" });
    if (pins.status !== 0) return 1;
    const plan = runNode([tool, "--plan", baseSha, headSha], { stdio: "inherit" });
    if (plan.status === 0) return 0;

    // The base refused the plan. Only a base that does not know the harness gate may fall back to the head's rules; the
    // base merge-gate plan names the gate the base can run.
    const gatePlan = runNode([path.join(copy.dir, "scripts/verify/merge-gate.js"), "--plan", baseSha, headSha]);
    if (gatePlan.status !== 0) return refuse("the base " + baseSha.slice(0, 12) + " cannot plan this range (" + firstLine(gatePlan.stderr) + ")");
    const gate = gateOf(gatePlan.stdout);
    if (!gate) return refuse("the base " + baseSha.slice(0, 12) + " names no gate for this range");
    if (gate === "harness") return refuse("the base " + baseSha.slice(0, 12) + " knows the harness gate and refused this range", "repair the head plan the base rejected, then rerun");
    return headRules(root, copy.dir, baseSha, headSha, "the base " + baseSha.slice(0, 12) + " predates the harness gate");
  } finally {
    if (copy.dir) fs.rmSync(copy.temp, { recursive: true, force: true });
    else if (copy.temp) fs.rmSync(copy.temp, { recursive: true, force: true });
  }
}

module.exports = { headRules };

if (require.main === module) process.exit(main(process.argv.slice(2)));
