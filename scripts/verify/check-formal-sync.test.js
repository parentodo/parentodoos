"use strict";
const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { execFileSync } = require("node:child_process");
const test = require("node:test");
const { main, parseCoverage, checkAll, checkStaged, driftCommits, guardedCommits, CHECK_REL, GUARDED_SINCE } = require("./check-formal-sync");

const REPO = path.resolve(__dirname, "../..");
const g = (cwd, ...a) => execFileSync("git", a, { cwd, encoding: "utf8" }).trim();
// A commit made before GUARDED_SINCE: old lag. Commits made by g() carry today's date, so they count as made under the check.
const OLD = "2026-01-01T00:00:00Z";
const gOld = (cwd, ...a) =>
  execFileSync("git", a, { cwd, encoding: "utf8", env: { ...process.env, GIT_AUTHOR_DATE: OLD, GIT_COMMITTER_DATE: OLD } }).trim();

// guard: whether the tree holds the FORMAL_SYNC check from the start; without it, commits dated before GUARDED_SINCE are old lag.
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
  assert.match(problems[0], /^FORMAL_SYNC: formal-demo covers files that changed in 1 commit\(s\) made under this check/);
  assert.ok(problems[0].includes(`(its tree held it, or committed after ${GUARDED_SINCE}), after sync`), problems[0]);
  assert.match(problems[0], /planner v2/);
  assert.match(problems[0], /Fix: run \/maintain-formal-verification-skill/);
});

test("old lag from before the check needs a reason; a commit made under the check fails even with one", () => {
  const { root } = fixture({ guard: false });
  fs.writeFileSync(path.join(root, "src/planner.js"), "v2\n");
  gOld(root, "commit", "-qam", "planner v2, before the check");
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
  assert.match(problems[0], /changed in 1 commit\(s\) made under this check[\s\S]*planner v3/);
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
  gOld(root, "commit", "-qam", "old lane edits the planner");
  g(root, "checkout", "-q", "-");
  g(root, "merge", "-q", "--no-edit", "old-lane");
  assert.deepEqual(checkAll(root), []);
});

// Review misc-r3 B1: a branch forked before the check (dev/build 945f3c40, origin/main) took a covered edit made today and
// merged it cleanly; the tree rule alone called it old lag and the check passed.
test("a covered edit made after GUARDED_SINCE on a pre-check fork fails when merged; a truly old one on the same fork passes", () => {
  const { root } = fixture({ guard: false });
  const fork = g(root, "rev-parse", "HEAD");
  addCheck(root);
  baseline(root, { "formal-demo": { reason: "old lag" } });
  g(root, "add", "-A");
  g(root, "commit", "-qm", "the check lands");
  const main = g(root, "rev-parse", "--abbrev-ref", "HEAD");
  g(root, "checkout", "-q", "-b", "old-lane", fork);
  fs.writeFileSync(path.join(root, "src/planner.js"), "old\n");
  gOld(root, "commit", "-qam", "old lane edits the planner");
  g(root, "checkout", "-q", "-b", "today-lane");
  fs.writeFileSync(path.join(root, "src/planner.js"), "today\n");
  g(root, "commit", "-qam", "today lane edits the planner");
  assert.throws(() => g(root, "cat-file", "-e", `HEAD:${CHECK_REL}`), Error, "the fork has no check, so only the date guards it");
  g(root, "checkout", "-q", main);
  g(root, "merge", "-q", "--no-edit", "old-lane");
  assert.deepEqual(checkAll(root), [], "a commit from before GUARDED_SINCE is old lag");
  g(root, "merge", "-q", "--no-edit", "today-lane");
  const problems = checkAll(root);
  assert.equal(problems.length, 1, "the commit made today must not pass as old lag");
  assert.match(problems[0], /changed in 1 commit\(s\) made under this check[\s\S]*today lane edits the planner/);
  assert.doesNotMatch(problems[0], /old lane/);
});

test("a cutoff that does not parse guards every commit", () => {
  const { root } = fixture({ guard: false });
  fs.writeFileSync(path.join(root, "src/planner.js"), "v2\n");
  gOld(root, "commit", "-qam", "planner v2, before the check");
  addCheck(root);
  baseline(root, { "formal-demo": { reason: "old lag" } });
  g(root, "add", "-A");
  g(root, "commit", "-qm", "the check lands");
  assert.deepEqual(checkAll(root), []);
  assert.match(checkAll(root, { guardedSince: "" })[0], /made under this check[\s\S]*planner v2/);
  assert.ok(Date.parse(GUARDED_SINCE) > Date.parse(OLD), "GUARDED_SINCE parses");
});

// Review tombstone-m silent green 1: both sides re-synced their own covered change, but nobody checked the model
// against the joined code. A merge whose covered files equal no parent's is drift until a later commit re-syncs to it.
test("a merge that joins covered changes from both sides is drift until a later commit re-syncs; a hand edit inside the merge is drift", () => {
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
  const merge = g(root, "rev-parse", "--short", "HEAD");
  assert.match(checkAll(root)[0] || "", /changed in 1 commit\(s\) made under this check[\s\S]*Merge branch 'lane'/);
  fs.writeFileSync(path.join(root, cov), `sync ${merge}\nsrc/planner.js\nsrc/other.js\n`);
  g(root, "commit", "-qam", "re-sync after the merge");
  assert.deepEqual(checkAll(root), [], "a re-sync to the merge clears it");
  g(root, "reset", "-q", "--hard", "HEAD^^");
  g(root, "merge", "-q", "--no-commit", "lane");
  fs.writeFileSync(path.join(root, "src/planner.js"), "hand edit in the merge\n");
  g(root, "add", "-A");
  g(root, "commit", "-qm", "merge with a hand edit");
  assert.match(checkAll(root)[0], /changed in 1 commit\(s\) made under this check[\s\S]*merge with a hand edit/);
});

test("a merge that brings covered changes from one side only needs no re-sync", () => {
  const { root } = fixture();
  const main = g(root, "rev-parse", "--abbrev-ref", "HEAD");
  g(root, "checkout", "-q", "-b", "lane");
  fs.writeFileSync(path.join(root, "src/planner.js"), "v2\n");
  fs.writeFileSync(path.join(root, ".agents/skills/formal-demo/coverage.txt"), `sync ${g(root, "rev-parse", "--short", "HEAD")}\nsrc/planner.js\n`);
  g(root, "commit", "-qam", "planner v2 with re-sync");
  g(root, "checkout", "-q", main);
  fs.writeFileSync(path.join(root, "README.md"), "x\n");
  g(root, "add", "-A");
  g(root, "commit", "-qm", "unrelated");
  g(root, "merge", "-q", "--no-edit", "lane");
  assert.deepEqual(checkAll(root), []);
});

// Review tombstone-m silent green 2: X..HEAD hides every commit reachable from X, so a sync on another branch hides drift.
test("a sync commit that is not an ancestor of HEAD fails", () => {
  const { root } = fixture();
  const cov = ".agents/skills/formal-demo/coverage.txt";
  fs.writeFileSync(path.join(root, "src/planner.js"), "v2\n");
  g(root, "commit", "-qam", "planner v2, no re-sync");
  const main = g(root, "rev-parse", "--abbrev-ref", "HEAD");
  g(root, "checkout", "-q", "-b", "side");
  // the side commit holds code HEAD never had; a side commit with HEAD's code would attest to it (see the rebase tests).
  // Both commits share an author date, as an amend would, so only "the commit changes no covered file" refuses it.
  const sameAuthorDate = (...a) => execFileSync("git", a, { cwd: root, env: { ...process.env, GIT_AUTHOR_DATE: "2026-11-29T10:00:00Z" } });
  fs.writeFileSync(path.join(root, "src/planner.js"), "side\n");
  fs.writeFileSync(path.join(root, "README.md"), "side\n");
  g(root, "add", "-A");
  sameAuthorDate("commit", "-qm", "side");
  const side = g(root, "rev-parse", "--short", "HEAD");
  g(root, "checkout", "-q", main);
  fs.writeFileSync(path.join(root, cov), `sync ${side}\nsrc/planner.js\n`);
  sameAuthorDate("commit", "-qam", "point sync at the side branch");
  const problems = checkAll(root);
  assert.equal(problems.length, 1);
  assert.match(problems[0], /sync commit [0-9a-f]+ is not an ancestor of HEAD/);
});

// Review tombstone-m silent green 3: any edit of the sync line counted as a re-sync.
test("a sync line that names no newer ancestor is not a re-sync, in both modes", () => {
  for (const pick of ["same commit, longer", "older commit", "not a commit"]) {
    const { root, sync } = fixture();
    const cov = ".agents/skills/formal-demo/coverage.txt";
    fs.writeFileSync(path.join(root, "src/planner.js"), "v2\n");
    const value = {
      "same commit, longer": g(root, "rev-parse", sync),
      "older commit": g(root, "rev-parse", "--short", `${sync}`),
      "not a commit": g(root, "rev-parse", "HEAD:src"),
    }[pick];
    if (pick === "older commit") {
      // move the line forward once, honestly, so the edit under test moves it back
      fs.writeFileSync(path.join(root, cov), `sync ${g(root, "rev-parse", "--short", "HEAD")}\nsrc/planner.js\n`);
      g(root, "commit", "-qam", "planner v2 with re-sync");
      fs.writeFileSync(path.join(root, "src/planner.js"), "v3\n");
    }
    fs.writeFileSync(path.join(root, cov), `sync ${value}\nsrc/planner.js\n`);
    g(root, "add", "-A");
    assert.match(checkStaged(root, ["src/planner.js", cov])[0] || "", /not re-synced in this commit/, pick);
    g(root, "commit", "-qm", `planner edit, sync line: ${pick}`);
    assert.ok(checkAll(root).length > 0, pick);
  }
});

// Review tombstone-m silent green 4: --staged read the covered-file list from the working tree.
test("staged: the covered-file list comes from the index, not the working tree", () => {
  const { root } = fixture();
  const cov = ".agents/skills/formal-demo/coverage.txt";
  const { sync } = parseCoverage(fs.readFileSync(path.join(root, cov), "utf8"));
  fs.writeFileSync(path.join(root, "src/planner.js"), "v2\n");
  g(root, "add", "src/planner.js");
  fs.writeFileSync(path.join(root, cov), `sync ${sync}\n# planner.js dropped, not staged\nsrc/other.js\n`);
  assert.match(checkStaged(root, ["src/planner.js"])[0] || "", /src\/planner\.js is covered by the formal-demo formal model/);
});

// Attack pass adv-formal-sync-2 F1, F2: a step-by-step "newer ancestor" rule let a re-sync forgive what an earlier commit
// had undone (sync moved back, or the sync line unreadable in the parent). A re-sync names exactly its parent.
test("a re-sync names exactly the parent commit, in both modes", () => {
  for (const pick of ["moved back, then forward", "unreadable, then restored"]) {
    const { root, sync } = fixture();
    const cov = ".agents/skills/formal-demo/coverage.txt";
    const write = (line) => fs.writeFileSync(path.join(root, cov), `${line}\nsrc/planner.js\n`);
    write(`sync ${g(root, "rev-parse", "--short", "HEAD")}`);
    fs.writeFileSync(path.join(root, "src/planner.js"), "v2\n");
    g(root, "commit", "-qam", "planner v2 with re-sync");
    const synced = g(root, "rev-parse", "--short", "HEAD~1");
    // "z" is never hex, so the line always changes and never parses (an upper-case copy of an all-digit sha did not change)
    write(pick === "moved back, then forward" ? `sync ${sync}` : `sync ${synced}z`);
    g(root, "commit", "-qam", "undo the sync line");
    fs.writeFileSync(path.join(root, "src/planner.js"), "v3\n");
    write(`sync ${synced}`);
    g(root, "add", "-A");
    assert.match(checkStaged(root, ["src/planner.js", cov])[0] || "", /not re-synced in this commit/, pick);
    g(root, "commit", "-qm", "planner v3, sync line back to the old value");
    assert.match(checkAll(root)[0] || "", /made under this check[\s\S]*planner v3/, pick);
  }
});

// Attack pass F3: a merge that takes the code from one side and the model from the other joins two unchecked halves.
test("a merge that joins one side's code with the other side's model is drift", () => {
  const { root } = fixture();
  const cov = ".agents/skills/formal-demo/coverage.txt";
  const model = ".agents/skills/formal-demo/Model.tla";
  fs.writeFileSync(path.join(root, model), "m1\n");
  g(root, "add", "-A");
  g(root, "commit", "-qm", "model m1");
  const fork = g(root, "rev-parse", "HEAD");
  const main = g(root, "rev-parse", "--abbrev-ref", "HEAD");
  const lane = (file, text) => {
    fs.writeFileSync(path.join(root, file), text);
    fs.writeFileSync(path.join(root, cov), `sync ${g(root, "rev-parse", "--short", "HEAD")}\nsrc/planner.js\n`);
    g(root, "commit", "-qam", `${file} with re-sync`);
  };
  lane("src/planner.js", "code A\n");
  g(root, "checkout", "-q", "-b", "lane", fork);
  lane(model, "model B\n");
  g(root, "checkout", "-q", main);
  g(root, "merge", "-q", "--no-edit", "lane");
  assert.match(checkAll(root)[0] || "", /made under this check[\s\S]*Merge branch 'lane'/);
});

// Attack pass F4: rev-parse resolves a ref before a short object name, so a branch named like the sync sha replaced it.
test("a branch named like the short sync sha does not replace the sync commit", () => {
  const { root, sync } = fixture();
  fs.writeFileSync(path.join(root, "src/planner.js"), "v2\n");
  g(root, "commit", "-qam", "planner v2, no re-sync");
  g(root, "branch", sync, "HEAD");
  assert.match(checkAll(root)[0] || "", /planner v2/);
});

// Attack pass F5: rebase --committer-date-is-author-date keeps an old committer date, so the old joined merges are named
// by sha, and a joined merge with any date counts as made under the check.
test("a joined merge with an old date is still made under the check", () => {
  const { root } = fixture();
  const cov = ".agents/skills/formal-demo/coverage.txt";
  fs.writeFileSync(path.join(root, "src/other.js"), "o1\n");
  fs.writeFileSync(path.join(root, cov), `sync ${g(root, "rev-parse", "--short", "HEAD")}\nsrc/planner.js\nsrc/other.js\n`);
  g(root, "add", "-A");
  g(root, "commit", "-qm", "cover other.js");
  const fork = g(root, "rev-parse", "HEAD");
  const main = g(root, "rev-parse", "--abbrev-ref", "HEAD");
  const lane = (file, text) => {
    fs.writeFileSync(path.join(root, file), text);
    fs.writeFileSync(path.join(root, cov), `sync ${g(root, "rev-parse", "--short", "HEAD")}\nsrc/planner.js\nsrc/other.js\n`);
    g(root, "commit", "-qam", `${file} with re-sync`);
  };
  lane("src/planner.js", "v2\n");
  g(root, "checkout", "-q", "-b", "lane", fork);
  lane("src/other.js", "o2\n");
  g(root, "checkout", "-q", main);
  gOld(root, "merge", "-q", "--no-edit", "lane");
  baseline(root, { "formal-demo": { reason: "old lag" } });
  assert.match(checkAll(root)[0] || "", /made under this check[\s\S]*Merge branch 'lane'/);
});

// Attack pass 07: the staged list held only the paths the new side has, so a git mv of a covered file passed --staged.
test("staged: moving a covered file away needs a re-sync", () => {
  const { root } = fixture();
  g(root, "mv", "src/planner.js", "src/planner2.js");
  assert.match(main(["--staged"], root) === 1 ? "red" : "green", /red/);
});

// Attack pass adv-formal-sync-3 N2: a rebase onto a base that changed no covered file or model keeps the re-sync true, though its sync is no longer
// the parent. The commit is forgiven when its sync commit and its parent hold the same covered files and model.
test("a re-synced commit rebased onto a base with no covered change passes; onto a covered change it fails", () => {
  for (const covered of [false, true]) {
    const { root } = fixture();
    const cov = ".agents/skills/formal-demo/coverage.txt";
    const main = g(root, "rev-parse", "--abbrev-ref", "HEAD");
    g(root, "checkout", "-q", "-b", "lane");
    fs.writeFileSync(path.join(root, "src/planner.js"), "lane\n");
    fs.writeFileSync(path.join(root, cov), `sync ${g(root, "rev-parse", "--short", "HEAD")}\nsrc/planner.js\n`);
    g(root, "commit", "-qam", "lane edits the planner with re-sync");
    g(root, "checkout", "-q", main);
    fs.writeFileSync(path.join(root, covered ? ".agents/skills/formal-demo/Model.tla" : "README.md"), "main\n");
    g(root, "add", "-A");
    g(root, "commit", "-qm", "main moves on");
    g(root, "checkout", "-q", "lane");
    g(root, "rebase", "-q", main);
    if (covered) assert.match(checkAll(root)[0] || "", /lane edits the planner/);
    else assert.deepEqual(checkAll(root), []);
  }
});

// Review formal-sync-sg finding 1: a lane whose covered commit re-syncs to an earlier lane commit, as --staged asks. A
// rebase or cherry-pick rewrites that commit, so the sync names the old copy, which HEAD does not hold.
function twoCommitLane() {
  const { root } = fixture();
  const cov = ".agents/skills/formal-demo/coverage.txt";
  const main = g(root, "rev-parse", "--abbrev-ref", "HEAD");
  g(root, "checkout", "-q", "-b", "lane");
  fs.writeFileSync(path.join(root, "docs.md"), "lane docs\n");
  g(root, "add", "-A");
  g(root, "commit", "-qm", "lane docs");
  fs.writeFileSync(path.join(root, "src/planner.js"), "lane\n");
  fs.writeFileSync(path.join(root, cov), `sync ${g(root, "rev-parse", "--short", "HEAD")}\nsrc/planner.js\n`);
  g(root, "add", "-A");
  assert.deepEqual(checkStaged(root, ["src/planner.js", cov]), []);
  g(root, "commit", "-qm", "lane edits the planner with re-sync");
  return { root, cov, main, mainMovesOn: (covered) => {
    g(root, "checkout", "-q", main);
    fs.writeFileSync(path.join(root, covered ? ".agents/skills/formal-demo/Model.tla" : "README.md"), "main\n");
    g(root, "add", "-A");
    g(root, "commit", "-qm", "main moves on");
  } };
}

test("a two-commit lane rebased onto a base with no covered change passes; onto a covered change it fails", () => {
  for (const covered of [false, true]) {
    const { root, mainMovesOn, main } = twoCommitLane();
    mainMovesOn(covered);
    g(root, "checkout", "-q", "lane");
    g(root, "rebase", "-q", main);
    if (covered) assert.match(checkAll(root)[0] || "", /is not an ancestor of HEAD/);
    else assert.deepEqual(checkAll(root), []);
  }
});

test("a two-commit lane cherry-picked onto a base with no covered change passes; onto a covered change it fails", () => {
  for (const covered of [false, true]) {
    const { root, mainMovesOn, main } = twoCommitLane();
    mainMovesOn(covered);
    g(root, "cherry-pick", `${main}..lane`);
    if (covered) assert.match(checkAll(root)[0] || "", /is not an ancestor of HEAD/);
    else assert.deepEqual(checkAll(root), []);
  }
});

// Review formal-sync-sg finding 2 and attack pass 2 N1: an amend that adds a covered edit. --staged asks for sync = HEAD,
// which is the commit being replaced, so after the amend the sync names a commit on the same parent.
test("an amend that follows the Fix text passes in both modes, for a plain commit and for a re-synced one", () => {
  for (const first of ["plain", "re-synced"]) {
    const { root } = fixture();
    const cov = ".agents/skills/formal-demo/coverage.txt";
    const write = (sync) => fs.writeFileSync(path.join(root, cov), `sync ${sync}\nsrc/planner.js\n`);
    if (first === "plain") fs.writeFileSync(path.join(root, "README.md"), "readme\n");
    else {
      fs.writeFileSync(path.join(root, "src/planner.js"), "v2\n");
      write(g(root, "rev-parse", "--short", "HEAD"));
    }
    g(root, "add", "-A");
    g(root, "commit", "-qm", `${first} commit`);
    fs.writeFileSync(path.join(root, "src/planner.js"), "forgot this\n");
    write(g(root, "rev-parse", "--short", "HEAD"));
    g(root, "add", "-A");
    assert.deepEqual(checkStaged(root, ["src/planner.js", cov]), [], first);
    g(root, "commit", "-q", "--amend", "--no-edit");
    assert.deepEqual(checkAll(root), [], first);
    fs.writeFileSync(path.join(root, "src/planner.js"), "later, no re-sync\n");
    g(root, "commit", "-qam", "later planner edit");
    assert.match(checkAll(root)[0] || "", /made under this check[\s\S]*later planner edit/, first);
  }
});

// Attack pass 3 finding 1: the merge that lands a rewritten lane, or brings main into it, carries the sync line from a parent.
test("a rebased two-commit lane stays green when main is merged into it and when it lands with --no-ff", () => {
  for (const merge of ["main into the lane", "the lane into main"]) {
    const { root, mainMovesOn, main } = twoCommitLane();
    mainMovesOn(false);
    g(root, "checkout", "-q", "lane");
    g(root, "rebase", "-q", main);
    if (merge === "main into the lane") {
      g(root, "checkout", "-q", main);
      fs.writeFileSync(path.join(root, "README.md"), "main again\n");
      g(root, "commit", "-qam", "main moves on again");
      g(root, "checkout", "-q", "lane");
      g(root, "merge", "-q", "--no-edit", main);
    } else {
      g(root, "checkout", "-q", main);
      g(root, "merge", "-q", "--no-ff", "--no-edit", "lane");
    }
    assert.deepEqual(checkAll(root), [], merge);
    fs.writeFileSync(path.join(root, "src/planner.js"), "later, no re-sync\n");
    g(root, "commit", "-qam", "later planner edit");
    assert.match(checkAll(root)[0] || "", /made under this check[\s\S]*later planner edit/, merge);
  }
});

// Attack pass 3 finding 3: an amend keeps the author date; a lane on the same fork that copies an amended lane's
// coverage.txt does not, and its code was never modelled.
test("a sync that names another lane's commit on the same parent is not an amend", () => {
  const { root } = fixture();
  const cov = ".agents/skills/formal-demo/coverage.txt";
  const at = (date, ...a) => execFileSync("git", a, { cwd: root, encoding: "utf8", env: { ...process.env, GIT_AUTHOR_DATE: date } });
  const fork = g(root, "rev-parse", "HEAD");
  const main = g(root, "rev-parse", "--abbrev-ref", "HEAD");
  fs.writeFileSync(path.join(root, "src/planner.js"), "A v1\n");
  fs.writeFileSync(path.join(root, cov), `sync ${g(root, "rev-parse", "--short", "HEAD")}\nsrc/planner.js\n`);
  at("2026-11-29T10:00:00Z", "commit", "-qam", "A planner with re-sync");
  fs.writeFileSync(path.join(root, "src/planner.js"), "A v2\n");
  fs.writeFileSync(path.join(root, cov), `sync ${g(root, "rev-parse", "--short", "HEAD")}\nsrc/planner.js\n`);
  g(root, "commit", "-qa", "--amend", "--no-edit");
  assert.deepEqual(checkAll(root), []);
  g(root, "checkout", "-q", "-b", "laneB", fork);
  fs.writeFileSync(path.join(root, "src/planner.js"), "B, never modelled\n");
  g(root, "checkout", main, "--", cov);
  g(root, "add", "-A");
  at("2026-11-29T11:00:00Z", "commit", "-qm", "B planner, coverage.txt copied from lane A");
  assert.match(checkAll(root)[0] || "", /is not an ancestor of HEAD/);
});

// N3: the model is more than .tla and .cfg (expected.txt, mutations.txt, the runner scripts); only the prose is not.
test("a merge that joins one side's code with the other side's model claims is drift; a SKILL.md edit is not model", () => {
  for (const file of ["expected.txt", "SKILL.md"]) {
    const { root } = fixture();
    const cov = ".agents/skills/formal-demo/coverage.txt";
    const fork = g(root, "rev-parse", "HEAD");
    const main = g(root, "rev-parse", "--abbrev-ref", "HEAD");
    fs.writeFileSync(path.join(root, "src/planner.js"), "code A\n");
    fs.writeFileSync(path.join(root, cov), `sync ${g(root, "rev-parse", "--short", "HEAD")}\nsrc/planner.js\n`);
    g(root, "commit", "-qam", "code A with re-sync");
    g(root, "checkout", "-q", "-b", "lane", fork);
    fs.writeFileSync(path.join(root, ".agents/skills/formal-demo", file), "B\n");
    g(root, "add", "-A");
    g(root, "commit", "-qm", `${file} B`);
    g(root, "checkout", "-q", main);
    g(root, "merge", "-q", "--no-edit", "lane");
    if (file === "SKILL.md") assert.deepEqual(checkAll(root), []);
    else assert.match(checkAll(root)[0] || "", /Merge branch 'lane'/);
  }
});

// N4: a coverage.txt removed from the index only (git rm --cached) still covers the files HEAD's copy lists.
test("staged: a covered edit with coverage.txt removed from the index fails", () => {
  const { root } = fixture();
  fs.writeFileSync(path.join(root, "src/planner.js"), "v2\n");
  g(root, "add", "src/planner.js");
  g(root, "rm", "-q", "--cached", ".agents/skills/formal-demo/coverage.txt");
  assert.match(checkStaged(root, ["src/planner.js", ".agents/skills/formal-demo/coverage.txt"])[0] || "", /not re-synced/);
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
  // Pinned to the historical sync sha: the live coverage.txt moves on each re-sync, and this test is about the old lag.
  const { files } = parseCoverage(fs.readFileSync(path.join(REPO, ".agents/skills/formal-date-scheduler/coverage.txt"), "utf8"));
  const drift = driftCommits(REPO, "5421f22", files);
  assert.ok(drift.some((l) => l.startsWith("79d5d85a")), "79d5d85a must count as drift after 5421f22");
  assert.ok(!guardedCommits(REPO, drift).some((l) => l.startsWith("79d5d85a")), "79d5d85a predates the check");
});

test("today's tree passes with the recorded baseline", { skip: !HAS_HISTORY && "full git history needed" }, () => {
  assert.equal(main(["--all"], REPO), 0);
});
