const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const test = require("node:test");
const { hooksPath, git, makeRepo, commit, record, commitFiles, recordSelf, forgeSelf, mergeThroughHook, botScenario, sh } = require("./review-receipt.fixture.js");

test("hook: a newsletter-only bot commit merges with a self receipt over the bot range", (t) => {
  const { repo, base, bot } = botScenario(t, { "docs/newsletter/2026-11-15 경쟁사.md": "# 리포트\n" });
  assert.equal(recordSelf(repo, `${base}..${bot}`, ["--allow-non-head"]).status, 0);
  const merged = mergeThroughHook(repo, "origin-dev");
  assert.equal(merged.status, 0, `${merged.stdout}${merged.stderr}`);
});

test("hook: a newsletter-only bot commit with no receipt is refused", (t) => {
  const { repo } = botScenario(t, { "docs/newsletter/2026-11-15.md": "# r\n" });
  const merged = mergeThroughHook(repo, "origin-dev");
  assert.notEqual(merged.status, 0);
  assert.match(`${merged.stdout}${merged.stderr}`, /no receipt for/);
});

test("hook: a bot commit stacked on an unreviewed code commit is refused despite a self receipt over the whole range", (t) => {
  const repo = makeRepo(t);
  const base = git(repo, "rev-parse", "HEAD");
  git(repo, "checkout", "-q", "-b", "origin-dev");
  commitFiles(repo, "unreviewed code", { "parentodo-ios/Parentodo/Sources/Foo.swift": "struct Foo {}\n" });
  const bot = commitFiles(repo, "bot: weekly report", { "docs/newsletter/2026-11-15.md": "# r\n" });
  git(repo, "checkout", "-q", "main");
  commit(repo, "local work");
  forgeSelf(repo, base, bot);
  const merged = mergeThroughHook(repo, "origin-dev");
  assert.notEqual(merged.status, 0);
  assert.match(`${merged.stdout}${merged.stderr}`, /independent receipt is required/);
});

test("hook: a self receipt cannot merge a code lane", (t) => {
  const { repo, base, bot } = botScenario(t, { "scripts/foo.sh": "echo hi\n" });
  forgeSelf(repo, base, bot);
  const merged = mergeThroughHook(repo, "origin-dev");
  assert.notEqual(merged.status, 0);
  assert.match(`${merged.stdout}${merged.stderr}`, /independent receipt is required/);
});

// --- a merge in progress is gated by plain `git commit` as well as by `git merge` ---


test("hook: a refused code merge cannot be finished with a plain git commit", (t) => {
  const repo = makeRepo(t);
  git(repo, "config", "core.hooksPath", hooksPath);
  git(repo, "checkout", "-q", "-b", "lane");
  commitFiles(repo, "code", { "functions/src/a.js": "module.exports = 1;\n" });
  git(repo, "checkout", "-q", "main");
  commit(repo, "main work");

  const merged = sh(repo, "merge", "--no-ff", "-m", "merge lane", "lane");
  assert.notEqual(merged.status, 0);
  const committed = sh(repo, "commit", "--no-edit");
  assert.notEqual(committed.status, 0, "plain git commit must not conclude a merge that has no receipt");
  assert.match(`${committed.stdout}${committed.stderr}`, /no receipt for/);
  assert.equal(sh(repo, "rev-parse", "--verify", "--quiet", "MERGE_HEAD").status, 0, "merge still in progress");
});

test("hook: a receipted merge with a conflict can be concluded with git commit", (t) => {
  const repo = makeRepo(t);
  commitFiles(repo, "shared", { "shared.txt": "line\n" });
  const base = git(repo, "rev-parse", "HEAD");
  git(repo, "checkout", "-q", "-b", "lane");
  const laneHead = commitFiles(repo, "lane edit", { "shared.txt": "line from lane\n" });
  assert.equal(record(repo, `${base}..${laneHead}`).status, 0);
  git(repo, "checkout", "-q", "main");
  commitFiles(repo, "main edit", { "shared.txt": "line from main\n" });
  git(repo, "config", "core.hooksPath", hooksPath);

  assert.notEqual(sh(repo, "merge", "--no-ff", "-m", "merge lane", "lane").status, 0, "conflict");
  fs.writeFileSync(path.join(repo, "shared.txt"), "line from main\nline from lane\n");
  git(repo, "add", "shared.txt");
  const committed = sh(repo, "commit", "--no-edit");
  assert.equal(committed.status, 0, `${committed.stdout}${committed.stderr}`);
  assert.notEqual(sh(repo, "rev-parse", "--verify", "--quiet", "MERGE_HEAD").status, 0, "merge concluded");
});
