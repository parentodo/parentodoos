"use strict";
// Shared file listing for scripts/verify/checks.d checks.
//   --staged  only the files in the git index (pre-commit); content is read from the index
//   --all     every tracked file (pre-push, CI); content is read from the working tree
const { execFileSync } = require("node:child_process");
const fs = require("node:fs");
const path = require("node:path");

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
  const out =
    mode === "staged"
      ? git(["diff", "--cached", "--name-only", "-z", "--diff-filter=ACMR"], root)
      : git(["ls-files", "-z"], root);
  return out.split("\0").filter(Boolean);
}

function readFile(mode, rel, root = REPO_ROOT) {
  try {
    if (mode === "staged") return git(["show", `:${rel}`], root);
    return fs.readFileSync(path.join(root, rel), "utf8");
  } catch {
    return null;
  }
}

module.exports = { REPO_ROOT, parseMode, listFiles, readFile, git };
