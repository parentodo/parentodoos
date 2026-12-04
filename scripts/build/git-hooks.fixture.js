// Fixtures of the git hook tests: the real hooks beside a stub runner (hookTree), a clone with a bare remote
// (repoWithRemote), the same armed with the real runner (armedRepo), and a push through the hooks (push).
const assert = require("node:assert/strict");
const crypto = require("node:crypto");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const { putTool } = require("../verify/risk-tier.fixture.js");
const { setLockOfThisMac, anchorEntryPoint } = require("./lib/lock-fixture");

const scriptsRoot = path.join(__dirname, "..");
const ZERO = "0".repeat(40);
const LOCK_LIB = path.join(scriptsRoot, "build", "lib", "flock-unit.sh");
const PUSH_STD = path.join(scriptsRoot, "build", "push-std.sh");

// macOS checks every newly written executable the first time it runs and remembers the answer for that file: 0.3 to 4 s
// a file on the Intel imac under load, under 10 ms for a later run of the same file or of a symlink to it. Every test
// used to copy the hooks, the runner and the checks it executes (about 94 checked first runs, plus the copies run-checks.sh
// writes to its snapshot), so the file outran the preflight's 120 s per-file limit there. Each executed body is now one
// file named by its sha256 in a per-user folder kept across runs, and the fixtures hold symlinks to it, committed as
// symlinks, so the snapshot of a commit holds them too. The same scheme as scripts/setup.test.js.
let bodyDir;
function bodyFile(body) {
  if (!bodyDir) {
    bodyDir = path.join(os.tmpdir(), `parentodo-test-exec-bodies-${process.getuid()}`);
    fs.mkdirSync(bodyDir, { recursive: true, mode: 0o700 });
    const st = fs.lstatSync(bodyDir);
    // Another user's folder could hold other bodies under these names: use a folder of this run's own instead.
    if (!st.isDirectory() || st.uid !== process.getuid() || (st.mode & 0o022) !== 0) {
      bodyDir = fs.mkdtempSync(path.join(os.tmpdir(), "parentodo-hooks-bodies-"));
      const own = bodyDir;
      process.on("exit", () => fs.rmSync(own, { recursive: true, force: true }));
    }
    bodyDir = fs.realpathSync(bodyDir);
  }
  const file = path.join(bodyDir, crypto.createHash("sha256").update(body).digest("hex"));
  let same = false;
  try { same = fs.readFileSync(file, "utf8") === body && (fs.statSync(file).mode & 0o777) === 0o755; } catch {}
  if (!same) {
    // Write then rename, so a parallel run never executes a half-written file.
    const part = `${file}.${process.pid}.part`;
    fs.writeFileSync(part, body, { mode: 0o755 });
    fs.chmodSync(part, 0o755);
    fs.renameSync(part, file);
  }
  return file;
}
// An executable at dest whose body is body, shared with every other fixture that runs the same body.
function linkBody(dest, body) {
  fs.mkdirSync(path.dirname(dest), { recursive: true });
  fs.symlinkSync(bodyFile(body), dest);
}
const linkScript = (dest, file) => linkBody(dest, fs.readFileSync(path.join(scriptsRoot, file), "utf8"));
// The build/lib files linkHooks copies beside the hooks. fixture-copy-lists.test.js walks the `source` lines of the
// hooks and these files, so a new sourced lib joins this list.
const HOOK_LIB_FILES = ["clean-env.sh", "clean-env.allow", "check-inputs.sh", "flock-unit.sh", "gate-hold-check.sh"];
function linkHooks(dir) {
  for (const hook of fs.readdirSync(path.join(scriptsRoot, "build", "git-hooks"))) linkScript(path.join(dir, hook), path.join("build", "git-hooks", hook));
  fs.mkdirSync(path.join(dir, "..", "lib"), { recursive: true });
  for (const file of HOOK_LIB_FILES) fs.copyFileSync(path.join(scriptsRoot, "build", "lib", file), path.join(dir, "..", "lib", file));
  // The lock of this Mac and the entry points are the tree's own, never the real ones: a merge gate holds the real lock
  // and its row is an ancestor of this test.
  const root = path.join(dir, "..", "..", "..");
  setLockOfThisMac(path.join(dir, "..", "lib", "flock-unit.sh"), path.join(root, "this-mac.lock"));
  anchorEntryPoint(path.join(dir, "..", "lib", "gate-hold-check.sh"), root);
}

// Every file review-receipt.sh sources, so a new lib file needs no edit here.
const reviewLibFiles = () => fs.readdirSync(path.join(scriptsRoot, "review/lib")).map((file) => `lib/${file}`);

// The scripts buildArmedRepo copies from the tree. fixture-copy-lists.test.js walks the relative requires of these,
// so a module the gate or the receipt check loads at start must join this list.
const ARMED_FILES = ["review/review-receipt.sh", "review/check-review-receipts.sh", "review/legacy-receipts.txt", ...reviewLibFiles().map((file) => `review/${file}`),
  "verify/check-split-equivalence.js", "verify/risk-tier.js", "verify/merge-gate.js", "verify/diff-risk.js", "verify/lib/changed-paths.js", "verify/lib/run-check.sh", "verify/lib/gate-stamp.js", "verify/lib/impact-manifest.js", "verify/lib/flaky-quarantine.js", "verify/lib/landing-base.js", "verify/lib/tree-bytes.js", "verify/checks.d/README", "build/lib/hook-slots.sh"];

// The files hookTree copies from the tree. fixture-copy-lists.test.js walks the relative requires of these Node
// scripts, so a module check-split-equivalence.js loads must join this list too.
const HOOK_TREE_FILES = [
  ...["review-receipt.sh", "check-review-receipts.sh", "legacy-receipts.txt", ...reviewLibFiles()].map((file) => `review/${file}`),
  "verify/check-split-equivalence.js", "verify/risk-tier.js",
  ...["changed-paths.js", "gate-stamp.js", "tree-bytes.js", "landing-base.js"].map((file) => `verify/lib/${file}`),
  "build/lib/hook-slots.sh",
];

// The real hooks and receipt scripts beside a stub run-checks.sh that records its arguments: these tests are about
// what each hook decides. armedRepo below runs the real runner.
function hookTree(t) {
  const tree = fs.mkdtempSync(path.join(os.tmpdir(), "parentodo-hooks-"));
  t.after(() => fs.rmSync(tree, { recursive: true, force: true }));
  linkHooks(path.join(tree, "scripts/build/git-hooks"));
  for (const file of HOOK_TREE_FILES) {
    fs.mkdirSync(path.dirname(path.join(tree, "scripts", file)), { recursive: true });
    fs.copyFileSync(path.join(scriptsRoot, file), path.join(tree, "scripts", file));
  }
  fs.mkdirSync(path.join(tree, "functions/tools"), { recursive: true });
  fs.copyFileSync(path.join(scriptsRoot, "../functions/tools/js-tokens.js"), path.join(tree, "functions/tools/js-tokens.js"));
  // $0 is the link in this tree, so every tree's stub has the same body and writes its own ran.txt.
  linkBody(path.join(tree, "scripts/verify/run-checks.sh"), '#!/usr/bin/env bash\necho "$*" >> "$(dirname "$0")/../../ran.txt"\n');
  const ran = path.join(tree, "ran.txt");
  return { hooks: path.join(tree, "scripts/build/git-hooks"), ranModes: () => (fs.existsSync(ran) ? fs.readFileSync(ran, "utf8").trim().split("\n") : []) };
}

// git reads no config of the caller: HOME is an empty folder, and the caller's GIT_CONFIG_* go. push-std.sh refuses
// every GIT_CONFIG_* name, and git hands GIT_CONFIG_PARAMETERS to the hooks of a git -c push, so a test run there
// would inherit it.
const gitHome = fs.mkdtempSync(path.join(os.tmpdir(), "parentodo-hook-test-home-"));
process.on("exit", () => fs.rmSync(gitHome, { recursive: true, force: true }));
// The check slots of this test run, not the machine's: a real push that holds those must not make a fixture push wait.
const slotDir = fs.mkdtempSync(path.join(os.tmpdir(), "parentodo-hooks-slot-pool-"));
process.on("exit", () => fs.rmSync(slotDir, { recursive: true, force: true }));
const env = {
  ...Object.fromEntries(Object.entries(process.env).filter(([name]) => !name.startsWith("GIT_CONFIG"))),
  HOME: gitHome,
  XDG_CONFIG_HOME: gitHome,
  PARENTODO_HOOK_SLOT_DIR: slotDir,
  PARENTODO_LANDING: "1",
  PARENTODO_HOOK_SLOTS_LONG: "64",
  PARENTODO_HOOK_SLOTS_SHORT: "64",
  GIT_AUTHOR_NAME: "Hook Test",
  GIT_AUTHOR_EMAIL: "hook@example.test",
  GIT_COMMITTER_NAME: "Hook Test",
  GIT_COMMITTER_EMAIL: "hook@example.test",
};

const run = (cwd, program, argv) => spawnSync(program, argv, { cwd, encoding: "utf8", env });
function pushWithCloneConfig(cwd, setting, pushArgs) {
  const [key, ...value] = setting.split("=");
  const before = run(cwd, "git", ["config", "--local", "--get", key]);
  run(cwd, "git", ["config", "--local", key, value.join("=")]);
  const pushed = run(cwd, "bash", [PUSH_STD, ...pushArgs]);
  run(cwd, "git", before.status === 0 ? ["config", "--local", key, before.stdout.trim()] : ["config", "--local", "--unset", key]);
  return pushed;
}
// git, except that a push goes through push-std.sh, as every real push does: pre-push refuses a push that does not
// hold the dev/build lock. A fixture that is still being set up names no hooks folder, and push-std.sh refuses such a
// clone; its push runs no hook either way, so it is a plain git push.
function runGit(cwd, args) {
  if (args[0] === "push" && run(cwd, "git", ["config", "--local", "--get", "core.hooksPath"]).status !== 0) return run(cwd, "git", args);
  if (args[0] === "push") return run(cwd, "bash", [PUSH_STD, ...args.slice(1)]);
  if (args[0] === "-c" && args[2] === "push") return pushWithCloneConfig(cwd, args[1], args.slice(3));
  return run(cwd, "git", args);
}
// The pre-push hook run by hand with the given stdin, under the dev/build lock as git push runs it from push-std.sh.
// url: the push URL git hands the hook. Under the lock of a test it must be a folder of this Mac that is not the clone
// itself, so it is the bare remote of the fixture.
const prePushArgv = (hooks, url, remote = "fixture") =>
  ["bash", ["-c", '. "$0"; lock_take push "a pre-push run by hand" && exec bash "$1" "$2" "$3"', LOCK_LIB, path.join(hooks, "pre-push"), remote, url]];
const prePush = (hooks, cwd, input, url = path.join(cwd, "..", "origin.git"), runEnv = env, remote = "fixture") => {
  const [command, args] = prePushArgv(hooks, url, remote);
  return spawnSync(command, args, { cwd, encoding: "utf8", env: runEnv, input });
};

function gitIn(repo) {
  const git = (...args) => runGit(repo, args);
  const ok = (...args) => {
    const result = git(...args);
    assert.equal(result.status, 0, `git ${args.join(" ")}: ${result.stderr}`);
    return result.stdout.trim();
  };
  const commit = (file, content, message) => {
    fs.mkdirSync(path.dirname(path.join(repo, file)), { recursive: true });
    fs.writeFileSync(path.join(repo, file), content);
    ok("add", "-A");
    ok("commit", "-q", "-m", message);
    return ok("rev-parse", "HEAD");
  };
  // A setup commit that is not under test: the branch policy refuses a direct commit on dev/build, and only the
  // landing tool (PARENTODO_LANDING=1) makes one.
  const commitNoHooks = (file, content, message) => {
    fs.mkdirSync(path.dirname(path.join(repo, file)), { recursive: true });
    fs.writeFileSync(path.join(repo, file), content);
    ok("add", "-A");
    ok("-c", "core.hooksPath=/dev/null", "commit", "-q", "-m", message);
    return ok("rev-parse", "HEAD");
  };
  return { git, ok, commit, commitNoHooks };
}

// Each fixture is built once per run and copied for every test, which then gets a fresh clone, remote and worktree of
// its own: building one took about 15 git commands (two inits, commits, pushes, a worktree add), most of the file's
// time. The copy differs only in its folder, so the absolute paths git wrote (the remote URL, the worktree links) are
// moved to it. A folder of this run's own, so parallel runs never share one.
const originals = fs.realpathSync(fs.mkdtempSync(path.join(os.tmpdir(), "parentodo-hooks-originals-")));
process.on("exit", () => fs.rmSync(originals, { recursive: true, force: true }));
// A lock of this run's own: a merge gate holds the real one while it runs the script tests.
env.PARENTODO_DEV_LOCK_PATH = path.join(originals, "dev-build.lock");
function freshCopy(t, name, build) {
  const original = path.join(originals, name);
  if (!fs.existsSync(original)) {
    fs.mkdirSync(original);
    build(original);
  }
  const dir = fs.realpathSync(fs.mkdtempSync(path.join(os.tmpdir(), "parentodo-hooks-repo-")));
  t.after(() => fs.rmSync(dir, { recursive: true, force: true }));
  fs.cpSync(original, dir, { recursive: true, verbatimSymlinks: true });
  for (const file of ["clone/.git/config", "clone/.git/worktrees/wt/gitdir", "wt/.git"]) {
    const at = path.join(dir, file);
    if (fs.existsSync(at)) fs.writeFileSync(at, fs.readFileSync(at, "utf8").replaceAll(original, dir));
  }
  // The armed clone baked the lock of this Mac and the entry-point root of the originals into its scripts: this copy
  // names its own paths, or a gate it holds would be anchored outside itself.
  for (const root of [dir, path.join(dir, "clone")]) {
    const lib = path.join(root, "scripts/build/lib/flock-unit.sh");
    if (!fs.existsSync(lib)) continue;
    setLockOfThisMac(lib, path.join(root, "this-mac.lock"));
    anchorEntryPoint(path.join(root, "scripts/build/lib/gate-hold-check.sh"), root);
  }
  return dir;
}

// A clone of dev/build with one pushed commit, in dir/clone, and its bare remote in dir/origin.git. The remote is
// named fixture: pre-push lets a push to dev/build or main through only for the lead, and for a remote of this name
// under a lock of the test's own.
function buildRepoWithRemote(dir) {
  const repo = path.join(dir, "clone");
  const remote = path.join(dir, "origin.git");
  spawnSync("git", ["init", "-q", "--bare", remote], { encoding: "utf8", env });
  spawnSync("git", ["init", "-q", "-b", "dev/build", repo], { encoding: "utf8", env });
  const { ok, commit } = gitIn(repo);
  putTool(repo);
  commit("README.md", "seed\n", "chore: seed");
  ok("remote", "add", "fixture", remote);
  ok("push", "-q", "fixture", "dev/build");
}

function repoWithRemote(t) {
  const repo = path.join(freshCopy(t, "remote", buildRepoWithRemote), "clone");
  return { repo, ...gitIn(repo) };
}

// The line pre-push records after a passing run of rev: its tree.
function checkedLine(git, rev) {
  return git("rev-parse", "--verify", "--quiet", `${rev}^{tree}`).stdout.trim();
}
function markChecked(repo, git, rev) {
  fs.appendFileSync(path.join(repo, ".git/parentodo-checked-trees"), checkedLine(git, rev) + "\n");
}

const output = (result) => `${result.stdout}${result.stderr}`;

// A clone that holds the real hooks, the real runner, the real commit-subject check and one content check, armed the
// way install-git-hooks.sh arms it, plus a linked worktree on a lane branch. FORBIDDEN in data/ is the stand-in for
// any mistake a real check finds in a file.
function buildArmedRepo(dir) {
  buildRepoWithRemote(dir);
  const repo = path.join(dir, "clone");
  const { ok } = gitIn(repo);
  const copy = (file) => {
    fs.mkdirSync(path.dirname(path.join(repo, "scripts", file)), { recursive: true });
    fs.copyFileSync(path.join(scriptsRoot, file), path.join(repo, "scripts", file));
  };
  linkHooks(path.join(repo, "scripts/build/git-hooks"));
  for (const file of ARMED_FILES) copy(file);
  fs.mkdirSync(path.join(repo, "functions/tools"), { recursive: true });
  fs.copyFileSync(path.join(scriptsRoot, "../functions/tools/js-tokens.js"), path.join(repo, "functions/tools/js-tokens.js"));
  for (const file of ["verify/run-checks.sh", "verify/checks.d/80-commit-subject.sh"]) linkScript(path.join(repo, "scripts", file), file);
  linkBody(path.join(repo, "scripts/verify/checks.d/10-data.sh"), [
    "#!/usr/bin/env bash",
    "set -euo pipefail",
    'cd "$PARENTODO_CHECK_ROOT"',
    'hit="$(grep -rl FORBIDDEN data 2>/dev/null || true)"',
    '[ -z "$hit" ] || { echo "DEMO: forbidden text at $hit:1. Fix: remove it."; exit 1; }',
    "",
  ].join("\n"));
  fs.mkdirSync(path.join(repo, "data"));
  fs.writeFileSync(path.join(repo, "data/a.txt"), "clean\n");
  ok("add", "-A");
  ok("commit", "-q", "-m", "chore: scripts");
  ok("push", "-q", "fixture", "dev/build");
  ok("config", "core.hooksPath", "scripts/build/git-hooks");
  ok("worktree", "add", "-q", "-b", "fix/lane", path.join(dir, "wt"));
}

function armedRepo(t) {
  const dir = freshCopy(t, "armed", buildArmedRepo);
  const repo = path.join(dir, "clone");
  const wt = path.join(dir, "wt");
  const inWt = (...args) => runGit(wt, args);
  return { repo, ...gitIn(repo), wt, inWt };
}

function push(t, setup) {
  const tree = hookTree(t);
  const fixture = repoWithRemote(t);
  const args = setup(fixture);
  fixture.ok("config", "core.hooksPath", tree.hooks);
  const result = fixture.git("push", "fixture", ...args);
  return { result, ranModes: tree.ranModes, ...fixture };
}

module.exports = { scriptsRoot, ZERO, LOCK_LIB, PUSH_STD, ARMED_FILES, HOOK_TREE_FILES, HOOK_LIB_FILES, prePushArgv, prePush, bodyFile, linkBody, linkScript, linkHooks, hookTree, env, gitIn, freshCopy, buildRepoWithRemote, repoWithRemote, checkedLine, markChecked, output, buildArmedRepo, armedRepo, push };
