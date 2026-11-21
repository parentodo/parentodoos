const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const test = require("node:test");

const hookPath = path.join(__dirname, "git-hooks", "pre-commit");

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
  git("add", ".");
  git("commit", "-q", "-m", "seed");
  return { root, git };
}

function commitWithHook(fixture, file, contents) {
  const full = path.join(fixture.root, file);
  fs.mkdirSync(path.dirname(full), { recursive: true });
  fs.writeFileSync(full, contents);
  fixture.git("add", file);
  return spawnSync("sh", ["-c", `"${hookPath}"`], { cwd: fixture.root, encoding: "utf8" });
}

test("a code commit directly on dev/build is refused", (t) => {
  const fixture = makeRepo(t);
  const result = commitWithHook(fixture, "src/app.sh", "echo hi\n");
  assert.equal(result.status, 1);
  assert.match(result.stderr, /dev\/build takes reviewed merges only/);
  assert.match(result.stderr, /src\/app\.sh/);
});

test("a docs commit directly on dev/build is allowed", (t) => {
  const fixture = makeRepo(t);
  const result = commitWithHook(fixture, "docs/note.md", "note\n");
  assert.equal(result.status, 0, result.stderr);
});

function addWorktree(t, fixture, branch) {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), "parentodo-pre-commit-wt-"));
  t.after(() => fs.rmSync(root, { recursive: true, force: true }));
  const added = fixture.git("worktree", "add", "-q", "-b", branch, path.join(root, "wt"));
  assert.equal(added.status, 0, added.stderr);
  const wt = path.join(root, "wt");
  return { root: wt, git: (...args) => spawnSync("git", args, { cwd: wt, encoding: "utf8" }) };
}

test("a code commit on a lane branch in a worktree is allowed", (t) => {
  const lane = addWorktree(t, makeRepo(t), "cov-lane");
  const result = commitWithHook(lane, "src/app.sh", "echo hi\n");
  assert.equal(result.status, 0, result.stderr);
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
  const result = commitWithHook(fixture, "functions/AGENTS.md", "# rules\n");
  assert.equal(result.status, 1);
  assert.match(result.stderr, /functions\/AGENTS\.md/);
});

test("a docs or test commit in the main checkout is allowed", (t) => {
  const fixture = makeRepo(t);
  fixture.git("checkout", "-q", "-b", "side");
  assert.equal(commitWithHook(fixture, "docs/note.md", "note\n").status, 0);
  assert.equal(commitWithHook(fixture, "functions/test/a.test.js", 'test("a", () => {});\n').status, 0);
});

test("dev/build stays protected inside a worktree, and a docs path that needs review is refused there", (t) => {
  const fixture = makeRepo(t);
  fixture.git("checkout", "-q", "-b", "parked");
  const lane = addWorktree(t, fixture, "tmp-lane");
  assert.equal(lane.git("checkout", "-q", "dev/build").status, 0);
  const code = commitWithHook(lane, "src/app.sh", "echo hi\n");
  assert.equal(code.status, 1);
  assert.match(code.stderr, /PROTECTED-BRANCH: dev\/build takes reviewed merges only/);
  lane.git("reset", "-q");
  const skill = commitWithHook(lane, "docs/agents/domain.md", "# agent config\n");
  assert.equal(skill.status, 1, "docs/agents is agent configuration, which check-review-receipts refuses as a direct commit");
  assert.match(skill.stderr, /docs\/agents\/domain\.md/);
});

test("a merge on dev/build is not the hook's business", (t) => {
  const fixture = makeRepo(t);
  fixture.git("checkout", "-q", "-b", "side");
  fs.writeFileSync(path.join(fixture.root, "src", "side.sh"), "echo side\n");
  fixture.git("add", ".");
  fixture.git("commit", "-q", "-m", "side work");
  fixture.git("checkout", "-q", "dev/build");
  const merge = fixture.git("merge", "-q", "--no-commit", "--no-ff", "side");
  assert.equal(merge.status, 0, merge.stderr);
  const result = spawnSync("sh", ["-c", `"${hookPath}"`], { cwd: fixture.root, encoding: "utf8" });
  assert.equal(result.status, 1);
  assert.match(result.stderr, /no receipt for/);
  assert.doesNotMatch(result.stderr, /takes reviewed merges only/);
});
