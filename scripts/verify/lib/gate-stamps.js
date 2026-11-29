"use strict";
// Gate stamps: refs/gates/<tier>/<tree>, each pointing at the commit whose tree that gate passed.
//   stamped(cwd, tier, tree)                 a stamp of that tier or a higher one is on that tree
//   stampedSegments(cwd, base, head)         the stamped tips on the first-parent line base..head, oldest first, as
//                                            { base (the previous tip, or base), tip, tree, tier, commits (the
//                                            segment's first-parent commits, oldest first) }
// Stand-in with the API of the helper of fix/gate-runs-all-checks (M4), which replaces this file when it lands.
const { spawnSync } = require("node:child_process");

const RANK = { docs: 0, design: 1, full: 2 };

const git = (cwd, args) => {
  const result = spawnSync("git", args, { cwd, encoding: "utf8", maxBuffer: 64 * 1024 * 1024 });
  return result.status === 0 ? result.stdout : null;
};

function stamps(cwd) {
  const byTip = new Map();
  for (const row of (git(cwd, ["for-each-ref", "--format=%(objectname) %(refname)", "refs/gates/"]) || "").split("\n").filter(Boolean)) {
    const [oid, ref] = row.split(" ");
    const [, , tier, tree] = ref.split("/");
    if (!(tier in RANK) || !tree) continue;
    const known = byTip.get(oid);
    if (!known || RANK[tier] > RANK[known.tier]) byTip.set(oid, { tier, tree });
  }
  return byTip;
}

function stamped(cwd, tier, tree) {
  return [...stamps(cwd).values()].some((stamp) => stamp.tree === tree && RANK[stamp.tier] >= RANK[tier]);
}

function stampedSegments(cwd, base, head = "HEAD") {
  const byTip = stamps(cwd);
  const line = (git(cwd, ["rev-list", "--reverse", "--first-parent", "--format=%H %T", "--no-commit-header", `${base}..${head}`]) || "").split("\n").filter(Boolean);
  const segments = [];
  let commits = [];
  let from = base;
  for (const row of line) {
    const [sha, tree] = row.split(" ");
    commits.push(sha);
    const stamp = byTip.get(sha);
    if (!stamp || stamp.tree !== tree) continue;
    segments.push({ base: from, tip: sha, tree, tier: stamp.tier, commits });
    from = sha;
    commits = [];
  }
  return segments;
}

module.exports = { stamped, stampedSegments };
