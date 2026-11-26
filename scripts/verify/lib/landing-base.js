"use strict";
// The commit a branch lands on: the newest commit HEAD shares with dev/build or origin/dev/build, whichever exist.
// "git merge-base HEAD <ref> <ref>" takes the merge base of HEAD with a virtual merge of the refs, so a stale local
// dev/build cannot hide a newer origin/dev/build, nor a stale origin/dev/build a newer local one.
// Returns { commit, refs } or { error: "no-ref" | "no-merge-base", refs }. A caller must fail on an error: passing
// with an unknown base checks nothing.
const { spawnSync } = require("node:child_process");

const LANDING_REFS = ["dev/build", "origin/dev/build"];

function landingBase(root, refs = LANDING_REFS, head = "HEAD") {
  const git = (args) => spawnSync("git", args, { cwd: root, encoding: "utf8" });
  const found = refs.filter((ref) => git(["rev-parse", "--verify", "--quiet", `${ref}^{commit}`]).status === 0);
  if (!found.length) return { error: "no-ref", refs };
  const base = git(["merge-base", head, ...found]);
  const commit = base.status === 0 ? base.stdout.trim() : "";
  return commit ? { commit, refs: found } : { error: "no-merge-base", refs: found };
}

module.exports = { landingBase, LANDING_REFS };
