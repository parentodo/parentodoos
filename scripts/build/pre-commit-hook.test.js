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

test("a code commit on a lane branch is allowed", (t) => {
  const fixture = makeRepo(t);
  fixture.git("checkout", "-q", "-b", "cov-lane");
  const result = commitWithHook(fixture, "src/app.sh", "echo hi\n");
  assert.equal(result.status, 0, result.stderr);
});

test("a merge in progress on dev/build is gated by receipts, not by the direct-commit rule", (t) => {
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
