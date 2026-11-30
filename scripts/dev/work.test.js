"use strict";

const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { spawnSync } = require("node:child_process");

const WORK = path.join(__dirname, "work.sh");
const SHIM = path.resolve(__dirname, "..", "work.sh");
const CHILD_LIMIT_MS = 120000;

function run(cmd, args, opts = {}) {
  const r = spawnSync(cmd, args, { encoding: "utf8", stdio: ["ignore", "pipe", "pipe"], timeout: CHILD_LIMIT_MS, killSignal: "SIGKILL", ...opts });
  if (r.error) throw r.error;
  return r;
}

// A caller inside a git hook exports GIT_DIR and friends, and a caller's lane settings must not
// steer the throwaway worlds, so both are dropped.
function envFor(home, extra = {}) {
  const kept = Object.fromEntries(Object.entries(process.env).filter(([key]) => !key.startsWith("GIT_") && !key.startsWith("PARENTODO_")));
  return { ...kept, GIT_CONFIG_NOSYSTEM: "1", HOME: home, ...extra };
}

function git(args, cwd, home, extra = {}) {
  const r = run("git", args, { cwd, env: envFor(home, extra) });
  assert.equal(r.status, 0, `git ${args.join(" ")} failed: ${r.stderr}`);
  return r;
}

function makeWorld(t) {
  const base = fs.realpathSync(fs.mkdtempSync(path.join(os.tmpdir(), "work-test-")));
  t.after(() => fs.rmSync(base, { recursive: true, force: true }));
  const repo = path.join(base, "repo");
  const home = path.join(base, "home");
  const wt = path.join(base, "wt");
  fs.mkdirSync(repo);
  fs.mkdirSync(home);
  git(["init", "-q"], repo, home);
  git(["config", "user.name", "Work Test"], repo, home);
  git(["config", "user.email", "work-test@example.invalid"], repo, home);
  fs.writeFileSync(path.join(repo, "README.md"), "one\n");
  git(["add", "README.md"], repo, home);
  git(["commit", "-q", "-m", "init"], repo, home);
  git(["branch", "-m", "dev/build"], repo, home);
  return { base, repo, home, wt };
}

function work(world, args, { cwd = world.repo } = {}) {
  return run("bash", [WORK, ...args], { cwd, env: envFor(world.home, { PARENTODO_WORKTREE_ROOT: world.wt }) });
}

function workDefaultRoot(world, args, { cwd = world.repo } = {}) {
  return run("bash", [WORK, ...args], { cwd, env: envFor(world.home) });
}

function commonDir(dir, home) {
  return path.resolve(dir, git(["rev-parse", "--git-common-dir"], dir, home).stdout.trim());
}

test("start opens a lane with the branch, worktree, report and checks line", (t) => {
  const w = makeWorld(t);
  const r = work(w, ["start", "ios", "sync-fix"]);
  assert.equal(r.status, 0, r.stderr);
  const lane = path.join(w.wt, "ios-sync-fix");
  assert.ok(fs.existsSync(lane), r.stderr);
  assert.equal(git(["rev-parse", "--abbrev-ref", "HEAD"], lane, w.home).stdout.trim(), "feat/ios-sync-fix");
  assert.match(r.stdout, /^work: lane ready\n/);
  assert.match(r.stdout, /branch:   feat\/ios-sync-fix/);
  assert.ok(r.stdout.includes(`worktree: ${lane}`), r.stdout);
  assert.ok(r.stdout.includes(`report:   ${path.join(w.home, "lane-ios-sync-fix.md")}`), r.stdout);
  assert.match(r.stdout, /checks:   run 'scripts\/work\.sh check' in the worktree after your first commit/);
});

test("--type fix names the branch fix/<area>-<what>", (t) => {
  const w = makeWorld(t);
  const r = work(w, ["start", "ios", "sync-fix", "--type", "fix"]);
  assert.equal(r.status, 0, r.stderr);
  assert.match(r.stdout, /branch:   fix\/ios-sync-fix/);
  assert.equal(git(["rev-parse", "--abbrev-ref", "HEAD"], path.join(w.wt, "ios-sync-fix"), w.home).stdout.trim(), "fix/ios-sync-fix");
});

test("--base branches from the commit it names, not from the ref tip", (t) => {
  const w = makeWorld(t);
  const first = git(["rev-parse", "HEAD"], w.repo, w.home).stdout.trim();
  fs.writeFileSync(path.join(w.repo, "second.txt"), "two\n");
  git(["add", "second.txt"], w.repo, w.home);
  git(["commit", "-q", "-m", "second"], w.repo, w.home);
  const r = work(w, ["start", "ios", "sync-fix", "--base", first]);
  assert.equal(r.status, 0, r.stderr);
  assert.equal(git(["rev-parse", "HEAD"], path.join(w.wt, "ios-sync-fix"), w.home).stdout.trim(), first);
});

test("the default worktree root is $HOME/parentodo-wt with no override", (t) => {
  const w = makeWorld(t);
  const r = workDefaultRoot(w, ["start", "ios", "sync-fix"]);
  assert.equal(r.status, 0, r.stderr);
  assert.ok(fs.existsSync(path.join(w.home, "parentodo-wt", "ios-sync-fix")), r.stdout);
});

test("build-paths.sh sets the default worktree root when the source has one", (t) => {
  const w = makeWorld(t);
  const policyRoot = path.join(w.base, "policy-wt");
  const stub = path.join(w.repo, "scripts/build/build-paths.sh");
  fs.mkdirSync(path.dirname(stub), { recursive: true });
  fs.writeFileSync(stub, `#!/bin/sh\necho '${policyRoot}'\n`, { mode: 0o755 });
  git(["add", "scripts/build/build-paths.sh"], w.repo, w.home);
  git(["commit", "-q", "-m", "policy paths"], w.repo, w.home);
  const r = workDefaultRoot(w, ["start", "ios", "sync-fix"]);
  assert.equal(r.status, 0, r.stderr);
  assert.ok(fs.existsSync(path.join(policyRoot, "ios-sync-fix")), r.stdout);
});

test("an unknown area is refused, naming the area and the registry", (t) => {
  const w = makeWorld(t);
  const r = work(w, ["start", "nope", "sync-fix"]);
  assert.equal(r.status, 2);
  assert.match(r.stderr, /^work: /);
  assert.match(r.stderr, /nope/);
  assert.match(r.stderr, /scripts\/dev\/work-areas\.txt/);
});

test("a type outside the five is refused, and the Fix names all five", (t) => {
  const w = makeWorld(t);
  const r = work(w, ["start", "ios", "sync-fix", "--type", "build"]);
  assert.equal(r.status, 2);
  assert.match(r.stderr, /feat, fix, docs, chore, design/);
});

test("a what with an underscore, a slash, or a bad hyphen is refused", (t) => {
  const w = makeWorld(t);
  for (const what of ["Sync_Fix", "sync/fix", "sync-", "a--b"]) {
    const r = work(w, ["start", "ios", what]);
    assert.equal(r.status, 2, `${what} was accepted`);
  }
});

test("a dirty source is refused, naming the word dirty", (t) => {
  const w = makeWorld(t);
  fs.writeFileSync(path.join(w.repo, "scratch.txt"), "x\n");
  const r = work(w, ["start", "ios", "sync-fix"]);
  assert.equal(r.status, 2);
  assert.match(r.stderr, /dirty/);
});

test("a branch that already exists is refused", (t) => {
  const w = makeWorld(t);
  git(["branch", "feat/ios-sync-fix"], w.repo, w.home);
  const r = work(w, ["start", "ios", "sync-fix"]);
  assert.equal(r.status, 2);
  assert.match(r.stderr, /already exists/);
});

test("a worktree path that already exists is refused", (t) => {
  const w = makeWorld(t);
  fs.mkdirSync(path.join(w.wt, "ios-sync-fix"), { recursive: true });
  const r = work(w, ["start", "ios", "sync-fix"]);
  assert.equal(r.status, 2);
  assert.match(r.stderr, /already exists/);
});

test("a base that does not resolve is refused", (t) => {
  const w = makeWorld(t);
  const r = work(w, ["start", "ios", "sync-fix", "--base", "no-such-ref"]);
  assert.equal(r.status, 2);
  assert.match(r.stderr, /no-such-ref/);
});

test("start from a linked worktree registers the lane in the main checkout", (t) => {
  const w = makeWorld(t);
  const linked = path.join(w.base, "linked");
  git(["worktree", "add", "-q", "-b", "scratch", linked, "HEAD"], w.repo, w.home);
  const r = work(w, ["start", "ios", "sync-fix"], { cwd: linked });
  assert.equal(r.status, 0, r.stderr);
  assert.equal(commonDir(path.join(w.wt, "ios-sync-fix"), w.home), commonDir(w.repo, w.home));
});

test("check prints the diff-risk tier, the gate steps and the report line", (t) => {
  const w = makeWorld(t);
  git(["checkout", "-q", "-b", "feat/ios-sync-fix"], w.repo, w.home);
  fs.writeFileSync(path.join(w.repo, "lane.txt"), "lane\n");
  git(["add", "lane.txt"], w.repo, w.home);
  git(["commit", "-q", "-m", "lane work"], w.repo, w.home);
  const stub = path.join(w.repo, "scripts/verify/diff-risk.js");
  fs.mkdirSync(path.dirname(stub), { recursive: true });
  fs.writeFileSync(stub, 'console.log("DIFF-RISK tier=full files=1");\nconsole.log("  gate: echo ok");\n');
  const r = work(w, ["check"]);
  assert.equal(r.status, 0, r.stderr);
  assert.match(r.stdout, /DIFF-RISK tier=full files=1/);
  assert.match(r.stdout, /gate: echo ok/);
  assert.ok(r.stdout.includes(`report:   ${path.join(w.home, "lane-ios-sync-fix.md")}`), r.stdout);
});

test("check falls back to origin/dev/build when the local ref is absent", (t) => {
  const w = makeWorld(t);
  const base = git(["rev-parse", "dev/build"], w.repo, w.home).stdout.trim();
  git(["checkout", "-q", "-b", "feat/ios-sync-fix"], w.repo, w.home);
  fs.writeFileSync(path.join(w.repo, "lane.txt"), "lane\n");
  git(["add", "lane.txt"], w.repo, w.home);
  git(["commit", "-q", "-m", "lane work"], w.repo, w.home);
  git(["update-ref", "refs/remotes/origin/dev/build", base], w.repo, w.home);
  git(["branch", "-D", "dev/build"], w.repo, w.home);
  const stub = path.join(w.repo, "scripts/verify/diff-risk.js");
  fs.mkdirSync(path.dirname(stub), { recursive: true });
  fs.writeFileSync(stub, 'console.log("DIFF-RISK tier=full files=1");\n');
  const r = work(w, ["check"]);
  assert.equal(r.status, 0, r.stderr);
  assert.match(r.stdout, /tier=full/);
});

test("check with no diff-risk in the checkout refuses, and the Fix names the merge", (t) => {
  const w = makeWorld(t);
  git(["checkout", "-q", "-b", "feat/ios-sync-fix"], w.repo, w.home);
  fs.writeFileSync(path.join(w.repo, "lane.txt"), "lane\n");
  git(["add", "lane.txt"], w.repo, w.home);
  git(["commit", "-q", "-m", "lane work"], w.repo, w.home);
  const r = work(w, ["check"]);
  assert.equal(r.status, 2);
  assert.match(r.stderr, /merge dev\/build/);
});

test("check passes --base through to diff-risk, and a failing diff-risk fails check", (t) => {
  const w = makeWorld(t);
  git(["checkout", "-q", "-b", "feat/ios-sync-fix"], w.repo, w.home);
  fs.writeFileSync(path.join(w.repo, "lane.txt"), "lane\n");
  git(["add", "lane.txt"], w.repo, w.home);
  git(["commit", "-q", "-m", "lane work"], w.repo, w.home);
  const stub = path.join(w.repo, "scripts/verify/diff-risk.js");
  fs.mkdirSync(path.dirname(stub), { recursive: true });
  fs.writeFileSync(stub, 'console.log("RANGE " + process.argv.slice(2).join(" "));\n');
  const passed = work(w, ["check", "--base", "dev/build"]);
  assert.equal(passed.status, 0, passed.stderr);
  assert.match(passed.stdout, /RANGE --range dev\/build\.\.HEAD/);
  fs.writeFileSync(stub, "process.exit(7);\n");
  assert.equal(work(w, ["check"]).status, 7);
});

test("an area that check would refuse is refused from the registry", (t) => {
  const w = makeWorld(t);
  const dir = path.join(w.base, "copied");
  fs.mkdirSync(path.join(dir, "scripts/dev"), { recursive: true });
  fs.copyFileSync(WORK, path.join(dir, "scripts/dev/work.sh"));
  fs.writeFileSync(path.join(dir, "scripts/dev/work-areas.txt"), "# areas\nios\nmy_area\nmy--area\nmy-area-\n");
  for (const area of ["my_area", "my--area", "my-area-"]) {
    const r = run("bash", [path.join(dir, "scripts/dev/work.sh"), "start", area, "x"], { cwd: w.repo, env: envFor(w.home, { PARENTODO_WORKTREE_ROOT: w.wt }) });
    assert.equal(r.status, 2, `${area} was accepted`);
    assert.match(r.stderr, /work-areas\.txt/);
  }
});

test("check on a branch with no commits says so and exits 0", (t) => {
  const w = makeWorld(t);
  git(["checkout", "-q", "-b", "feat/ios-sync-fix"], w.repo, w.home);
  const r = work(w, ["check"]);
  assert.equal(r.status, 0, r.stderr);
  assert.match(r.stdout, /no commits on feat\/ios-sync-fix since dev\/build; nothing to check/);
  assert.ok(r.stdout.includes(`report:   ${path.join(w.home, "lane-ios-sync-fix.md")}`), r.stdout);
});

test("check on a detached HEAD is refused", (t) => {
  const w = makeWorld(t);
  git(["checkout", "-q", "--detach"], w.repo, w.home);
  const r = work(w, ["check"]);
  assert.equal(r.status, 2);
});

test("check grades any well-formed lane branch and refuses one outside the rule", (t) => {
  const w = makeWorld(t);
  git(["checkout", "-q", "-b", "feat/nope"], w.repo, w.home);
  const outside = work(w, ["check"]);
  assert.equal(outside.status, 2);
  assert.match(outside.stderr, /is not <type>\/<area>-<what>/);
  assert.match(outside.stderr, /scripts\/dev\/work-areas\.txt/);
  git(["checkout", "-q", "-b", "feat/guide-x"], w.repo, w.home);
  fs.writeFileSync(path.join(w.repo, "lane.txt"), "lane\n");
  git(["add", "lane.txt"], w.repo, w.home);
  git(["commit", "-q", "-m", "lane work"], w.repo, w.home);
  const stub = path.join(w.repo, "scripts/verify/diff-risk.js");
  fs.mkdirSync(path.dirname(stub), { recursive: true });
  fs.writeFileSync(stub, 'console.log("DIFF-RISK tier=docs files=1");\n');
  const unregistered = work(w, ["check"]);
  assert.equal(unregistered.status, 0, unregistered.stderr);
  assert.match(unregistered.stdout, /tier=docs/);
});

test("the root shim prints usage and both entry points are executable", (t) => {
  const w = makeWorld(t);
  const r = run("bash", [SHIM, "--help"], { cwd: w.repo, env: envFor(w.home, { PARENTODO_WORKTREE_ROOT: w.wt }) });
  assert.equal(r.status, 0, r.stderr);
  assert.match(r.stdout, /usage: scripts\/work\.sh start/);
  for (const file of [WORK, SHIM]) assert.ok(fs.statSync(file).mode & 0o111, `${file} is not executable`);
});
