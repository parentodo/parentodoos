#!/usr/bin/env node
// The base copy of the gate tools: the files whose version a harness landing must not lower, and the extraction and
// validation the supervisor and its first-row entry point share. No stamp, pass or cache is read here; the copy only
// names what runs. The entry point does not load the head's supervisor, so a lane that edits only the supervisor cannot
// neuter the row.
"use strict";
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { spawnSync } = require("node:child_process");

// The tools whose version a harness landing must not lower: the base copy of each runs, and each must exist at the base.
// The supervisor itself is the entry point, so the first row invokes the BASE copy through two-track-base-check.js; it is
// not a frozen runner, and neither is that entry point (the flip's own base predates both).
const FROZEN_RUNNERS = [
  "scripts/verify/risk-tier.js", "scripts/verify/merge-gate.js", "scripts/verify/diff-risk.js", "scripts/verify/gate-runner.js",
  "scripts/verify/run-merge-gate.sh", "scripts/verify/land-ff.sh", "scripts/verify/lib/changed-paths.js", "scripts/verify/lib/gate-stamp.js",
  "scripts/verify/check-stamps.js", "scripts/verify/lib/flaky-quarantine.js", "scripts/verify/lib/impact-manifest.js", "scripts/verify/lib/track-select.sh",
  "scripts/build/git-hooks/pre-commit", "scripts/build/git-hooks/commit-msg", "scripts/build/git-hooks/pre-merge-commit",
  "scripts/build/git-hooks/pre-push", "scripts/build/git-hooks/post-merge", "scripts/build/git-hooks/branch-policy.sh", "scripts/build/push-std.sh",
];
// build-paths.sh is self-contained and the changed-paths pin resolves it from the copy, so the copy carries it.
const ARCHIVE_PATHS = ["scripts/verify", "scripts/build/git-hooks", "scripts/build/push-std.sh", "scripts/build/build-paths.sh"];
const GIT_ENV = { ...process.env, GIT_NO_REPLACE_OBJECTS: "1" };
for (const name of ["GIT_DIR", "GIT_INDEX_FILE", "GIT_WORK_TREE", "GIT_PREFIX"]) delete GIT_ENV[name];

const firstLine = (text) => String(text || "").split("\n")[0];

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

module.exports = { FROZEN_RUNNERS, ARCHIVE_PATHS, GIT_ENV, baseCopy };
