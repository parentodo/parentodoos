"use strict";
const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { spawnSync } = require("node:child_process");

// checkPush reads the push target from the environment; a test run inside a pre-push hook must not inherit one.
delete process.env.PARENTODO_PUSH_REF;
delete process.env.PARENTODO_PUSH_BASE;

function git(cwd, ...args) {
  const result = spawnSync("git", args, { cwd, encoding: "utf8" });
  assert.equal(result.status, 0, "git " + args.join(" ") + "\n" + result.stderr);
  return result.stdout.trim();
}

function put(repo, rel, text) {
  fs.mkdirSync(path.dirname(path.join(repo, rel)), { recursive: true });
  fs.writeFileSync(path.join(repo, rel), text);
}

const here = (...parts) => path.join(__dirname, ...parts);
const GATE = { "scripts/verify/merge-gate.js": here("merge-gate.js"), "scripts/verify/diff-risk.js": here("diff-risk.js"), "scripts/verify/risk-tier.js": here("risk-tier.js"), "scripts/verify/lib/changed-paths.js": here("lib", "changed-paths.js"), "scripts/verify/lib/gate-stamp.js": here("lib", "gate-stamp.js"), "scripts/verify/lib/impact-manifest.js": here("lib", "impact-manifest.js"), "scripts/verify/lib/flaky-quarantine.js": here("lib", "flaky-quarantine.js") };

// dev/build (carrying the gate) with an upstream, and a lane that changes the given files. base: extra files of the
// first commit, as {path in the repo: absolute path of the source}, copied with their executable bit.
function repoWithLane(files, base = GATE, links = {}) {
  const tmp = fs.mkdtempSync(path.join(os.tmpdir(), "merge-gate-"));
  const origin = path.join(tmp, "origin.git");
  const repo = path.join(tmp, "repo");
  git(tmp, "init", "-q", "--bare", origin);
  git(tmp, "init", "-q", "-b", "dev/build", repo);
  git(repo, "config", "user.email", "t@example.com");
  git(repo, "config", "user.name", "T");
  put(repo, "README.md", "x\n");
  for (const [rel, from] of Object.entries(base)) {
    put(repo, rel, fs.readFileSync(from));
    fs.chmodSync(path.join(repo, rel), fs.statSync(from).mode & 0o777);
  }
  for (const [rel, target] of Object.entries(links)) {
    fs.mkdirSync(path.dirname(path.join(repo, rel)), { recursive: true });
    fs.symlinkSync(target, path.join(repo, rel));
  }
  git(repo, "add", ".");
  git(repo, "commit", "-qm", "base");
  git(repo, "remote", "add", "origin", origin);
  git(repo, "push", "-q", "-u", "origin", "dev/build");
  git(repo, "checkout", "-qb", "lane");
  for (const rel of files) put(repo, rel, "change\n");
  git(repo, "add", ".");
  git(repo, "commit", "-qm", "lane change");
  git(repo, "checkout", "-q", "dev/build");
  return repo;
}

module.exports = { git, put, here, GATE, repoWithLane };
