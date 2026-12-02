const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const childProcess = require("node:child_process");

// Every process the fixture starts gets the next second as its author and committer date, so no two fixture commits
// share a timestamp. git orders commits and picks between merge bases by date, and commits made in the same second
// leave that to chance. Patched before the fixture loads, because it takes spawnSync when it is required.
const realSpawnSync = childProcess.spawnSync;
let fixtureSecond = 1_700_000_000;
childProcess.spawnSync = (command, args, options = {}) => {
  fixtureSecond += 1;
  const date = `@${fixtureSecond} +0000`;
  return realSpawnSync(command, args, { ...options, env: { ...(options.env ?? process.env), GIT_AUTHOR_DATE: date, GIT_COMMITTER_DATE: date } });
};

const test = require("node:test");
const { hooksPath, git, makeRepo, commit, record, commitFiles, recordSelf, forgeSelf, mergeThroughHook, botScenario, sh, run, outputOf } = require("./review-receipt.fixture.js");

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
  git(repo, "checkout", "-q", "-b", "fix/lane");
  commitFiles(repo, "code", { "functions/src/a.js": "module.exports = 1;\n" });
  git(repo, "checkout", "-q", "main");
  commit(repo, "main work");

  const merged = sh(repo, "merge", "--no-ff", "-m", "merge lane", "fix/lane");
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
  git(repo, "checkout", "-q", "-b", "fix/lane");
  const laneHead = commitFiles(repo, "lane edit", { "shared.txt": "line from lane\n" });
  assert.equal(record(repo, `${base}..${laneHead}`).status, 0);
  git(repo, "checkout", "-q", "main");
  commitFiles(repo, "main edit", { "shared.txt": "line from main\n" });
  git(repo, "config", "core.hooksPath", hooksPath);

  assert.notEqual(sh(repo, "merge", "--no-ff", "-m", "merge lane", "fix/lane").status, 0, "conflict");
  fs.writeFileSync(path.join(repo, "shared.txt"), "line from main\nline from lane\n");
  git(repo, "add", "shared.txt");
  const committed = sh(repo, "commit", "--no-edit");
  assert.equal(committed.status, 0, `${committed.stdout}${committed.stderr}`);
  assert.notEqual(sh(repo, "rev-parse", "--verify", "--quiet", "MERGE_HEAD").status, 0, "merge concluded");
});

// --- the hook judges a self receipt on what the merge lands: HEAD against the tree it is about to commit ---

// dev/build with c.js, a docs lane that branched before dev/build changed c.js, self-receipted, hooks on.
function docsLaneBehindCode(t) {
  const repo = makeRepo(t);
  git(repo, "checkout", "-q", "-b", "dev/build");
  commitFiles(repo, "code", { "functions/src/c.js": "module.exports = 1;\n" });
  const start = git(repo, "rev-parse", "HEAD");
  git(repo, "checkout", "-q", "-b", "fix/lane");
  const laneHead = commitFiles(repo, "docs lane", { "docs/x.md": "# x\n" });
  assert.equal(recordSelf(repo, `${start}..${laneHead}`).status, 0);
  git(repo, "checkout", "-q", "dev/build");
  commitFiles(repo, "code change on dev/build", { "functions/src/c.js": "module.exports = 2;\n" });
  git(repo, "config", "core.hooksPath", hooksPath);
  return { repo, start, laneHead };
}

test("hook: a self-receipted docs lane merges through git merge --no-commit and git commit", (t) => {
  const { repo } = docsLaneBehindCode(t);
  assert.equal(sh(repo, "merge", "--no-commit", "--no-ff", "fix/lane").status, 0);
  const committed = sh(repo, "commit", "--no-edit");
  assert.equal(committed.status, 0, `${committed.stdout}${committed.stderr}`);
  assert.equal(git(repo, "show", "HEAD:functions/src/c.js"), "module.exports = 2;");
});

test("hook: a self-receipted docs lane merges through git merge", (t) => {
  const { repo } = docsLaneBehindCode(t);
  const merged = sh(repo, "merge", "--no-ff", "-m", "merge lane", "fix/lane");
  assert.equal(merged.status, 0, `${merged.stdout}${merged.stderr}`);
});

test("hook: a self receipt cannot conclude a merge that takes the lane's copy of a code file (A1)", (t) => {
  const { repo } = docsLaneBehindCode(t);
  assert.equal(sh(repo, "merge", "--no-commit", "--no-ff", "fix/lane").status, 0);
  git(repo, "checkout", "fix/lane", "--", "functions/src/c.js");
  const committed = sh(repo, "commit", "--no-edit");
  assert.notEqual(committed.status, 0, "the merge reverts dev/build's c.js, which a self receipt cannot cover");
  // The keep-both rule refuses the pick before any receipt lookup; a self receipt could never cover it either.
  assert.match(`${committed.stdout}${committed.stderr}`, /(must keep both sides|independent receipt is required)/);
  assert.ok(`${committed.stdout}${committed.stderr}`.includes("functions/src/c.js"), committed.stderr);
  assert.equal(sh(repo, "rev-parse", "--verify", "--quiet", "MERGE_HEAD").status, 0, "merge still in progress");
});

test("hook: a self receipt cannot land a criss-cross merge that reverts code (A2)", (t) => {
  const repo = makeRepo(t);
  git(repo, "checkout", "-q", "-b", "dev/build");
  commitFiles(repo, "code", { "functions/src/c.js": "module.exports = 1;\n" });
  const b0 = git(repo, "rev-parse", "HEAD");
  git(repo, "checkout", "-q", "-b", "fix/lane");
  const l1 = commitFiles(repo, "code lane", { "functions/src/c.js": "module.exports = 2;\n" });
  assert.equal(record(repo, `${b0}..${l1}`).status, 0);
  git(repo, "checkout", "-q", "dev/build");
  const d1 = commitFiles(repo, "docs on dev/build", { "docs/d1.md": "# d1\n" });
  assert.equal(sh(repo, "merge", "--no-ff", "-m", "merge lane", "fix/lane").status, 0);
  const d2 = git(repo, "rev-parse", "HEAD");
  // The lane merges D1 (not D2) into itself, puts c.js back and adds docs: D1..L2 is docs only.
  git(repo, "checkout", "-q", "fix/lane");
  assert.equal(sh(repo, "merge", "--no-commit", "--no-ff", d1).status, 0);
  git(repo, "checkout", b0, "--", "functions/src/c.js");
  fs.mkdirSync(path.join(repo, "docs"), { recursive: true });
  fs.writeFileSync(path.join(repo, "docs/x.md"), "# x\n");
  git(repo, "add", "-A");
  assert.equal(sh(repo, "commit", "--no-verify", "-m", "merge D1 into lane").status, 0);
  const l2 = git(repo, "rev-parse", "HEAD");
  assert.equal(recordSelf(repo, `${d1}..${l2}`).status, 0, "D1..L2 is docs only");
  // D2 and L2 have two merge bases, and which one git picks depends on commit dates and the git version. The merge
  // must be refused whichever it picks: from L1, verify of the lane already refuses; from D1, D1..L2 is docs only and
  // the HEAD..merge landing check in the hook is what refuses it.
  const bases = git(repo, "merge-base", "--all", d2, l2).split("\n").sort();
  assert.deepEqual(bases, [d1, l1].sort(), "D1 and L1 are both merge bases of D2 and L2");
  for (const base of bases) {
    const viaBase = run(repo, ["verify", "--base", base, l2]);
    if (base === l1) assert.notEqual(viaBase.status, 0, `verify --base L1 must refuse L2: ${outputOf(viaBase)}`);
    else assert.equal(viaBase.status, 0, `D1..L2 is docs only, so only the landing check can refuse: ${outputOf(viaBase)}`);
  }
  git(repo, "checkout", "-q", "dev/build");
  git(repo, "config", "core.hooksPath", hooksPath);

  assert.equal(sh(repo, "merge", "--no-commit", "--no-ff", "fix/lane").status, 0);
  assert.notEqual(git(repo, "diff", "--cached", "--name-only", d2, "--", "functions/src/c.js"), "", "the merge reverts c.js");
  const committed = sh(repo, "commit", "--no-edit");
  assert.notEqual(committed.status, 0, "the merge lands a code revert, which a self receipt cannot cover");
  assert.match(`${committed.stdout}${committed.stderr}`, /independent receipt is required/);
  assert.ok(`${committed.stdout}${committed.stderr}`.includes("functions/src/c.js"), committed.stderr);
  assert.equal(git(repo, "rev-parse", "HEAD"), d2, "no merge commit was made");

  git(repo, "merge", "--abort");
  const merged = sh(repo, "merge", "--no-ff", "-m", "merge lane again", "fix/lane");
  assert.notEqual(merged.status, 0, "git merge is refused the same way");
  assert.match(`${merged.stdout}${merged.stderr}`, /independent receipt is required/);
});

test("hook: an independently receipted code lane still merges through git merge --no-commit and git commit", (t) => {
  const repo = makeRepo(t);
  git(repo, "checkout", "-q", "-b", "dev/build");
  const base = git(repo, "rev-parse", "HEAD");
  git(repo, "checkout", "-q", "-b", "fix/lane");
  const laneHead = commitFiles(repo, "code lane", { "functions/src/a.js": "module.exports = 1;\n" });
  assert.equal(record(repo, `${base}..${laneHead}`).status, 0);
  git(repo, "checkout", "-q", "dev/build");
  commitFiles(repo, "code on dev/build", { "functions/src/b.js": "module.exports = 2;\n" });
  git(repo, "config", "core.hooksPath", hooksPath);
  assert.equal(sh(repo, "merge", "--no-commit", "--no-ff", "fix/lane").status, 0);
  const committed = sh(repo, "commit", "--no-edit");
  assert.equal(committed.status, 0, `${committed.stdout}${committed.stderr}`);
});

test("hook: a self-receipted merge that adds content of its own is still refused", (t) => {
  const { repo } = docsLaneBehindCode(t);
  assert.equal(sh(repo, "merge", "--no-commit", "--no-ff", "fix/lane").status, 0);
  fs.writeFileSync(path.join(repo, "docs/x.md"), "# x\n\nadded in the merge\n");
  git(repo, "add", "docs/x.md");
  const committed = sh(repo, "commit", "--no-edit");
  assert.notEqual(committed.status, 0);
  assert.match(`${committed.stdout}${committed.stderr}`, /may not add content of its own/);
});
