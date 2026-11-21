#!/usr/bin/env node
// MERGE-GATE: a merge into dev/build needs a passing gate for its exact tree, sized by
// diff-risk.js: design-only changes need the design gate, anything else the full gate.
// run-merge-gate.sh runs the gate and records refs/gates/<tier>/<tree>; this file checks it.
//   node scripts/verify/merge-gate.js --staged       a merge being committed on dev/build
//   node scripts/verify/merge-gate.js --all          merges about to be pushed from dev/build
//   node scripts/verify/merge-gate.js --plan [base]  print the tier and gate for HEAD vs base
//   node scripts/verify/merge-gate.js --record <tier>
"use strict";
const { spawnSync } = require("node:child_process");
const { classify, GATES, RANK } = require("./diff-risk");

const INTEGRATION = "dev/build";

function git(cwd, args, allowFail = false) {
  const result = spawnSync("git", args, { cwd, encoding: "utf8", maxBuffer: 64 * 1024 * 1024 });
  if (result.status !== 0) {
    if (allowFail) return null;
    throw new Error("git " + args.join(" ") + " failed: " + result.stderr.trim());
  }
  return result.stdout.trim();
}

const paths = (cwd, a, b) => (git(cwd, ["diff", "--name-only", "-z", "--no-renames", a + "..." + b]) || "").split("\0").filter(Boolean);

function stamped(cwd, tier, tree) {
  return Object.keys(RANK).some((t) => RANK[t] >= RANK[tier] && git(cwd, ["rev-parse", "--verify", "--quiet", "refs/gates/" + t + "/" + tree], true));
}

// A merge whose incoming side is already on origin dev/build is a pull, not a lane landing:
// that code passed MERGE-GATE when it was pushed. Without the remote ref nothing is exempt.
function pulled(cwd, commit) {
  const remote = git(cwd, ["rev-parse", "--verify", "--quiet", "refs/remotes/origin/" + INTEGRATION], true);
  return Boolean(remote) && git(cwd, ["merge-base", "--is-ancestor", commit, remote], true) !== null;
}

function verdict(cwd, label, files, tree) {
  const { tier, reasons } = classify(files);
  if (tier === "docs" || stamped(cwd, tier, tree)) return null;
  const where = (reasons[0] || files[0] || "MERGE_HEAD").split(":")[0];
  const what = tier === "full" ? "changes " + (reasons[0] ? reasons[0].split(": ")[1] : "logic") + " (" + where + ")" : "changes only design files";
  return "MERGE-GATE: " + label + " " + what + ", and no " + tier + " gate passed on this exact tree " + tree.slice(0, 12) + " at " + where + ":1. " +
    "Fix: in the lane worktree, after 'git merge dev/build', run scripts/verify/run-merge-gate.sh (" + GATES[tier].length + " steps: " + GATES[tier].join("; ") + "), then merge again. " +
    "If the gate ran on another Mac, run it there with --push and here run: git fetch origin 'refs/gates/*:refs/gates/*'.";
}

function checkStaged(cwd) {
  if (git(cwd, ["symbolic-ref", "--quiet", "--short", "HEAD"], true) !== INTEGRATION) return [];
  const merging = git(cwd, ["rev-parse", "--verify", "--quiet", "MERGE_HEAD"], true);
  if (!merging || pulled(cwd, merging)) return [];
  const tree = git(cwd, ["write-tree"]);
  const v = verdict(cwd, "this merge into dev/build", paths(cwd, "HEAD", merging), tree);
  return v ? [v] : [];
}

function checkPush(cwd) {
  if (git(cwd, ["symbolic-ref", "--quiet", "--short", "HEAD"], true) !== INTEGRATION) return [];
  const upstream = git(cwd, ["rev-parse", "--verify", "--quiet", "@{upstream}"], true) || git(cwd, ["rev-parse", "--verify", "--quiet", "origin/" + INTEGRATION], true);
  if (!upstream) return [];
  const merges = (git(cwd, ["rev-list", "--first-parent", "--merges", upstream + "..HEAD"]) || "").split("\n").filter(Boolean);
  const out = [];
  for (const merge of merges) {
    if (pulled(cwd, merge + "^2")) continue;
    const tree = git(cwd, ["rev-parse", merge + "^{tree}"]);
    const v = verdict(cwd, "merge " + merge.slice(0, 12) + " into dev/build", paths(cwd, merge + "^1", merge + "^2"), tree);
    if (v) out.push(v);
  }
  return out;
}

module.exports = { checkStaged, checkPush, stamped };

if (require.main === module) {
  const [mode, arg] = process.argv.slice(2);
  const cwd = process.cwd();
  if (mode === "--staged" || mode === "--all") {
    const violations = mode === "--staged" ? checkStaged(cwd) : checkPush(cwd);
    for (const v of violations) console.error(v);
    process.exit(violations.length ? 1 : 0);
  } else if (mode === "--plan") {
    const base = arg || INTEGRATION;
    const { tier, reasons } = classify(paths(cwd, base, "HEAD"));
    console.log("TIER=" + tier);
    for (const reason of reasons.slice(0, 5)) console.log("REASON=" + reason);
    for (const step of GATES[tier]) console.log("STEP=" + step);
  } else if (mode === "--record" && RANK[arg] !== undefined) {
    const tree = git(cwd, ["rev-parse", "HEAD^{tree}"]);
    git(cwd, ["update-ref", "refs/gates/" + arg + "/" + tree, "HEAD"]);
    console.log("refs/gates/" + arg + "/" + tree);
  } else {
    console.error("usage: merge-gate.js --staged | --all | --plan [base] | --record <docs|design|full>");
    process.exit(2);
  }
}
