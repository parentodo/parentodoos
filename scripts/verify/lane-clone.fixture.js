"use strict";
// A clone of a checkout, with its uncommitted edits, that a test may break: the red fixtures of the checks.d checks
// (checks-red-fixtures.test.js), the runner path of the agent-guard checks (agentguard-checks.test.js) and the
// commit-time proof of check 65 all edit this copy, never the checkout the user works in.
//   laneClone({ source, checks, branch, heavy, plant })
//     source   the checkout to copy (default: the one that holds this file)
//     checks   keep only these checks.d files, so a run through run-checks.sh is fast and judges only them; none
//              given keeps every check (a check may read another: 30 reads 10 and 11, 32 runs 11)
//     branch   the clone's branch. Never dev/build: 74-merge-gate.sh would judge the setup commit as a direct
//              dev/build commit, so the result would depend on the branch of the source checkout.
//     heavy    true keeps the bytes of the app images, fonts and design file (see below); a check run directly on the
//              clone needs them (14, 21, 42 and 55 read those files), a run through run-checks.sh must not have them
//     plant    called with the clone's folder before the setup commit, to add files every reset keeps
//   attachLane(dir): the same handle for a clone another process made (the kill test of the red-fixture proof)
//   returns { dir, git, sh, reset, remove }
//     git(...args)             runs git in the clone and fails on a non-zero exit; returns stdout
//     sh(cmd, args, options)   spawnSync in the clone with the sealed test env plus PARENTODO_GATE_NO_CACHE=1, so no
//                              recorded pass hides a red; options: input, env (added; undefined removes a name), cwd
//     reset()                  back to the setup commit: tracked files restored, every other file removed
//     remove()                 deletes the clone
// App images, fonts and the design file are 91 MB of the 112 MB tree, and each run-checks.sh call writes a snapshot
// of the whole tree; on the Intel build Macs those writes stalled the disk for every other script test. They stay at
// their paths as empty files, which is safe only for a check that does not read their bytes.
const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const { sealedEnv } = require("../build/lib/test-env");
const { changedPaths } = require("./lib/changed-paths");

const HEAVY = /^(designs|parentodo-ios\/Parentodo\/Resources)\//;
const GIT_HOOK_ENV = ["GIT_DIR", "GIT_INDEX_FILE", "GIT_WORK_TREE", "GIT_PREFIX"];

function run(cwd, cmd, args, { input, env = {} } = {}) {
  const full = sealedEnv({ PARENTODO_GATE_NO_CACHE: "1", ...env });
  for (const key of GIT_HOOK_ENV) delete full[key];
  for (const key of Object.keys(full)) if (full[key] === undefined) delete full[key];
  return spawnSync(cmd, args, { cwd, env: full, input, encoding: "utf8", maxBuffer: 64 * 1024 * 1024 });
}
function gitIn(cwd, ...args) {
  const result = run(cwd, "git", args);
  assert.equal(result.status, 0, "git " + args.join(" ") + "\n" + result.stderr);
  return result.stdout;
}

const SETUP_REF = "refs/lane-clone/setup";

function attachLane(dir) {
  const setup = gitIn(dir, "rev-parse", SETUP_REF).trim();
  return {
    dir,
    git: (...args) => gitIn(dir, ...args),
    sh: (cmd, args, options = {}) => run(options.cwd || dir, cmd, args, options),
    reset() {
      gitIn(dir, "reset", "-q", "--hard", setup);
      gitIn(dir, "clean", "-q", "-fdx");
    },
    remove: () => fs.rmSync(path.dirname(dir), { recursive: true, force: true }),
  };
}

function laneClone({ source = path.join(__dirname, "..", ".."), checks, branch = "fixture-lane", heavy = false, plant } = {}) {
  // The real path: macOS names the temp folder /var/..., git and the checks print /private/var/...
  const tmp = fs.realpathSync(fs.mkdtempSync(path.join(os.tmpdir(), "lane-clone-")));
  const dir = path.join(tmp, "clone");
  const remove = () => fs.rmSync(tmp, { recursive: true, force: true });
  try {
    gitIn(tmp, "clone", "-q", "--shared", "--no-checkout", source, "clone");
    gitIn(dir, "update-ref", "refs/heads/" + branch, gitIn(dir, "rev-parse", "HEAD").trim());
    gitIn(dir, "symbolic-ref", "HEAD", "refs/heads/" + branch);
    gitIn(dir, "reset", "-q");
    const tracked = gitIn(dir, "ls-files", "-z").split("\0").filter(Boolean);
    const blank = (rel) => !heavy && HEAVY.test(rel);
    const checkout = run(dir, "git", ["checkout-index", "-z", "--stdin"], { input: tracked.filter((rel) => !blank(rel)).join("\0") });
    assert.equal(checkout.status, 0, checkout.stderr);
    for (const rel of tracked.filter(blank)) {
      fs.mkdirSync(path.dirname(path.join(dir, rel)), { recursive: true });
      fs.writeFileSync(path.join(dir, rel), "");
    }
    const untracked = gitIn(source, "ls-files", "-z", "--others", "--exclude-standard").split("\0").filter(Boolean);
    for (const rel of [...changedPaths({ root: source, from: "HEAD", side: "present" }), ...untracked]) {
      const from = path.join(source, rel);
      const to = path.join(dir, rel);
      fs.mkdirSync(path.dirname(to), { recursive: true });
      fs.rmSync(to, { force: true });
      if (fs.lstatSync(from).isSymbolicLink()) fs.symlinkSync(fs.readlinkSync(from), to);
      else {
        fs.copyFileSync(from, to);
        fs.chmodSync(to, fs.statSync(from).mode & 0o777);
      }
    }
    for (const rel of changedPaths({ root: source, from: "HEAD", side: "deleted" })) fs.rmSync(path.join(dir, rel), { force: true });
    if (checks) {
      for (const name of fs.readdirSync(path.join(dir, "scripts/verify/checks.d"))) {
        if (name !== "README" && !checks.includes(name)) fs.rmSync(path.join(dir, "scripts/verify/checks.d", name));
      }
    }
    if (plant) plant(dir);
    gitIn(dir, "add", "-A");
    gitIn(dir, "-c", "user.name=T", "-c", "user.email=t@example.com", "commit", "-q", "--no-verify", "--allow-empty", "-m", "lane clone setup");
    gitIn(dir, "update-ref", SETUP_REF, "HEAD");
  } catch (error) {
    remove();
    throw error;
  }
  return attachLane(dir);
}

module.exports = { laneClone, attachLane };
