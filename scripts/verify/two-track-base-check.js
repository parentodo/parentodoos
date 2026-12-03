#!/usr/bin/env node
// The harness gate's first row: run the BASE commit's own supervisor on the head tree. It is a separate entry point and
// it loads no other head gate module: it extracts the base copy with node builtins and runs the BASE copy's own
// supervisor, so a lane that edits any other gate file cannot neuter the row. The head's rules judge only a base that
// predates the harness gate (the flip's first landing), behind a BOOTSTRAP line printed before the head is loaded.
// The extraction mirrors lib/base-copy.js on purpose: this file must not load it, or a one-file edit there reopens the
// row. The base copy it extracts carries its own lib for the base supervisor.
//   node scripts/verify/two-track-base-check.js <base> <head>
"use strict";
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { spawnSync } = require("node:child_process");

const FROZEN_RUNNERS = [
  "scripts/verify/risk-tier.js", "scripts/verify/merge-gate.js", "scripts/verify/diff-risk.js", "scripts/verify/gate-runner.js",
  "scripts/verify/run-merge-gate.sh", "scripts/verify/land-ff.sh", "scripts/verify/lib/changed-paths.js", "scripts/verify/lib/gate-stamp.js",
  "scripts/verify/check-stamps.js", "scripts/verify/lib/flaky-quarantine.js", "scripts/verify/lib/impact-manifest.js", "scripts/verify/lib/track-select.sh",
  "scripts/build/git-hooks/pre-commit", "scripts/build/git-hooks/commit-msg", "scripts/build/git-hooks/pre-merge-commit",
  "scripts/build/git-hooks/pre-push", "scripts/build/git-hooks/post-merge", "scripts/build/git-hooks/branch-policy.sh", "scripts/build/push-std.sh",
];
const ARCHIVE_PATHS = ["scripts/verify", "scripts/build/git-hooks", "scripts/build/push-std.sh", "scripts/build/build-paths.sh"];
const GIT_ENV = { ...process.env, GIT_NO_REPLACE_OBJECTS: "1" };
for (const name of ["GIT_DIR", "GIT_INDEX_FILE", "GIT_WORK_TREE", "GIT_PREFIX"]) delete GIT_ENV[name];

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

// The base copy of the tools, extracted to a temp dir. Caller removes it.
function baseCopy(root, base) {
  const missing = FROZEN_RUNNERS.find((rel) => spawnSync("git", ["cat-file", "-e", base + ":" + rel], { cwd: root, env: GIT_ENV }).status !== 0);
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
    // A base that has the supervisor in git but not in the copy is a broken extraction, not a pre-harness base.
    if (!fs.existsSync(tool)) {
      if (git(root, ["cat-file", "-e", baseSha + ":scripts/verify/two-track-gate.js"]) !== null) return refuse("the base copy lost scripts/verify/two-track-gate.js");
      return headRules(root, copy.dir, baseSha, headSha, "the base " + baseSha.slice(0, 12) + " has no harness supervisor");
    }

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
