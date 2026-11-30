#!/usr/bin/env node
"use strict";
// The gate stamps that gate-runner.js records (refs/gates/<tier>/<tree> -> the commit it gated), and the train
// segments they close on a first-parent line. Users: merge-gate.js (MERGE-GATE, check 74).
//   stamped(cwd, tier, tree)            a gate of tier or higher passed on tree
//   stampedSegments(cwd, base, head)    base..head on the first-parent line, cut after each stamped commit
const { execFileSync } = require("node:child_process");
const fs = require("node:fs");
const path = require("node:path");

const git = (cwd, args) => execFileSync("git", args, { cwd, encoding: "utf8", maxBuffer: 256 * 1024 * 1024 }).trim();

// The tier ranks: "rank" of scripts/verify/gate-tiers.json, read as data, so no code of the tree runs. Empty when the
// file is missing or not JSON: then no stamp counts.
function ranks() {
  try { return JSON.parse(fs.readFileSync(path.join(__dirname, "..", "gate-tiers.json"), "utf8")).rank || {}; } catch { return {}; }
}

// Tree -> the highest tier stamped on it. for-each-ref lists real refs only, so a branch or tag named refs/gates/...
// is no stamp.
function stampTiers(cwd, rank = ranks()) {
  const best = new Map();
  for (const name of git(cwd, ["for-each-ref", "--format=%(refname:strip=2)", "refs/gates/"]).split("\n").filter(Boolean)) {
    const [tier, tree] = name.split("/");
    if (Object.hasOwn(rank, tier) && (!best.has(tree) || rank[tier] > rank[best.get(tree)])) best.set(tree, tier);
  }
  return best;
}

function stamped(cwd, tier, tree) {
  const rank = ranks();
  const best = stampTiers(cwd, rank).get(tree);
  return best !== undefined && Object.hasOwn(rank, tier) && rank[best] >= rank[tier];
}

// Oldest first. Each segment is { base, tip, tree, tier, commits }: base is the commit before its first commit, tip its
// last commit, tree the tree of tip, tier the highest stamp on that tree (null only for a last segment that ends
// unstamped at head), and commits every first-parent commit in it, oldest first. A train gated at its tip and landed by
// fast-forward is one segment: the gate ran on a tree that holds every merge in it.
function stampedSegments(cwd, base, head = "HEAD") {
  const tiers = stampTiers(cwd);
  const rows = git(cwd, ["log", "--reverse", "--first-parent", "--format=%H %T", base + ".." + head]).split("\n").filter(Boolean).map((l) => l.split(" "));
  const segments = [];
  let start = git(cwd, ["rev-parse", "--verify", base + "^{commit}"]);
  let commits = [];
  for (const [commit, tree] of rows) {
    commits.push(commit);
    if (!tiers.has(tree)) continue;
    segments.push({ base: start, tip: commit, tree, tier: tiers.get(tree), commits });
    start = commit;
    commits = [];
  }
  if (commits.length) segments.push({ base: start, tip: commits[commits.length - 1], tree: rows[rows.length - 1][1], tier: null, commits });
  return segments;
}

module.exports = { stamped, stampedSegments };

if (require.main === module) {
  const [base, head] = process.argv.slice(2);
  if (!base) {
    console.error("usage: gate-stamps.js <base> [head]   prints the stamped segments of base..head as JSON");
    process.exit(2);
  }
  console.log(JSON.stringify(stampedSegments(process.cwd(), base, head), null, 2));
}
