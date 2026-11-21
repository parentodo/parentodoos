const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const test = require("node:test");

const scriptsRoot = path.join(__dirname, "..");
const ZERO = "0".repeat(40);

// The real hooks and receipt scripts beside a stub run-checks.sh that records its mode: these tests are about what
// each hook decides, and the checks have tests of their own.
function hookTree(t) {
  const tree = fs.mkdtempSync(path.join(os.tmpdir(), "parentodo-hooks-"));
  t.after(() => fs.rmSync(tree, { recursive: true, force: true }));
  fs.cpSync(path.join(scriptsRoot, "build", "git-hooks"), path.join(tree, "scripts/build/git-hooks"), { recursive: true });
  fs.mkdirSync(path.join(tree, "scripts/review/lib"), { recursive: true });
  for (const file of ["review-receipt.sh", "check-review-receipts.sh", "lib/self-eligible.sh", "lib/covering-candidates.sh", "lib/report-rules.sh", "lib/direct-exempt.sh"]) {
    fs.copyFileSync(path.join(scriptsRoot, "review", file), path.join(tree, "scripts/review", file));
  }
  fs.mkdirSync(path.join(tree, "scripts/verify"), { recursive: true });
  fs.copyFileSync(path.join(scriptsRoot, "verify/check-split-equivalence.js"), path.join(tree, "scripts/verify/check-split-equivalence.js"));
  const ran = path.join(tree, "ran.txt");
  fs.writeFileSync(path.join(tree, "scripts/verify/run-checks.sh"), `#!/usr/bin/env bash\necho "$1" >> "${ran}"\n`, { mode: 0o755 });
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

function repoWithRemote(t) {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "parentodo-hooks-repo-"));
  t.after(() => fs.rmSync(dir, { recursive: true, force: true }));
  const repo = path.join(dir, "clone");
  const remote = path.join(dir, "origin.git");
  const git = (...args) => spawnSync("git", args, { cwd: repo, encoding: "utf8", env });
  const ok = (...args) => {
    const result = git(...args);
    assert.equal(result.status, 0, `git ${args.join(" ")}: ${result.stderr}`);
    return result.stdout.trim();
  };
  spawnSync("git", ["init", "-q", "--bare", remote], { encoding: "utf8", env });
  spawnSync("git", ["init", "-q", "-b", "dev/build", repo], { encoding: "utf8", env });
  const commit = (file, content, message) => {
    fs.mkdirSync(path.dirname(path.join(repo, file)), { recursive: true });
    fs.writeFileSync(path.join(repo, file), content);
    ok("add", "-A");
    ok("commit", "-q", "-m", message);
    return ok("rev-parse", "HEAD");
  };
  commit("README.md", "seed\n", "chore: seed");
  ok("remote", "add", "origin", remote);
  ok("push", "-q", "origin", "dev/build");
  return { repo, git, ok, commit };
}

const output = (result) => `${result.stdout}${result.stderr}`;

// --- commit-msg ---
function commitMsg(t, subject, prepare = () => {}) {
  const { hooks } = hookTree(t);
  const { repo, git } = repoWithRemote(t);
  prepare({ repo, git });
  const file = path.join(repo, ".git", "COMMIT_EDITMSG");
  fs.writeFileSync(file, `${subject}\n\nbody\n`);
  return spawnSync("bash", [path.join(hooks, "commit-msg"), file], { cwd: repo, encoding: "utf8", env });
}

// Real subjects from dev/build that the dead .githooks/commit-msg never saw: 74ebc9a7 and f83bdd19.
for (const subject of ["Fix guide creation and manual TestFlight deployment", "Test that verify-onboarding keeps its simulator booted on exit (red)"]) {
  test(`commit-msg refuses "${subject}" and shows the form to use`, (t) => {
    const result = commitMsg(t, subject);
    assert.equal(result.status, 1);
    assert.match(result.stderr, /COMMIT-MSG: the first line ".*" is not in the form type\(scope\): description at .*COMMIT_EDITMSG:1\.\nFix: commit again with a first line like/);
  });
}

for (const subject of ["fix(ios): keep the Todo row in place", "docs: update service overview", "build(lib): decide whether the unit pass may skip the render suites", 'Revert "fix(ios): keep the Todo row in place"', "Merge branch 'lane' into dev/build"]) {
  test(`commit-msg accepts "${subject}"`, (t) => {
    const result = commitMsg(t, subject);
    assert.equal(result.status, 0, result.stderr);
  });
}

test("commit-msg leaves the message of a merge in progress alone, whatever its first line", (t) => {
  const result = commitMsg(t, "merge lane", ({ repo, git }) => {
    git("checkout", "-q", "-b", "lane");
    fs.writeFileSync(path.join(repo, "a.txt"), "a\n");
    git("add", "-A");
    git("commit", "-q", "-m", "docs: a");
    git("checkout", "-q", "dev/build");
    git("merge", "-q", "--no-ff", "--no-commit", "lane");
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

test("pre-push lets a lane branch go to its own remote branch and runs the checks on the whole tree", (t) => {
  const { result, ranModes } = push(t, ({ ok, commit }) => {
    ok("checkout", "-q", "-b", "lane");
    commit("functions/src/a.js", "module.exports = 1;\n", "feat(functions): a");
    return ["lane"];
  });
  assert.equal(result.status, 0, output(result));
  assert.deepEqual(ranModes(), ["--all"]);
});

test("pre-push lets direct docs commits reach dev/build: they need no receipt", (t) => {
  const { result, ranModes } = push(t, ({ commit }) => {
    commit("docs/note.md", "note\n", "docs: note");
    return ["dev/build"];
  });
  assert.equal(result.status, 0, output(result));
  assert.deepEqual(ranModes(), ["--all"]);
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

// --- pre-commit ---
test("pre-commit runs the staged checks for a lane commit in a worktree", (t) => {
  const tree = hookTree(t);
  const { repo, ok } = repoWithRemote(t);
  const wt = path.join(path.dirname(repo), "wt");
  ok("worktree", "add", "-q", "-b", "lane", wt);
  ok("config", "core.hooksPath", tree.hooks);
  fs.mkdirSync(path.join(wt, "functions/src"), { recursive: true });
  fs.writeFileSync(path.join(wt, "functions/src/a.js"), "module.exports = 1;\n");
  const inWt = (...args) => spawnSync("git", args, { cwd: wt, encoding: "utf8", env });
  inWt("add", "-A");
  const committed = inWt("commit", "-q", "-m", "feat(functions): a");
  assert.equal(committed.status, 0, output(committed));
  assert.deepEqual(tree.ranModes(), ["--staged"]);
  const refused = inWt("commit", "-q", "--allow-empty", "-m", "Added a thing");
  assert.notEqual(refused.status, 0);
  assert.match(output(refused), /COMMIT-MSG/);
});
