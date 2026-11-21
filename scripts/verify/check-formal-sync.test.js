"use strict";
const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { execFileSync } = require("node:child_process");
const test = require("node:test");
const { main, parseCoverage, checkAll, checkStaged, driftCommits, guardedCommits, CHECK_REL } = require("./check-formal-sync");

const REPO = path.resolve(__dirname, "../..");
const g = (cwd, ...a) => execFileSync("git", a, { cwd, encoding: "utf8" }).trim();

// guard: whether the tree holds the FORMAL_SYNC check from the start; without it, later commits are old lag.
function fixture({ guard = true } = {}) {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), "formal-sync-"));
  g(root, "init", "-q");
  g(root, "config", "user.email", "t@example.com");
  g(root, "config", "user.name", "t");
  fs.mkdirSync(path.join(root, "src"));
  fs.writeFileSync(path.join(root, "src/planner.js"), "v1\n");
  g(root, "add", "-A");
  g(root, "commit", "-qm", "planner v1");
  const sync = g(root, "rev-parse", "--short", "HEAD");
  const skill = path.join(root, ".agents/skills/formal-demo");
  fs.mkdirSync(skill, { recursive: true });
  fs.writeFileSync(path.join(skill, "coverage.txt"), `sync ${sync}\nsrc/planner.js\n`);
  if (guard) addCheck(root);
  g(root, "add", "-A");
  g(root, "commit", "-qm", "skill");
  return { root, sync };
}

function addCheck(root) {
  fs.mkdirSync(path.join(root, path.dirname(CHECK_REL)), { recursive: true });
  fs.writeFileSync(path.join(root, CHECK_REL), "#!/usr/bin/env bash\n");
}

const baseline = (root, entries) => {
  fs.mkdirSync(path.join(root, "scripts/verify"), { recursive: true });
  fs.writeFileSync(path.join(root, "scripts/verify/formal-sync-baseline.json"), JSON.stringify(entries));
};

test("parseCoverage reads the sync sha and skips comments", () => {
  assert.deepEqual(parseCoverage("# c\nsync abc1234\n\na.js\nb.js\n"), { sync: "abc1234", files: ["a.js", "b.js"] });
});

test("a fresh model passes", () => {
  const { root } = fixture();
  assert.deepEqual(checkAll(root), []);
});

test("a covered file that changed after the sync fails and names the fix", () => {
  const { root } = fixture();
  fs.writeFileSync(path.join(root, "src/planner.js"), "v2\n");
  g(root, "commit", "-qam", "planner v2");
  const problems = checkAll(root);
  assert.equal(problems.length, 1);
  assert.match(problems[0], /^FORMAL_SYNC: formal-demo covers files that changed in 1 commit\(s\) made with this check in the tree, after sync/);
  assert.match(problems[0], /planner v2/);
  assert.match(problems[0], /Fix: run \/maintain-formal-verification-skill/);
});

test("old lag from before the check needs a reason; a commit made under the check fails even with one", () => {
  const { root } = fixture({ guard: false });
  fs.writeFileSync(path.join(root, "src/planner.js"), "v2\n");
  g(root, "commit", "-qam", "planner v2, before the check");
  addCheck(root);
  g(root, "add", "-A");
  g(root, "commit", "-qm", "the check lands");
  assert.match(checkAll(root)[0], /changed in 1 commit\(s\) from before this check, .*nothing records why at scripts\/verify\/formal-sync-baseline\.json/);
  baseline(root, { "formal-demo": { reason: "" } });
  assert.match(checkAll(root)[0], /nothing records why/, "an empty reason is no reason");
  baseline(root, { "formal-demo": { reason: "old lag" } });
  assert.deepEqual(checkAll(root), []);
  fs.writeFileSync(path.join(root, "src/planner.js"), "v3\n");
  g(root, "commit", "-qam", "planner v3, --no-verify under the check");
  const problems = checkAll(root);
  assert.equal(problems.length, 1);
  assert.match(problems[0], /changed in 1 commit\(s\) made with this check in the tree[\s\S]*planner v3/);
});

// Review misc-r2 nit 7: an exact drift count failed every lane that merged an old commit to a covered file.
test("merging an old branch that changed a covered file before the check existed needs no baseline edit", () => {
  const { root } = fixture({ guard: false });
  const fork = g(root, "rev-parse", "HEAD");
  addCheck(root);
  g(root, "add", "-A");
  g(root, "commit", "-qm", "the check lands");
  baseline(root, { "formal-demo": { reason: "old lag" } });
  g(root, "add", "-A");
  g(root, "commit", "-qm", "baseline");
  g(root, "checkout", "-q", "-b", "old-lane", fork);
  fs.writeFileSync(path.join(root, "src/planner.js"), "lane\n");
  g(root, "commit", "-qam", "old lane edits the planner");
  g(root, "checkout", "-q", "-");
  g(root, "merge", "-q", "--no-edit", "old-lane");
  assert.deepEqual(checkAll(root), []);
});

// Both sides re-synced their own covered change; the merge only joins them and must not count as drift.
test("a merge of two re-synced branches is not drift, but a hand edit to a covered file inside the merge is", () => {
  const { root } = fixture();
  const cov = ".agents/skills/formal-demo/coverage.txt";
  fs.writeFileSync(path.join(root, "src/other.js"), "o1\n");
  fs.writeFileSync(path.join(root, cov), `sync ${g(root, "rev-parse", "--short", "HEAD")}\nsrc/planner.js\nsrc/other.js\n`);
  g(root, "add", "-A");
  g(root, "commit", "-qm", "cover other.js");
  const fork = g(root, "rev-parse", "HEAD");
  const resyncedEdit = (file, text) => {
    fs.writeFileSync(path.join(root, file), text);
    fs.writeFileSync(path.join(root, cov), `sync ${g(root, "rev-parse", "--short", "HEAD")}\nsrc/planner.js\nsrc/other.js\n`);
    g(root, "add", "-A");
    g(root, "commit", "-qm", `${file} with re-sync`);
  };
  const main = g(root, "rev-parse", "--abbrev-ref", "HEAD");
  resyncedEdit("src/planner.js", "v2\n");
  g(root, "checkout", "-q", "-b", "lane", fork);
  resyncedEdit("src/other.js", "o2\n");
  g(root, "checkout", "-q", main);
  g(root, "merge", "-q", "--no-edit", "lane");
  assert.deepEqual(checkAll(root), []);
  g(root, "reset", "-q", "--hard", "HEAD^");
  g(root, "merge", "-q", "--no-commit", "lane");
  fs.writeFileSync(path.join(root, "src/planner.js"), "hand edit in the merge\n");
  g(root, "add", "-A");
  g(root, "commit", "-qm", "merge with a hand edit");
  assert.match(checkAll(root)[0], /changed in 1 commit\(s\) made with this check in the tree[\s\S]*merge with a hand edit/);
});

test("an entry for a model that no longer lags must be deleted", () => {
  const { root } = fixture();
  baseline(root, { "formal-demo": { reason: "old lag" } });
  assert.match(checkAll(root)[0], /no longer lags .*Fix: delete the "formal-demo" entry/);
});

test("renaming the check without CHECK_REL fails instead of counting every commit as old", () => {
  const { root } = fixture();
  fs.rmSync(path.join(root, CHECK_REL));
  assert.match(checkAll(root)[0], /40-formal-sync\.sh is gone/);
  assert.ok(fs.existsSync(path.join(REPO, CHECK_REL)), "CHECK_REL names the real check");
});

test("a skill with no coverage.txt fails", () => {
  const { root } = fixture();
  fs.unlinkSync(path.join(root, ".agents/skills/formal-demo/coverage.txt"));
  assert.match(checkAll(root)[0], /formal-demo has no coverage\.txt/);
});

test("a covered file that was moved fails", () => {
  const { root } = fixture();
  fs.renameSync(path.join(root, "src/planner.js"), path.join(root, "src/planner2.js"));
  assert.match(checkAll(root)[0], /covers src\/planner\.js, which no longer exists/);
});

test("staged: a covered file without a moved sync line fails; following the Fix text passes in both modes", () => {
  const { root, sync } = fixture();
  const cov = ".agents/skills/formal-demo/coverage.txt";
  const covPath = path.join(root, cov);
  fs.writeFileSync(path.join(root, "src/planner.js"), "v2\n");
  g(root, "add", "src/planner.js");
  assert.match(checkStaged(root, ["src/planner.js"])[0], /not re-synced in this commit/);
  // touching coverage.txt without moving the sync line is not a re-sync
  fs.appendFileSync(covPath, "# touched\n");
  g(root, "add", cov);
  assert.match(checkStaged(root, ["src/planner.js", cov])[0], /not re-synced/);
  // follow the Fix text: move the sync line to the parent commit, stage it with the covered change
  const parent = g(root, "rev-parse", "--short", "HEAD");
  assert.notEqual(parent, sync);
  fs.writeFileSync(covPath, `sync ${parent}\nsrc/planner.js\n`);
  g(root, "add", cov);
  assert.deepEqual(checkStaged(root, ["src/planner.js", cov]), []);
  g(root, "commit", "-qm", "planner v2 with re-sync");
  assert.deepEqual(checkAll(root), [], "the re-sync commit is not drift");
  assert.deepEqual(checkStaged(root, ["README.md"]), []);
});

// Past mistake: after 5421f22 the shift planner and selection code changed in 35 commits and the model was never re-run.
// The first of them is 79d5d85a (docs: fix the two stale pointers the final review found).
const HAS_HISTORY = (() => {
  try {
    g(REPO, "cat-file", "-e", "79d5d85a^{commit}");
    g(REPO, "cat-file", "-e", "5421f22^{commit}");
    return true;
  } catch {
    return false;
  }
})();

test("real history: the drift that went unnoticed is detected", { skip: !HAS_HISTORY && "full git history needed" }, () => {
  const { sync, files } = parseCoverage(fs.readFileSync(path.join(REPO, ".agents/skills/formal-date-scheduler/coverage.txt"), "utf8"));
  const drift = driftCommits(REPO, sync, files);
  assert.ok(drift.some((l) => l.startsWith("79d5d85a")), "79d5d85a must count as drift after 5421f22");
  assert.ok(!guardedCommits(REPO, drift).some((l) => l.startsWith("79d5d85a")), "79d5d85a predates the check");
});

test("today's tree passes with the recorded baseline", { skip: !HAS_HISTORY && "full git history needed" }, () => {
  assert.equal(main(["--all"], REPO), 0);
});
