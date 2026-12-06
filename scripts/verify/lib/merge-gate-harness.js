"use strict";
// The repos, stamps and git helpers shared by merge-gate.test.js and merge-gate-calendar.test.js.
const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const gateStamp = require("./gate-stamp");
const { setLockOfThisMac, anchorEntryPoint } = require("../../build/lib/lock-fixture");

const here = (...parts) => path.join(__dirname, "..", ...parts);
// The shipped lock reader, re-pointed by repoWithLane so the fixture asks a lock of its own.
const GATE_HOLD_CHECK = path.join(__dirname, "..", "..", "build", "lib", "gate-hold-check.sh");
const GATE = {
  "scripts/verify/merge-gate.js": here("merge-gate.js"),
  // merge-gate.js requires these three at load; the base must carry them or a landing cannot be judged.
  "scripts/verify/diff-risk.js": here("diff-risk.js"),
  "scripts/verify/risk-tier.js": here("risk-tier.js"),
  "scripts/verify/lib/changed-paths.js": here("lib", "changed-paths.js"),
  "scripts/verify/lib/gate-stamp.js": here("lib", "gate-stamp.js"),
  // merge-gate.js requires these at load since the impact manifest and the quarantine joined the gate.
  "scripts/verify/lib/impact-manifest.js": here("lib", "impact-manifest.js"),
  "scripts/verify/lib/flaky-quarantine.js": here("lib", "flaky-quarantine.js"),
};

// The files the hooks source from their own folder (branch-policy.sh, judge-tools.sh), so a hook copied into a fixture
// repo finds them. A new one needs no edit here.
function hookHelpers() {
  const dir = path.join(__dirname, "..", "..", "build", "git-hooks");
  return Object.fromEntries(fs.readdirSync(dir).filter((name) => name.endsWith(".sh")).map((name) => ["scripts/build/git-hooks/" + name, path.join(dir, name)]));
}

function git(cwd, ...args) {
  const result = spawnSync("git", args, { cwd, encoding: "utf8" });
  assert.equal(result.status, 0, "git " + args.join(" ") + "\n" + result.stderr);
  return result.stdout.trim();
}

function put(repo, rel, text) {
  fs.mkdirSync(path.dirname(path.join(repo, rel)), { recursive: true });
  fs.writeFileSync(path.join(repo, rel), text);
}

// The stamp a merge gate records for the tree of commit (default: HEAD's). The 4th argument is the base of the range
// (a short kind names it in the ref, as run-merge-gate.sh records it) or, when it names a tree and not a commit, the
// tree itself (a merge's staged tree, which no commit holds yet).
function stamp(repo, kind, commit = "HEAD", baseOrTree = "") {
  if (!baseOrTree) return stampTree(repo, kind, git(repo, "rev-parse", commit + "^{tree}"), "");
  const asCommit = spawnSync("git", ["rev-parse", "--verify", "--quiet", baseOrTree + "^{commit}"], { cwd: repo, encoding: "utf8" });
  if (asCommit.status === 0) return stampTree(repo, kind, git(repo, "rev-parse", commit + "^{tree}"), baseOrTree);
  return stampTree(repo, kind, baseOrTree, "");
}

// The stamp a merge gate records for an explicit tree (the staged tree of a merge being committed), on HEAD.
function stampTree(repo, kind, tree, base = "") {
  const ref = "refs/gates/" + kind + "/" + tree + (base ? "/" + git(repo, "rev-parse", base) : "");
  assert.ok(gateStamp.write(repo, ref, "HEAD"), "no stamp written for " + ref);
  return ref;
}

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
  const lockLib = path.join(repo, "scripts/build/lib/flock-unit.sh");
  const holdCheck = path.join(repo, "scripts/build/lib/gate-hold-check.sh");
  if (fs.existsSync(lockLib)) setLockOfThisMac(lockLib, path.join(tmp, "this-mac.lock"));
  if (fs.existsSync(holdCheck)) anchorEntryPoint(holdCheck, repo);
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

module.exports = { git, put, here, GATE, hookHelpers, stamp, stampTree, repoWithLane, GATE_HOLD_CHECK };
