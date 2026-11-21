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
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { classify, GATES, RANK } = require("./diff-risk");

const INTEGRATION = "dev/build";

function git(cwd, args, allowFail = false, env = process.env) {
  const result = spawnSync("git", args, { cwd, env, encoding: "utf8", maxBuffer: 64 * 1024 * 1024 });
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

// The gate applies to a dev/build that carries it. A repo without this file (another project's hooks, the test
// repos of the receipt checks) is not judged; a lane cannot opt out, because the file is read from HEAD (dev/build).
const carriesGate = (cwd, rev = "HEAD") => git(cwd, ["cat-file", "-e", rev + ":scripts/verify/merge-gate.js"], true) !== null;

// A direct commit that the pre-commit hook lets onto dev/build (docs or tests only, review-receipt.sh direct-exempt)
// needs no gate either. A missing script counts as not exempt.
const directExempt = (cwd, commit) =>
  spawnSync("bash", ["scripts/review/review-receipt.sh", "direct-exempt", commit], { cwd, encoding: "utf8" }).status === 0;

// run-checks.sh judges a pushed commit in a detached snapshot, so a detached HEAD at the local dev/build tip is dev/build.
function onIntegration(cwd) {
  const branch = git(cwd, ["symbolic-ref", "--quiet", "--short", "HEAD"], true);
  if (branch !== null) return branch === INTEGRATION;
  const tip = git(cwd, ["rev-parse", "--verify", "--quiet", "refs/heads/" + INTEGRATION], true);
  return Boolean(tip) && tip === git(cwd, ["rev-parse", "--verify", "--quiet", "HEAD"], true);
}

// pre-merge-commit runs while git may hold the index lock, and write-tree takes that lock, so write from a copy.
function stagedTree(cwd) {
  const index = path.resolve(cwd, process.env.GIT_INDEX_FILE || git(cwd, ["rev-parse", "--git-path", "index"]));
  const scratch = fs.mkdtempSync(path.join(os.tmpdir(), "merge-gate-"));
  try {
    fs.copyFileSync(index, path.join(scratch, "index"));
    return git(cwd, ["write-tree"], false, { ...process.env, GIT_INDEX_FILE: path.join(scratch, "index") });
  } finally {
    fs.rmSync(scratch, { recursive: true, force: true });
  }
}

function checkStaged(cwd) {
  if (git(cwd, ["symbolic-ref", "--quiet", "--short", "HEAD"], true) !== INTEGRATION || !carriesGate(cwd)) return [];
  // A clean "git merge" deletes MERGE_HEAD before pre-merge-commit and exports GITHEAD_<sha> for each merged head.
  const mergeHead = git(cwd, ["rev-parse", "--verify", "--quiet", "MERGE_HEAD"], true);
  const heads = mergeHead ? [mergeHead] : Object.keys(process.env).map((k) => /^GITHEAD_([0-9a-f]{40,64})$/.exec(k)).filter(Boolean).map((m) => m[1]);
  const incoming = heads.filter((head) => !pulled(cwd, head));
  if (!incoming.length) return [];
  const tree = stagedTree(cwd);
  const v = verdict(cwd, "this merge into dev/build", [...new Set(incoming.flatMap((head) => paths(cwd, "HEAD", head)))], tree);
  return v ? [v] : [];
}

// Each merge on the first-parent line is judged on its own tree. The other commits on that line (a fast-forward
// landing of a lane, or direct commits that are not docs or tests only) are judged together on the tree of HEAD.
// As at merge time, a commit counts only when its first parent carries the gate: older landings are not judged.
function checkPush(cwd) {
  if (!onIntegration(cwd) || !carriesGate(cwd)) return [];
  const upstream = git(cwd, ["rev-parse", "--verify", "--quiet", "@{upstream}"], true) || git(cwd, ["rev-parse", "--verify", "--quiet", "refs/remotes/origin/" + INTEGRATION], true);
  if (!upstream) return [];
  const line = (git(cwd, ["rev-list", "--reverse", "--first-parent", "--parents", upstream + "..HEAD"]) || "").split("\n").filter(Boolean).map((l) => l.split(" "));
  const out = [];
  const unmerged = new Set();
  for (const [commit, parent, incoming] of line) {
    if (!carriesGate(cwd, parent)) continue;
    if (!incoming) {
      if (!directExempt(cwd, commit)) for (const file of paths(cwd, parent, commit)) unmerged.add(file);
      continue;
    }
    if (pulled(cwd, incoming)) continue;
    const v = verdict(cwd, "merge " + commit.slice(0, 12) + " into dev/build", paths(cwd, parent, incoming), git(cwd, ["rev-parse", commit + "^{tree}"]));
    if (v) out.push(v);
  }
  if (unmerged.size) {
    const v = verdict(cwd, "commits on dev/build that came in without a merge (a fast-forward landing or direct commits) up to " + line[line.length - 1][0].slice(0, 12), [...unmerged], git(cwd, ["rev-parse", "HEAD^{tree}"]));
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
