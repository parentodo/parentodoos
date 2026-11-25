const assert = require("node:assert/strict");
const crypto = require("node:crypto");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const test = require("node:test");

const scriptsRoot = path.join(__dirname, "..");
const ZERO = "0".repeat(40);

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
function linkHooks(dir) {
  for (const hook of fs.readdirSync(path.join(scriptsRoot, "build", "git-hooks"))) linkScript(path.join(dir, hook), path.join("build", "git-hooks", hook));
}

// The real hooks and receipt scripts beside a stub run-checks.sh that records its arguments: these tests are about
// what each hook decides. armedRepo below runs the real runner.
function hookTree(t) {
  const tree = fs.mkdtempSync(path.join(os.tmpdir(), "parentodo-hooks-"));
  t.after(() => fs.rmSync(tree, { recursive: true, force: true }));
  linkHooks(path.join(tree, "scripts/build/git-hooks"));
  fs.mkdirSync(path.join(tree, "scripts/review/lib"), { recursive: true });
  for (const file of ["review-receipt.sh", "check-review-receipts.sh", "lib/self-eligible.sh", "lib/covering-candidates.sh", "lib/report-rules.sh", "lib/direct-exempt.sh"]) {
    fs.copyFileSync(path.join(scriptsRoot, "review", file), path.join(tree, "scripts/review", file));
  }
  fs.mkdirSync(path.join(tree, "scripts/verify"), { recursive: true });
  fs.copyFileSync(path.join(scriptsRoot, "verify/check-split-equivalence.js"), path.join(tree, "scripts/verify/check-split-equivalence.js"));
  // $0 is the link in this tree, so every tree's stub has the same body and writes its own ran.txt.
  linkBody(path.join(tree, "scripts/verify/run-checks.sh"), '#!/usr/bin/env bash\necho "$*" >> "$(dirname "$0")/../../ran.txt"\n');
  const ran = path.join(tree, "ran.txt");
  return { hooks: path.join(tree, "scripts/build/git-hooks"), ranModes: () => (fs.existsSync(ran) ? fs.readFileSync(ran, "utf8").trim().split("\n") : []) };
}

const env = {
  ...process.env,
  GIT_CONFIG_GLOBAL: "/dev/null",
  GIT_CONFIG_NOSYSTEM: "1",
  GIT_AUTHOR_NAME: "Hook Test",
  GIT_AUTHOR_EMAIL: "hook@example.test",
  GIT_COMMITTER_NAME: "Hook Test",
  GIT_COMMITTER_EMAIL: "hook@example.test",
};

function gitIn(repo) {
  const git = (...args) => spawnSync("git", args, { cwd: repo, encoding: "utf8", env });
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
  return { git, ok, commit };
}

// Each fixture is built once per run and copied for every test, which then gets a fresh clone, remote and worktree of
// its own: building one took about 15 git commands (two inits, commits, pushes, a worktree add), most of the file's
// time. The copy differs only in its folder, so the absolute paths git wrote (the remote URL, the worktree links) are
// moved to it. A folder of this run's own, so parallel runs never share one.
const originals = fs.realpathSync(fs.mkdtempSync(path.join(os.tmpdir(), "parentodo-hooks-originals-")));
process.on("exit", () => fs.rmSync(originals, { recursive: true, force: true }));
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
  return dir;
}

// A clone of dev/build with one pushed commit, in dir/clone, and its bare remote in dir/origin.git.
function buildRepoWithRemote(dir) {
  const repo = path.join(dir, "clone");
  const remote = path.join(dir, "origin.git");
  spawnSync("git", ["init", "-q", "--bare", remote], { encoding: "utf8", env });
  spawnSync("git", ["init", "-q", "-b", "dev/build", repo], { encoding: "utf8", env });
  const { ok, commit } = gitIn(repo);
  commit("README.md", "seed\n", "chore: seed");
  ok("remote", "add", "origin", remote);
  ok("push", "-q", "origin", "dev/build");
}

function repoWithRemote(t) {
  const repo = path.join(freshCopy(t, "remote", buildRepoWithRemote), "clone");
  return { repo, ...gitIn(repo) };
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
  for (const file of ["review/review-receipt.sh", "review/check-review-receipts.sh", "review/lib/self-eligible.sh", "review/lib/covering-candidates.sh", "review/lib/report-rules.sh", "review/lib/direct-exempt.sh",
    "verify/check-split-equivalence.js", "verify/checks.d/README"]) copy(file);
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
  ok("push", "-q", "origin", "dev/build");
  ok("config", "core.hooksPath", "scripts/build/git-hooks");
  ok("worktree", "add", "-q", "-b", "lane", path.join(dir, "wt"));
}

function armedRepo(t) {
  const dir = freshCopy(t, "armed", buildArmedRepo);
  const repo = path.join(dir, "clone");
  const wt = path.join(dir, "wt");
  const inWt = (...args) => spawnSync("git", args, { cwd: wt, encoding: "utf8", env });
  return { repo, ...gitIn(repo), wt, inWt };
}

// --- commit-msg ---
function commitMsg(t, subject, prepare = () => {}) {
  const { repo, git, ok } = armedRepo(t);
  ok("config", "--unset", "core.hooksPath");
  prepare({ repo, git });
  fs.writeFileSync(path.join(repo, ".git", "COMMIT_EDITMSG"), `${subject}\n\nbody\n`);
  return spawnSync("bash", ["scripts/build/git-hooks/commit-msg", ".git/COMMIT_EDITMSG"], { cwd: repo, encoding: "utf8", env });
}

// Real subjects from dev/build that the dead .githooks/commit-msg never saw: 74ebc9a7 and f83bdd19.
// "Merge branch ..." typed by hand on a plain commit: the hook skips real merges before this check runs, so the subject
// only ever reaches the check on a commit that is not a merge.
for (const subject of ["Fix guide creation and manual TestFlight deployment", "Test that verify-onboarding keeps its simulator booted on exit (red)", "fixup! Added a thing", "Merge branch 'lane' into dev/build"]) {
  test(`commit-msg refuses "${subject}" and shows the form to use`, (t) => {
    const result = commitMsg(t, subject);
    assert.equal(result.status, 1);
    assert.match(result.stderr, /COMMIT-MSG: the first line ".*" is not in the form type\(scope\): description at COMMIT_EDITMSG:1\. Fix: commit again with a first line like/);
  });
}

for (const subject of ["fix(ios): keep the Todo row in place", "docs: update service overview", "build(lib): decide whether the unit pass may skip the render suites", 'Revert "fix(ios): keep the Todo row in place"',
  // git commit --fixup and --squash write these; the first review of the hook found them refused.
  "fixup! fix(ios): keep the Todo row in place", "squash! docs: update service overview"]) {
  test(`commit-msg accepts "${subject}"`, (t) => {
    const result = commitMsg(t, subject);
    assert.equal(result.status, 0, result.stderr);
  });
}

test("commit-msg names the scope rule when the scope has an uppercase letter or a slash", (t) => {
  for (const subject of ["fix(iOS): keep the Todo row in place", "fix(dev/build): move the pin"]) {
    const result = commitMsg(t, subject);
    assert.equal(result.status, 1, subject);
    assert.match(result.stderr, /when present it holds only lowercase letters, digits and dashes, like \(ios\) or \(fn-fp\)/);
  }
});

test("git merge with its own Merge subject passes the armed commit-msg hook", (t) => {
  const { wt, inWt } = armedRepo(t);
  assert.equal(inWt("checkout", "-q", "-b", "topic").status, 0);
  fs.writeFileSync(path.join(wt, "data/b.txt"), "clean\n");
  inWt("add", "-A");
  const topic = inWt("commit", "-q", "-m", "docs: b");
  assert.equal(topic.status, 0, output(topic));
  inWt("checkout", "-q", "lane");
  // Only commit-msg is under test: without pre-merge-commit the receipt gate stays out of this merge.
  fs.rmSync(path.join(wt, "scripts/build/git-hooks/pre-merge-commit"));
  const merged = inWt("merge", "--no-ff", "--no-edit", "topic");
  assert.equal(merged.status, 0, output(merged));
  assert.match(inWt("log", "-1", "--format=%s").stdout, /^Merge branch 'topic' into lane/);
});

test("commit-msg leaves the message of a merge in progress alone, whatever its first line", (t) => {
  const result = commitMsg(t, "merge lane", ({ repo, git }) => {
    git("checkout", "-q", "-b", "topic");
    fs.writeFileSync(path.join(repo, "a.txt"), "a\n");
    git("add", "-A");
    git("commit", "-q", "-m", "docs: a");
    git("checkout", "-q", "dev/build");
    git("merge", "-q", "--no-ff", "--no-commit", "topic");
  });
  assert.equal(result.status, 0, result.stderr);
});

// --- pre-push ---
function push(t, setup) {
  const tree = hookTree(t);
  const fixture = repoWithRemote(t);
  const args = setup(fixture);
  fixture.ok("config", "core.hooksPath", tree.hooks);
  const result = fixture.git("push", "origin", ...args);
  return { result, ranModes: tree.ranModes, ...fixture };
}

// A fast-forward merge makes no merge commit, so pre-merge-commit never ran for it: on 2026-11-12 four lanes
// reached dev/build unreviewed that way and all four were blocked in review afterwards (audit W1-3).
test("pre-push refuses dev/build when a lane was fast-forwarded onto it without a receipt", (t) => {
  const { result, git } = push(t, ({ ok, commit }) => {
    ok("checkout", "-q", "-b", "lane");
    commit("functions/src/a.js", "module.exports = 1;\n", "feat(functions): a");
    ok("checkout", "-q", "dev/build");
    ok("merge", "-q", "--ff-only", "lane");
    return ["dev/build"];
  });
  assert.notEqual(result.status, 0);
  assert.match(output(result), /feat\(functions\): a/);
  assert.match(output(result), /PUSH-RECEIPT: .* go to dev\/build without an APPROVE review receipt.*\nFix: push your own branch .* gh pr create --base dev\/build/);
  assert.match(output(result), /PARENTODO_REVIEW_RECEIPTS_DIR/);
  assert.equal(git("rev-parse", "origin/dev/build").stdout.trim(), git("rev-parse", "dev/build~1").stdout.trim(), "the remote did not move");
});

test("pre-push refuses a lane branch pushed straight onto the remote dev/build", (t) => {
  const { result } = push(t, ({ ok, commit }) => {
    ok("checkout", "-q", "-b", "lane");
    commit("functions/src/a.js", "module.exports = 1;\n", "feat(functions): a");
    return ["lane:dev/build"];
  });
  assert.notEqual(result.status, 0);
  assert.match(output(result), /PUSH-RECEIPT/);
});

// A lane push ran every check with --all, the functions suite among them, whatever it changed (owner order of 2026-11-25).
test("pre-push checks a lane branch once, as the range since its base, however many commits it pushes, and since dev/build when the push moves it back", (t) => {
  const { result, ranModes, ok, commit, git } = push(t, ({ ok, commit }) => {
    ok("checkout", "-q", "-b", "lane");
    for (const name of ["a", "b", "c"]) commit(`functions/src/${name}.js`, "module.exports = 1;\n", `feat(functions): ${name}`);
    ok("checkout", "-q", "--orphan", "solo"), ok("rm", "-rqf", ".");
    commit("docs/b.md", "b\n", "docs: b");
    ok("checkout", "-q", "lane");
    return ["lane"];
  });
  assert.equal(result.status, 0, output(result));
  assert.deepEqual(ranModes(), [`--range ${ok("rev-parse", "dev/build")} ${ok("rev-parse", "lane")}`]);
  assert.match(output(result), /pre-push: checking refs\/heads\/lane at [0-9a-f]{12}, the commit you push .*, once for the range since [0-9a-f]{12}: 3 changed files/);
  const second = commit("docs/a.md", "a\n", "docs: a");
  ok("push", "-q", "origin", "lane");
  assert.match(output(git("push", "origin", "solo")), /every check on the whole tree, because it shares no history with origin\/dev\/build/);
  ok("push", "-q", "-f", "origin", "lane~1:refs/heads/lane");
  assert.deepEqual(ranModes().filter((mode) => /^--(range|commit) /.test(mode)).slice(1), [`--range ${ok("rev-parse", "lane~1")} ${second}`, `--commit ${ok("rev-parse", "solo")}`, `--range ${ok("rev-parse", "dev/build")} ${ok("rev-parse", "lane~1")}`]);
});

test("pre-push lets direct docs commits reach dev/build: they need no receipt", (t) => {
  const { result, ranModes, ok } = push(t, ({ commit }) => {
    commit("docs/note.md", "note\n", "docs: note");
    return ["dev/build"];
  });
  assert.equal(result.status, 0, output(result));
  assert.deepEqual(ranModes(), [`--commit ${ok("rev-parse", "dev/build")}`]);
});

test("pre-push refuses to delete dev/build and to rewrite its history", (t) => {
  const deleted = push(t, () => ["--delete", "dev/build"]);
  assert.notEqual(deleted.result.status, 0);
  assert.match(output(deleted.result), /PUSH-PROTECTED: this push deletes dev\/build/);

  const rewritten = push(t, ({ ok, commit }) => {
    commit("docs/one.md", "one\n", "docs: one");
    ok("push", "-q", "origin", "dev/build");
    ok("reset", "-q", "--hard", "HEAD~1");
    commit("docs/two.md", "two\n", "docs: two");
    return ["--force", "dev/build"];
  });
  assert.notEqual(rewritten.result.status, 0);
  assert.match(output(rewritten.result), /PUSH-PROTECTED: this push rewrites the history of dev\/build.*\nFix: git fetch origin && git merge origin\/dev\/build/);
});

test("pre-push lets a lane delete its own remote branch without running the checks", (t) => {
  const { result, ranModes } = push(t, ({ ok }) => {
    ok("checkout", "-q", "-b", "lane");
    ok("push", "-q", "origin", "lane");
    return ["--delete", "lane"];
  });
  assert.equal(result.status, 0, output(result));
  assert.deepEqual(ranModes(), []);
});

test("pre-push reads the remote ref from stdin, so main and prod/build are gated like dev/build", (t) => {
  const { hooks } = hookTree(t);
  const { repo, ok, commit } = repoWithRemote(t);
  const base = ok("rev-parse", "HEAD");
  const head = commit("functions/src/a.js", "module.exports = 1;\n", "feat(functions): a");
  for (const branch of ["main", "prod/build"]) {
    const result = spawnSync("bash", [path.join(hooks, "pre-push"), "origin", "unused-url"], {
      cwd: repo, encoding: "utf8", env, input: `refs/heads/lane ${head} refs/heads/${branch} ${base}\n`,
    });
    assert.equal(result.status, 1, output(result));
    assert.match(output(result), new RegExp(`PUSH-RECEIPT: .* go to ${branch} without`));
  }
  const unknown = spawnSync("bash", [path.join(hooks, "pre-push"), "origin", "unused-url"], {
    cwd: repo, encoding: "utf8", env, input: `refs/heads/lane ${head} refs/heads/main ${ZERO}\n`,
  });
  assert.equal(unknown.status, 1);
  assert.match(output(unknown), /PUSH-RECEIPT|PUSH-PROTECTED/);
});

// origin/prod/build is an ancestor of origin/dev/build and its own first-parent history has no receipts (measured
// 2026-11-21: check-review-receipts.sh on its last five landings refuses all five), so a release push carries
// commits that dev/build already took through this gate.
test("pre-push lets main and prod/build take a commit that is already on the remote dev/build", (t) => {
  const { hooks } = hookTree(t);
  const { repo, ok, commit } = repoWithRemote(t);
  const base = ok("rev-parse", "HEAD");
  const head = commit("docs/note.md", "note\n", "docs: note");
  ok("push", "-q", "origin", "dev/build");
  ok("-c", "core.hooksPath=/dev/null", "commit", "-q", "--allow-empty", "-m", "chore: local only");
  for (const branch of ["main", "prod/build"]) {
    const published = spawnSync("bash", [path.join(hooks, "pre-push"), "origin", "unused-url"], {
      cwd: repo, encoding: "utf8", env, input: `refs/heads/dev/build ${head} refs/heads/${branch} ${base}\n`,
    });
    assert.equal(published.status, 0, output(published));
  }
});

// --- post-merge ---
test("post-merge names an unreceipted fast-forward on dev/build and the command that undoes it", (t) => {
  const { hooks } = hookTree(t);
  const { git, ok, commit } = repoWithRemote(t);
  const before = ok("rev-parse", "HEAD");
  ok("checkout", "-q", "-b", "lane");
  commit("functions/src/a.js", "module.exports = 1;\n", "feat(functions): a");
  ok("checkout", "-q", "dev/build");
  ok("config", "core.hooksPath", hooks);
  const merged = git("merge", "--ff-only", "lane");
  assert.match(output(merged), /LANDING-RECEIPT: .* without an APPROVE review receipt/);
  assert.ok(output(merged).includes(`Fix: undo it now with: git reset --keep ${before}`), output(merged));
});

test("post-merge is quiet for a docs-only fast-forward and on a lane branch", (t) => {
  const { hooks } = hookTree(t);
  const { git, ok, commit } = repoWithRemote(t);
  ok("checkout", "-q", "-b", "lane");
  commit("docs/a.md", "a\n", "docs: a");
  ok("checkout", "-q", "dev/build");
  ok("config", "core.hooksPath", hooks);
  assert.doesNotMatch(output(git("merge", "--ff-only", "lane")), /LANDING-RECEIPT/);
  ok("checkout", "-q", "-b", "other");
  ok("-c", "core.hooksPath=/dev/null", "checkout", "-q", "-b", "code", "dev/build");
  commit("docs/b.md", "b\n", "docs: b");
  ok("checkout", "-q", "other");
  assert.doesNotMatch(output(git("merge", "--ff-only", "code")), /LANDING-RECEIPT/);
});

// --- the hooks with the real runner ---
test("pre-commit runs the staged checks for a lane commit in a worktree", (t) => {
  const { wt, inWt } = armedRepo(t);
  fs.mkdirSync(path.join(wt, "functions/src"), { recursive: true });
  fs.writeFileSync(path.join(wt, "functions/src/a.js"), "module.exports = 1;\n");
  inWt("add", "-A");
  const committed = inWt("commit", "-m", "feat(functions): a");
  assert.equal(committed.status, 0, output(committed));
  assert.match(output(committed), /run-checks: 2 checks passed \(--staged on the staged content\)/);
  assert.match(output(committed), /run-checks: 1 checks passed \(--commit-msg on the staged content\)/);
  const refused = inWt("commit", "-q", "--allow-empty", "-m", "Added a thing");
  assert.notEqual(refused.status, 0);
  assert.match(output(refused), /COMMIT-MSG/);
});

// Review probe A-commit (2026-11-21, head 353ccee8): a real "git commit" of a bad staged file over a clean working
// copy printed "8 checks passed" and went in, and the push of that commit passed too (probe D3).
test("git commit refuses forbidden text that is staged over a clean file on disk, and leaves the index and the file alone", (t) => {
  const { wt, inWt } = armedRepo(t);
  const head = inWt("rev-parse", "HEAD").stdout;
  fs.writeFileSync(path.join(wt, "data/a.txt"), "FORBIDDEN\n");
  inWt("add", "data/a.txt");
  fs.writeFileSync(path.join(wt, "data/a.txt"), "clean\n");
  const refused = inWt("commit", "-m", "feat: a");
  assert.notEqual(refused.status, 0, output(refused));
  assert.match(output(refused), /DEMO: forbidden text at data\/a\.txt:1\. Fix: remove it\./);
  assert.doesNotMatch(output(refused), /parentodo-checks\./);
  assert.equal(inWt("rev-parse", "HEAD").stdout, head);
  assert.equal(inWt("show", ":data/a.txt").stdout, "FORBIDDEN\n");
  assert.equal(fs.readFileSync(path.join(wt, "data/a.txt"), "utf8"), "clean\n");
  assert.equal(inWt("worktree", "list").stdout.trim().split("\n").length, 2, "no temporary worktree is left");
});

test("git commit takes clean staged content although the file on disk has forbidden text, and keeps that edit", (t) => {
  const { wt, inWt } = armedRepo(t);
  fs.writeFileSync(path.join(wt, "data/a.txt"), "clean, second version\n");
  inWt("add", "data/a.txt");
  fs.writeFileSync(path.join(wt, "data/a.txt"), "FORBIDDEN\n");
  const committed = inWt("commit", "-m", "feat: a");
  assert.equal(committed.status, 0, output(committed));
  assert.equal(inWt("show", "HEAD:data/a.txt").stdout, "clean, second version\n");
  assert.equal(inWt("status", "--porcelain").stdout, " M data/a.txt\n");
});

test("git commit -a and git commit <path> are checked on the content they are about to commit", (t) => {
  const { wt, inWt } = armedRepo(t);
  const head = inWt("rev-parse", "HEAD").stdout;
  fs.writeFileSync(path.join(wt, "data/a.txt"), "FORBIDDEN\n");
  for (const args of [["-a"], ["data/a.txt"]]) {
    const refused = inWt("commit", ...args, "-m", "feat: a");
    assert.notEqual(refused.status, 0, output(refused));
    assert.match(output(refused), /DEMO: forbidden text at data\/a\.txt:1/);
  }
  assert.equal(inWt("rev-parse", "HEAD").stdout, head);
});

test("git push checks the branch it pushes: a bad branch that is not checked out is refused, and an edit on disk does not block a clean branch", (t) => {
  const { wt, inWt, git } = armedRepo(t);
  inWt("checkout", "-q", "-b", "bad");
  fs.writeFileSync(path.join(wt, "data/a.txt"), "FORBIDDEN\n");
  assert.equal(inWt("-c", "core.hooksPath=/dev/null", "commit", "-q", "-am", "feat: bad").status, 0);
  inWt("checkout", "-q", "lane");
  const refused = inWt("push", "origin", "bad");
  assert.notEqual(refused.status, 0, output(refused));
  assert.match(output(refused), /pre-push: checking refs\/heads\/bad at [0-9a-f]{12}/);
  assert.match(output(refused), /DEMO: forbidden text at data\/a\.txt:1/);
  assert.notEqual(git("rev-parse", "--verify", "--quiet", "refs/remotes/origin/bad").status, 0, "the remote did not take the branch");

  fs.writeFileSync(path.join(wt, "data/a.txt"), "FORBIDDEN\n");
  const pushed = inWt("push", "origin", "lane");
  assert.equal(pushed.status, 0, output(pushed));
  assert.match(output(pushed), /run-checks: 2 checks passed \(--range on range [0-9a-f]{12}\.\.[0-9a-f]{12}\)/);
});

// The fixtures commit their hooks and checks as symlinks (see bodyFile), so this case keeps a regular executable on the
// path a real clone takes: its mode survives the commit, a checkout, and the snapshots run-checks.sh writes for
// pre-commit and pre-push, where the check runs from the file and refuses to run as a symlink.
test("a regular executable check keeps its mode through commit, checkout and the run-checks snapshot", (t) => {
  const { wt, inWt, ok } = armedRepo(t);
  const check = path.join(wt, "scripts/verify/checks.d/20-regular-file.sh");
  fs.writeFileSync(check, [
    "#!/usr/bin/env bash",
    '[ ! -L "$0" ] || { echo "MODE: $0 is a symlink"; exit 1; }',
    '[ -f "$0" ] && [ -x "$0" ] || { echo "MODE: $0 is not a regular executable"; exit 1; }',
    "",
  ].join("\n"), { mode: 0o755 });
  inWt("add", "scripts/verify/checks.d/20-regular-file.sh");
  const committed = inWt("commit", "-m", "chore: a regular check");
  assert.equal(committed.status, 0, output(committed));
  assert.match(output(committed), /run-checks: 3 checks passed \(--staged on the staged content\)/);
  assert.match(inWt("ls-files", "-s", "scripts/verify/checks.d/20-regular-file.sh").stdout, /^100755 /);

  const other = path.join(path.dirname(wt), "other");
  ok("worktree", "add", "-q", "--detach", other, "lane");
  const checkedOut = fs.lstatSync(path.join(other, "scripts/verify/checks.d/20-regular-file.sh"));
  assert.ok(checkedOut.isFile(), "the checkout is not a regular file");
  assert.equal(checkedOut.mode & 0o111, 0o111, "the checkout lost its executable bits");

  const pushed = inWt("push", "origin", "lane");
  assert.equal(pushed.status, 0, output(pushed));
  assert.match(output(pushed), /run-checks: 3 checks passed \(--range on range [0-9a-f]{12}\.\.[0-9a-f]{12}\)/);
});

test("each hook refuses with a fix when run-checks.sh is missing", (t) => {
  const { wt, inWt } = armedRepo(t);
  fs.rmSync(path.join(wt, "scripts/verify/run-checks.sh"));
  fs.writeFileSync(path.join(wt, "data/b.txt"), "clean\n");
  inWt("add", "data/b.txt");
  const commit = inWt("commit", "-m", "feat: b");
  assert.notEqual(commit.status, 0);
  assert.match(output(commit), /HOOKS: scripts\/verify\/run-checks\.sh is missing or not executable, so this commit cannot be checked.*Fix: git checkout dev\/build -- scripts\/verify\/run-checks\.sh/);
  const push = inWt("push", "origin", "lane");
  assert.notEqual(push.status, 0);
  assert.match(output(push), /HOOKS: .*so this push cannot be checked/);
  fs.writeFileSync(path.join(wt, "msg.txt"), "feat: b\n");
  const message = spawnSync("bash", ["scripts/build/git-hooks/commit-msg", "msg.txt"], { cwd: wt, encoding: "utf8", env });
  assert.equal(message.status, 1);
  assert.match(output(message), /HOOKS: .*so this commit message cannot be checked/);
});

// Review probe B6: with core.hooksPath unset a bad script and a bad message were committed with exit 0, and nothing
// armed a fresh clone before the first "make setup".
test("the Xcode build arms the git hooks: project.yml runs install-git-hooks.sh --ensure as its first build phase, on every build", () => {
  const yml = fs.readFileSync(path.join(scriptsRoot, "..", "parentodo-ios", "project.yml"), "utf8");
  const phases = yml.slice(yml.indexOf("    preBuildScripts:\n"));
  const first = phases.split(/\n      - name: /)[1];
  assert.match(first, /^"\[Hooks\] Arm git hooks"/);
  assert.match(first, /cd "\$\{SRCROOT\}\/\.\."\n\s+\/bin\/sh scripts\/build\/install-git-hooks\.sh --ensure\n/);
  // The key is read from the parsed YAML by the check itself (yq, else ruby): at 1156a385 it sat at the end of a
  // comment line and a text match passed it. Review hooks-r3 blocker 1: a direct yq call failed on a Mac with only ruby.
  const checkEnv = { ...env, PARENTODO_CHECK_ROOT: path.join(scriptsRoot, "..") };
  const check = spawnSync("bash", [path.join(scriptsRoot, "verify", "checks.d", "12-project-yml.sh"), "--all"], { encoding: "utf8", env: checkEnv });
  assert.equal(check.status, 0, output(check));
});

// Review N1 (hooks-focus-r2): a clone where nobody builds the app stayed unarmed. The SessionStart hook in
// .claude/settings.json arms it when an agent session starts; this runs that exact command in an unarmed clone.
test("the Claude Code SessionStart hook arms an unarmed clone, is silent on an armed one, and fails loud", (t) => {
  const settings = JSON.parse(fs.readFileSync(path.join(scriptsRoot, "..", ".claude", "settings.json"), "utf8"));
  const entry = settings.hooks.SessionStart.find((e) => e.hooks.some((h) => /install-git-hooks\.sh --ensure/.test(h.command)));
  assert.ok(entry, "no SessionStart hook runs install-git-hooks.sh --ensure");
  assert.ok(entry.matcher === undefined || /\bstartup\b/.test(entry.matcher) && /\bresume\b/.test(entry.matcher), entry.matcher);
  const command = entry.hooks.find((h) => /install-git-hooks/.test(h.command)).command;

  const { repo, git } = repoWithRemote(t);
  fs.cpSync(path.join(scriptsRoot, "build", "git-hooks"), path.join(repo, "scripts/build/git-hooks"), { recursive: true });
  for (const file of ["install-git-hooks.sh", "build/install-git-hooks.sh"]) fs.copyFileSync(path.join(scriptsRoot, file), path.join(repo, "scripts", file));
  git("config", "--unset", "core.hooksPath");
  // Claude Code runs hooks in the session's current directory, not the project root (hooks review r3 nit 3), so the
  // first run starts outside any checkout.
  const outside = fs.mkdtempSync(path.join(os.tmpdir(), "parentodo-no-git-"));
  t.after(() => fs.rmSync(outside, { recursive: true, force: true }));
  const hook = (cwd = repo) => spawnSync("sh", ["-c", command], { cwd, encoding: "utf8", env: { ...env, CLAUDE_PROJECT_DIR: repo } });

  const armed = hook(outside);
  assert.equal(armed.status, 0, output(armed));
  assert.equal(git("config", "core.hooksPath").stdout.trim(), "scripts/build/git-hooks");
  const again = hook();
  assert.equal(again.status, 0);
  assert.equal(output(again), "");

  git("config", "--unset", "core.hooksPath");
  fs.rmSync(path.join(repo, "scripts/build/git-hooks/pre-push"));
  const broken = hook();
  assert.equal(broken.status, 2, "exit 2 makes Claude Code show the error to the user");
  assert.match(broken.stderr, /\[HOOKS\]/);
});

// Review probe B6, second half: nothing armed a fresh clone. The Xcode build phase and the SessionStart hook call this.
test("install-git-hooks.sh --ensure arms the clone that holds it from any cwd, says nothing on an armed one, and passes as an exported copy", (t) => {
  const { repo, git } = repoWithRemote(t);
  fs.cpSync(path.join(scriptsRoot, "build", "git-hooks"), path.join(repo, "scripts/build/git-hooks"), { recursive: true });
  fs.copyFileSync(path.join(scriptsRoot, "build", "install-git-hooks.sh"), path.join(repo, "scripts/build/install-git-hooks.sh"));
  const ensure = (cwd) => spawnSync("sh", [path.join(repo, "scripts/build/install-git-hooks.sh"), "--ensure"], { cwd, encoding: "utf8", env });

  const outside = fs.mkdtempSync(path.join(os.tmpdir(), "parentodo-no-git-"));
  t.after(() => fs.rmSync(outside, { recursive: true, force: true }));
  git("config", "core.hooksPath", ".githooks");
  const armed = ensure(outside);
  assert.equal(armed.status, 0, output(armed));
  assert.match(armed.stdout, /note: \[HOOKS\] armed the git hooks of this clone \(core\.hooksPath=scripts\/build\/git-hooks\)\./);
  assert.equal(git("config", "core.hooksPath").stdout.trim(), "scripts/build/git-hooks");

  const again = ensure(repo);
  assert.equal(again.status, 0);
  assert.equal(output(again), "");

  assert.equal(output(ensure(path.join(repo, "scripts"))), "");

  fs.copyFileSync(path.join(scriptsRoot, "build", "install-git-hooks.sh"), path.join(outside, "install-git-hooks.sh"));
  const exported = spawnSync("sh", [path.join(outside, "install-git-hooks.sh"), "--ensure"], { cwd: outside, encoding: "utf8", env });
  assert.equal(exported.status, 0);
  assert.equal(output(exported), "");

  fs.rmSync(path.join(repo, "scripts/build/git-hooks/pre-push"));
  const broken = ensure(repo);
  assert.equal(broken.status, 1);
  assert.match(output(broken), /\[HOOKS\] scripts\/build\/git-hooks\/pre-push is missing or not executable|error: \[HOOKS\] the git hooks of this clone could not be armed/);
});
