"use strict";
// Shared file listing for scripts/verify/checks.d checks.
//   --staged  only the files in the git index (pre-commit); content is read from the index
//   --all     every tracked file (pre-push, CI); content is read from the working tree
const { execFileSync } = require("node:child_process");
const fs = require("node:fs");
const path = require("node:path");
const { changedPaths } = require("./changed-paths");

const REPO_ROOT = path.resolve(__dirname, "../../..");

function git(args, root) {
  return execFileSync("git", args, { cwd: root, encoding: "utf8", maxBuffer: 256 * 1024 * 1024 });
}

function parseMode(argv) {
  const staged = argv.includes("--staged");
  const all = argv.includes("--all");
  if (staged && all) throw new Error("use either --staged or --all, not both");
  return staged ? "staged" : "all";
}

function listFiles(mode, root = REPO_ROOT) {
  if (mode === "staged") return changedPaths({ root, staged: true, side: "present" });
  return git(["ls-files", "-z"], root).split("\0").filter(Boolean);
}

// The index of root: the paths it holds, and those whose file on disk is not the indexed content. Two git calls for
// the tree, where one "git show" per file took 14 s of a 22 s docs commit (check-repo-guards.js reads every file).
const indexes = new Map();
function indexOf(root) {
  if (!indexes.has(root)) {
    const list = (args) => new Set(git(args, root).split("\0").filter(Boolean));
    indexes.set(root, { tracked: list(["ls-files", "-z"]), differs: list(["diff-files", "--name-only", "-z"]) });
  }
  return indexes.get(root);
}

function readFile(mode, rel, root = REPO_ROOT) {
  try {
    if (mode === "staged") {
      const index = indexOf(root);
      if (!index.tracked.has(rel)) return null;
      // A file that is the same on disk is read from disk. A symlink is not: git holds its target, not the file behind it.
      if (index.differs.has(rel) || fs.lstatSync(path.join(root, rel)).isSymbolicLink()) return git(["show", `:${rel}`], root);
    }
    return fs.readFileSync(path.join(root, rel), "utf8");
  } catch {
    return null;
  }
}

module.exports = { REPO_ROOT, parseMode, listFiles, readFile, git };
