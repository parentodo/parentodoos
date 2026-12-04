const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const test = require("node:test");
const { recordSelf } = require("../review/review-receipt.fixture.js");
const { putTool } = require("../verify/risk-tier.fixture.js");

// The real hooks and the scripts they call, in a copy with a stub run-checks.sh. The real runner checks the repo that holds
// it, so running the hook from this checkout wrote a snapshot of the whole checkout (111 MB) for every allowed commit.
// On the Intel build Macs those writes stalled the disk during the joint preflight run, and a timed test in another file
// failed (review swiftrules-r4, should-fix 1). git-hooks.test.js runs the real runner on the staged content.
const hookTree = fs.mkdtempSync(path.join(os.tmpdir(), "parentodo-pre-commit-hook-"));
test.after(() => fs.rmSync(hookTree, { recursive: true, force: true }));
// The whole scripts tree (2 MB), so every script the hooks call is the real one; only the runner is a stub.
fs.cpSync(path.join(__dirname, ".."), path.join(hookTree, "scripts"), { recursive: true, filter: (src) => path.basename(src) !== "node_modules" });
// check-split-equivalence.js reads functions/tools/js-tokens.js, so the direct-exempt verdict on a test commit needs it.
fs.mkdirSync(path.join(hookTree, "functions/tools"), { recursive: true });
fs.copyFileSync(path.join(__dirname, "..", "..", "functions", "tools", "js-tokens.js"), path.join(hookTree, "functions", "tools", "js-tokens.js"));
const runnerLog = path.join(hookTree, "runner.log");
fs.writeFileSync(path.join(hookTree, "scripts/verify/run-checks.sh"), `#!/usr/bin/env bash\necho "$*" >> "${runnerLog}"\n`, { mode: 0o755 });
const hookPath = path.join(hookTree, "scripts/build/git-hooks/pre-commit");
const runnerCalls = () => (fs.existsSync(runnerLog) ? fs.readFileSync(runnerLog, "utf8").trim().split("\n").length : 0);

// A direct code commit on dev/build skips the receipt gate that pre-merge-commit enforces, and the uncovered commits
// then refuse every lane's `git merge dev/build` (measured 2026-11-14: seven coordinator commits, no receipt).
function makeRepo(t) {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), "parentodo-pre-commit-"));
  t.after(() => fs.rmSync(root, { recursive: true, force: true }));
  const git = (...args) => spawnSync("git", args, { cwd: root, encoding: "utf8" });
  git("init", "-q", "-b", "dev/build");
  git("config", "user.email", "test@example.com");
  git("config", "user.name", "Test");
  git("config", "commit.gpgsign", "false");
  fs.mkdirSync(path.join(root, "docs"), { recursive: true });
  fs.mkdirSync(path.join(root, "src"), { recursive: true });
  fs.writeFileSync(path.join(root, "README.md"), "seed\n");
  putTool(root);
  git("add", ".");
  git("commit", "-q", "-m", "seed");
  return { root, git };
}

const runHook = (cwd, runEnv = {}) => spawnSync("sh", ["-c", `"${hookPath}"`], { cwd, encoding: "utf8", env: { ...process.env, ...runEnv } });
const output = (result) => `${result.stdout}${result.stderr}`;

function commitWithHook(fixture, file, contents, runEnv = {}) {
  const full = path.join(fixture.root, file);
  fs.mkdirSync(path.dirname(full), { recursive: true });
  fs.writeFileSync(full, contents);
  fixture.git("add", file);
  return runHook(fixture.root, runEnv);
}

test("a code commit directly on dev/build is refused", (t) => {
  const fixture = makeRepo(t);
  const result = commitWithHook(fixture, "src/app.sh", "echo hi\n");
  assert.equal(result.status, 1);
  assert.match(result.stderr, /BRANCH-PROTECTED: this commit is on dev\/build, which takes commits only from the landing tool/);
  assert.match(result.stderr, /PARENTODO_LANDING=1/);
});

test("a docs commit directly on dev/build is allowed", (t) => {
  const fixture = makeRepo(t);
  const calls = runnerCalls();
  const result = commitWithHook(fixture, "docs/note.md", "note\n", { PARENTODO_LANDING: "1" });
  assert.equal(result.status, 0, result.stderr);
  assert.equal(runnerCalls(), calls + 1, "an allowed commit goes on to the staged checks");
});

test("a docs commit directly on dev/build is refused without the landing flag", (t) => {
  const fixture = makeRepo(t);
  const calls = runnerCalls();
  const result = commitWithHook(fixture, "docs/note.md", "note\n");
  assert.equal(result.status, 1, "dev/build takes commits only from the landing tool");
  assert.match(result.stderr, /BRANCH-PROTECTED: this commit is on dev\/build, which takes commits only from the landing tool/);
  assert.match(result.stderr, /PARENTODO_LANDING=1/);
  assert.equal(runnerCalls(), calls, "a refused commit runs no check");
});

test("a commit on main needs the landing flag, in a worktree as on dev/build", (t) => {
  const fixture = makeRepo(t);
  fixture.git("checkout", "-q", "-b", "chore/parked");
  fixture.git("branch", "main");
  const main = addWorktreeOn(t, fixture, "main");
  const refused = commitWithHook(main, "docs/note.md", "note\n");
  assert.equal(refused.status, 1);
  assert.match(refused.stderr, /BRANCH-PROTECTED: this commit is on main, which takes commits only from the landing tool/);
  const allowed = commitWithHook(main, "docs/note.md", "note\n", { PARENTODO_LANDING: "1" });
  assert.equal(allowed.status, 0, allowed.stderr);
});

function addWorktree(t, fixture, branch) {
  return addWorktreeOn(t, fixture, branch, "-b", branch);
}

function addWorktreeOn(t, fixture, branch, ...addArgs) {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), "parentodo-pre-commit-wt-"));
  t.after(() => fs.rmSync(root, { recursive: true, force: true }));
  const wt = path.join(root, "wt");
  const added = fixture.git("worktree", "add", "-q", ...(addArgs.length ? [...addArgs, wt] : [wt, branch]));
  assert.equal(added.status, 0, added.stderr);
  return { root: wt, git: (...args) => spawnSync("git", args, { cwd: wt, encoding: "utf8" }) };
}

test("a code commit on a lane branch is allowed", (t) => {
  const lane = addWorktree(t, makeRepo(t), "fix/cov-lane");
  const result = commitWithHook(lane, "src/app.sh", "echo hi\n");
  assert.equal(result.status, 0, result.stderr);
});

test("the agreed branch prefixes commit normally", (t) => {
  for (const branch of ["feat/add-guide", "fix/branch-policy", "docs/note-2", "chore/bump-1", "design/empty-state", "integ/2026-11-30-tk9b"]) {
    const lane = addWorktree(t, makeRepo(t), branch);
    const result = commitWithHook(lane, "src/app.sh", "echo hi\n");
    assert.equal(result.status, 0, `${branch}: ${result.stderr}`);
  }
});

test("a branch name outside the agreed pattern is refused", (t) => {
  for (const branch of ["cov-lane", "integ/tK7", "feature/x", "feat/Bad", "feat/x_y", "feat/x/y", "FIX/x", "bug-fix/x"]) {
    const lane = addWorktree(t, makeRepo(t), branch);
    const result = commitWithHook(lane, "src/app.sh", "echo hi\n");
    assert.equal(result.status, 1, branch);
    assert.match(result.stderr, /BRANCH-NAME: the branch .* is not in the agreed form \^\(feat\|fix\|docs\|chore\|design\|integ\)\/\[a-z0-9-\]\+\$/, branch);
  }
});

// 7a005bf7 (fix(functions): deploy on Node 22) changed functions/package.json and functions/AGENTS.md in the main
// checkout, outside any worktree and with no review.
test("a code commit in the main checkout is refused on any branch, and the message gives the worktree commands", (t) => {
  const fixture = makeRepo(t);
  fixture.git("checkout", "-q", "-b", "fix/node-22");
  const result = commitWithHook(fixture, "functions/package.json", '{ "engines": { "node": "22" } }\n');
  assert.equal(result.status, 1);
  assert.match(result.stderr, /MAIN-CHECKOUT: you are committing in the main copy of the repo/);
  assert.match(result.stderr, /functions\/package\.json/);
  assert.match(result.stderr, /Fix: move the work to a worktree.*\n\s+git stash -u\n\s+git worktree add -b /);
});

test("an AGENTS.md commit in the main checkout is refused: policy files need an independent review", (t) => {
  const fixture = makeRepo(t);
  const result = commitWithHook(fixture, "functions/AGENTS.md", "# rules\n", { PARENTODO_LANDING: "1" });
  assert.equal(result.status, 1);
  assert.match(result.stderr, /functions\/AGENTS\.md/);
});

test("a docs or test commit in the main checkout is allowed", (t) => {
  const fixture = makeRepo(t);
  fixture.git("checkout", "-q", "-b", "docs/side");
  assert.equal(commitWithHook(fixture, "docs/note.md", "note\n").status, 0);
  assert.equal(commitWithHook(fixture, "functions/test/a.test.js", 'test("a", () => {});\n').status, 0);
});

test("dev/build stays protected inside a worktree, and a docs path that needs review is refused there", (t) => {
  const fixture = makeRepo(t);
  fixture.git("checkout", "-q", "-b", "chore/parked");
  const lane = addWorktree(t, fixture, "fix/tmp-lane");
  assert.equal(lane.git("checkout", "-q", "dev/build").status, 0);
  const code = commitWithHook(lane, "src/app.sh", "echo hi\n");
  assert.equal(code.status, 1);
  assert.match(code.stderr, /BRANCH-PROTECTED: this commit is on dev\/build, which takes commits only from the landing tool/);
  lane.git("reset", "-q");
  const skill = commitWithHook(lane, "docs/agents/domain.md", "# agent config\n", { PARENTODO_LANDING: "1" });
  assert.equal(skill.status, 1, "docs/agents is agent configuration, which check-review-receipts refuses as a direct commit");
  assert.match(skill.stderr, /docs\/agents\/domain\.md/);
});

test("a merge on dev/build is not the hook's business", (t) => {
  const fixture = makeRepo(t);
  fixture.git("checkout", "-q", "-b", "docs/side");
  fs.writeFileSync(path.join(fixture.root, "src", "side.sh"), "echo side\n");
  fixture.git("add", ".");
  fixture.git("commit", "-q", "-m", "side work");
  fixture.git("checkout", "-q", "dev/build");
  const merge = fixture.git("merge", "-q", "--no-commit", "--no-ff", "docs/side");
  assert.equal(merge.status, 0, merge.stderr);
  const result = runHook(fixture.root, { PARENTODO_LANDING: "1" });
  assert.equal(result.status, 1);
  assert.match(result.stderr, /no receipt for/);
  assert.doesNotMatch(result.stderr, /takes reviewed merges only/);
});

test("a merge commit on dev/build is refused without the landing flag", (t) => {
  const fixture = makeRepo(t);
  fixture.git("checkout", "-q", "-b", "docs/side");
  fs.writeFileSync(path.join(fixture.root, "src", "side.sh"), "echo side\n");
  fixture.git("add", ".");
  fixture.git("commit", "-q", "-m", "side work");
  fixture.git("checkout", "-q", "dev/build");
  const merge = fixture.git("merge", "-q", "--no-commit", "--no-ff", "docs/side");
  assert.equal(merge.status, 0, merge.stderr);
  const result = runHook(fixture.root);
  assert.equal(result.status, 1);
  assert.match(result.stderr, /BRANCH-PROTECTED: this commit is on dev\/build/);
  assert.doesNotMatch(result.stderr, /no receipt for/);
});

// A clean merge runs pre-merge-commit, not pre-commit, so the policy must live in both (review of 8f80ad22, finding 1).
// The lane is docs-only and self-receipted, so the receipt gate passes and only the branch policy can refuse it.
function receiptedMerge(t, dest) {
  const fixture = makeRepo(t);
  fs.appendFileSync(path.join(fixture.root, ".git", "info", "exclude"), "/report.md\n/lane-*.md\n");
  fs.writeFileSync(path.join(fixture.root, "report.md"), "# independent review\n\n- recommendation: APPROVE\n\n## DONE-VERIFIED\n\nok\n");
  fixture.git("checkout", "-q", "-b", "docs/side");
  fs.writeFileSync(path.join(fixture.root, "docs/side.md"), "side\n");
  fixture.git("add", ".");
  fixture.git("commit", "-q", "-m", "docs: side");
  const side = fixture.git("rev-parse", "HEAD").stdout.trim();
  const base = fixture.git("rev-parse", "HEAD~1").stdout.trim();
  const recorded = recordSelf(fixture.root, `${base}..${side}`);
  assert.equal(recorded.status, 0, recorded.stderr);
  fixture.git("checkout", "-q", "dev/build");
  if (dest !== "dev/build") fixture.git("checkout", "-q", "-b", dest);
  fixture.git("config", "core.hooksPath", path.join(hookTree, "scripts/build/git-hooks"));
  const merge = (runEnv = {}) => spawnSync("git", ["merge", "--no-ff", "--no-edit", "docs/side"], { cwd: fixture.root, encoding: "utf8", env: { ...process.env, ...runEnv } });
  return { fixture, merge };
}

test("a clean merge on dev/build is refused without the landing flag", (t) => {
  const { merge } = receiptedMerge(t, "dev/build");
  const result = merge();
  assert.equal(result.status, 1, output(result));
  assert.match(output(result), /BRANCH-PROTECTED: this commit is on dev\/build, which takes commits only from the landing tool/);
  assert.doesNotMatch(output(result), /BRANCH-NAME/);
});

test("the landing flag allows a clean merge on dev/build", (t) => {
  const { merge } = receiptedMerge(t, "dev/build");
  const result = merge({ PARENTODO_LANDING: "1" });
  assert.equal(result.status, 0, output(result));
});

test("a clean merge on main is refused without the landing flag", (t) => {
  const { merge } = receiptedMerge(t, "main");
  const result = merge();
  assert.equal(result.status, 1, output(result));
  assert.match(output(result), /BRANCH-PROTECTED: this commit is on main, which takes commits only from the landing tool/);
});

test("the landing flag allows a clean merge on main", (t) => {
  const { merge } = receiptedMerge(t, "main");
  const result = merge({ PARENTODO_LANDING: "1" });
  assert.equal(result.status, 0, output(result));
});

test("a clean merge on a branch outside the pattern is refused", (t) => {
  const { merge } = receiptedMerge(t, "lane2");
  const result = merge();
  assert.equal(result.status, 1, output(result));
  assert.match(output(result), /BRANCH-NAME: the branch lane2 is not in the agreed form/);
});

test("a clean merge on a feature branch is allowed", (t) => {
  const { merge } = receiptedMerge(t, "fix/merge-target");
  const result = merge();
  assert.equal(result.status, 0, output(result));
});
