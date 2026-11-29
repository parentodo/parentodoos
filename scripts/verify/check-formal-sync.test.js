"use strict";
const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { execFileSync } = require("node:child_process");
const test = require("node:test");
const { main, parseCoverage, entryMatcher, check, fingerprints, snapshot, fingerprintOf } = require("./check-formal-sync");

const REPO = path.resolve(__dirname, "../..");
const g = (cwd, ...a) => execFileSync("git", a, { cwd, encoding: "utf8" }).trim();
const SKILL = ".agents/skills/formal-demo";
const COV = `${SKILL}/coverage.txt`;
const all = (root) => check(root, "HEAD");
const staged = (root) => check(root, null);
const put = (root, rel, text) => {
  fs.mkdirSync(path.dirname(path.join(root, rel)), { recursive: true });
  fs.writeFileSync(path.join(root, rel), text);
};
// What the Fix text asks for: the value --fingerprint prints for the index, written into coverage.txt and staged.
function printed(root, skill = "formal-demo") {
  const lines = [];
  const log = console.log;
  console.log = (line) => lines.push(line);
  try {
    assert.equal(main(["--fingerprint", skill], root), 0);
  } finally {
    console.log = log;
  }
  return lines.join("\n");
}
const coverage = (fingerprint, files = ["src/planner.js"]) => `# demo\nfingerprint ${fingerprint}\n${files.join("\n")}\n`;
function resync(root, files = ["src/planner.js"]) {
  g(root, "add", "-A");
  put(root, COV, coverage(fingerprintOf(snapshot(root, null), "formal-demo", files).fingerprint, files));
  g(root, "add", COV);
}
const commit = (root, msg) => {
  g(root, "add", "-A");
  g(root, "commit", "-qm", msg);
};

function fixture() {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), "formal-sync-"));
  g(root, "init", "-q");
  g(root, "config", "user.email", "t@example.com");
  g(root, "config", "user.name", "t");
  put(root, "src/planner.js", "v1\n");
  put(root, `${SKILL}/Model.tla`, "m1\n");
  put(root, `${SKILL}/SKILL.md`, "prose\n");
  resync(root);
  g(root, "commit", "-qm", "planner v1 and its model");
  return root;
}
const branch = (root) => g(root, "rev-parse", "--abbrev-ref", "HEAD");
// Both sides changed coverage.txt, so the merge stops on it; the merge keeps this side's copy.
function mergeKeepingOurCoverage(root, other) {
  try {
    g(root, "merge", "-q", "--no-commit", other);
  } catch {
    // the coverage.txt conflict, resolved below
  }
  g(root, "checkout", "--ours", COV);
}
const notChecked = /formal-demo covered files and model in .* give fingerprint [0-9a-f]{12}, but coverage\.txt records [0-9a-f]{12}, so the model was not re-checked/;

test("parseCoverage reads the fingerprint and skips comments", () => {
  const fp = "a".repeat(64);
  assert.deepEqual(parseCoverage(`# c\nfingerprint ${fp}\n\na.js\nsrc/\n`), { fingerprint: fp, fingerprintLines: 1, files: ["a.js", "src/"] });
  assert.equal(parseCoverage(`fingerprint ${fp}\nfingerprint ${fp}\na.js\n`).fingerprint, null, "two fingerprint lines");
});

test("a coverage entry is a path, a folder ending in / or a glob", () => {
  const m = (entry, p) => entryMatcher(entry)(p);
  assert.ok(m("src/a.js", "src/a.js") && !m("src/a.js", "src/a.jsx"));
  assert.ok(m("src/", "src/deep/a.js") && !m("src/", "srcx/a.js"));
  assert.ok(m("src/*.js", "src/a.js") && !m("src/*.js", "src/deep/a.js"));
  assert.ok(m("src/**/*.js", "src/a.js") && m("src/**/*.js", "src/deep/a.js"));
  assert.ok(m("src/a?.js", "src/ab.js") && !m("src/a.js", "srcXa.js"));
});

test("a fresh model passes", () => {
  const root = fixture();
  assert.deepEqual(all(root), []);
  assert.deepEqual(staged(root), []);
});

test("a covered file that changed without a fingerprint update fails and names the fix", () => {
  const root = fixture();
  put(root, "src/planner.js", "v2\n");
  g(root, "add", "-A");
  assert.match(staged(root)[0] || "", notChecked);
  assert.deepEqual(all(root), [], "--all reads HEAD, not the index");
  g(root, "commit", "-qm", "planner v2");
  const problems = all(root);
  assert.equal(problems.length, 1);
  assert.match(problems[0], notChecked);
  assert.match(problems[0], /in HEAD give/);
  assert.match(problems[0], /Fix: run \/maintain-formal-verification-skill .*--fingerprint formal-demo/);
});

test("staged: a covered file without a fingerprint update fails; following the Fix text passes in both modes", () => {
  const root = fixture();
  put(root, "src/planner.js", "v2\n");
  g(root, "add", "src/planner.js");
  assert.match(staged(root)[0], notChecked);
  // a comment edit in coverage.txt is not an update
  fs.appendFileSync(path.join(root, COV), "# touched\n");
  g(root, "add", COV);
  assert.match(staged(root)[0], notChecked);
  // the Fix text: the value --fingerprint prints, written into the fingerprint line, staged with the change
  const before = fs.readFileSync(path.join(root, COV), "utf8");
  const value = printed(root);
  assert.equal(fs.readFileSync(path.join(root, COV), "utf8"), before, "--fingerprint never writes coverage.txt");
  assert.match(value, /^[0-9a-f]{64}$/);
  put(root, COV, coverage(value));
  g(root, "add", COV);
  assert.deepEqual(staged(root), []);
  g(root, "commit", "-qm", "planner v2 with a re-checked model");
  assert.deepEqual(all(root), []);
});

test("staged: the covered-file list comes from the index, not the working tree", () => {
  const root = fixture();
  put(root, "src/planner.js", "v2\n");
  resync(root);
  put(root, COV, coverage("b".repeat(64)));
  assert.deepEqual(staged(root), [], "an unstaged coverage.txt edit is not checked");
  g(root, "commit", "-qm", "planner v2 with update");
  put(root, "src/planner.js", "v3, not staged\n");
  assert.deepEqual(staged(root), [], "an unstaged code edit is not checked");
  g(root, "add", "src/planner.js");
  assert.match(staged(root)[0] || "", notChecked);
});

test("staged: a covered edit with coverage.txt removed from the index fails", () => {
  const root = fixture();
  put(root, "src/planner.js", "v2\n");
  g(root, "add", "src/planner.js");
  g(root, "rm", "-q", "--cached", COV);
  assert.match(staged(root)[0] || "", /formal-demo has no coverage\.txt in the index/);
});

test("a model change without a fingerprint update fails; prose and coverage.txt comments do not count", () => {
  for (const [file, red] of [[`${SKILL}/Model.tla`, true], [`${SKILL}/expected.txt`, true], [`${SKILL}/run/check.sh`, true], [`${SKILL}/SKILL.md`, false], [`${SKILL}/notes/limits.md`, false]]) {
    const root = fixture();
    put(root, file, "changed\n");
    commit(root, `edit ${file}`);
    if (red) assert.match(all(root)[0] || "", notChecked, file);
    else assert.deepEqual(all(root), [], file);
  }
  const root = fixture();
  fs.appendFileSync(path.join(root, COV), "# a note\n");
  commit(root, "note in coverage.txt");
  assert.deepEqual(all(root), []);
});

test("a new file that matches a covered folder or glob fails until the fingerprint is updated", () => {
  for (const entry of ["src/", "src/*.js", "src/**/*.js"]) {
    const root = fixture();
    resync(root, [entry]);
    g(root, "commit", "-qm", "cover by folder or glob");
    assert.deepEqual(all(root), [], entry);
    put(root, entry === "src/**/*.js" ? "src/deep/new.js" : "src/new.js", "new\n");
    commit(root, "a new covered file");
    assert.match(all(root)[0] || "", notChecked, entry);
  }
});

test("a covered file that was moved fails", () => {
  const root = fixture();
  g(root, "mv", "src/planner.js", "src/planner2.js");
  assert.ok(staged(root).some((p) => /covers "src\/planner\.js", which matches no file in the index/.test(p)));
  g(root, "commit", "-qm", "move");
  assert.ok(all(root).some((p) => /covers "src\/planner\.js", which matches no file in HEAD/.test(p)));
});

test("an entry that is not a path, folder or glob, an old sync line, or two fingerprint lines fail", () => {
  const fp = fingerprints(fixture())["formal-demo"];
  for (const text of [`fingerprint ${fp}\n./src/planner.js\n`, `fingerprint ${fp}\nsrc/planner.js # the planner\n`, `sync abc1234\nsrc/planner.js\n`, `fingerprint ${fp}\nfingerprint ${fp}\nsrc/planner.js\n`, `fingerprint ${fp.toUpperCase()}\nsrc/planner.js\n`]) {
    const root = fixture();
    put(root, COV, text);
    commit(root, "odd coverage.txt");
    assert.ok(all(root).length > 0, text);
  }
});

test("file bytes git does not store do not count: a CRLF checkout and a mode change pass", () => {
  const root = fixture();
  put(root, ".gitattributes", "*.js text=auto eol=crlf\n");
  commit(root, "attributes");
  fs.rmSync(path.join(root, "src/planner.js"));
  g(root, "checkout", "--", "src/planner.js");
  assert.equal(fs.readFileSync(path.join(root, "src/planner.js"), "utf8"), "v1\r\n");
  fs.chmodSync(path.join(root, "src/planner.js"), 0o755);
  g(root, "add", "-A");
  assert.deepEqual(staged(root), []);
  g(root, "commit", "-qm", "mode change");
  assert.deepEqual(all(root), []);
});

// Review tombstone-m silent green 1 (the name is kept from round 1): a merge joins content no model run has seen.
test("a merge that joins covered changes from both sides is drift until a later commit re-syncs; a hand edit inside the merge is drift", () => {
  for (const handEdit of [false, true]) {
    const root = fixture();
    put(root, "src/other.js", "o1\n");
    resync(root, ["src/planner.js", "src/other.js"]);
    g(root, "commit", "-qm", "cover other.js");
    const main = branch(root);
    g(root, "checkout", "-q", "-b", "lane");
    put(root, "src/planner.js", "lane\n");
    resync(root, ["src/planner.js", "src/other.js"]);
    g(root, "commit", "-qm", "lane planner, re-checked");
    g(root, "checkout", "-q", main);
    put(root, "src/other.js", "main\n");
    resync(root, ["src/planner.js", "src/other.js"]);
    g(root, "commit", "-qm", "main other.js, re-checked");
    mergeKeepingOurCoverage(root, "lane");
    if (handEdit) put(root, "src/planner.js", "lane, edited in the merge\n");
    g(root, "add", "-A");
    g(root, "commit", "-qm", "Merge branch 'lane'");
    assert.match(all(root)[0] || "", notChecked, `hand edit: ${handEdit}`);
    resync(root, ["src/planner.js", "src/other.js"]);
    g(root, "commit", "-qm", "re-check the joined code");
    assert.deepEqual(all(root), [], `hand edit: ${handEdit}`);
  }
});

test("a merge that brings covered changes from one side only needs no re-sync", () => {
  const root = fixture();
  const main = branch(root);
  g(root, "checkout", "-q", "-b", "lane");
  put(root, "src/planner.js", "lane\n");
  resync(root);
  g(root, "commit", "-qm", "lane planner, re-checked");
  g(root, "checkout", "-q", main);
  put(root, "README.md", "main\n");
  commit(root, "main docs");
  g(root, "merge", "-q", "--no-edit", "lane");
  assert.deepEqual(all(root), []);
});

test("a merge that joins one side's code with the other side's model is drift", () => {
  const root = fixture();
  const main = branch(root);
  g(root, "checkout", "-q", "-b", "lane");
  put(root, `${SKILL}/Model.tla`, "model B\n");
  resync(root);
  g(root, "commit", "-qm", "model B, re-checked");
  g(root, "checkout", "-q", main);
  put(root, "src/planner.js", "code A\n");
  resync(root);
  g(root, "commit", "-qm", "code A, re-checked");
  mergeKeepingOurCoverage(root, "lane");
  g(root, "add", "-A");
  g(root, "commit", "-qm", "Merge branch 'lane'");
  assert.match(all(root)[0] || "", notChecked);
});

// Review formal-sync-sg findings 1 and 2, attack pass 2 N1 and N2, attack3 finding 2, attack4 34: only content counts,
// so every rewrite that keeps it passes, in the clone that made it and in any other.
function lane({ resyncFirst = false } = {}) {
  const root = fixture();
  const main = branch(root);
  g(root, "checkout", "-q", "-b", "lane");
  put(root, "docs.md", "lane docs\n");
  if (resyncFirst) {
    put(root, "src/planner.js", "lane 1\n");
    resync(root);
  }
  commit(root, "lane first commit");
  put(root, "src/planner.js", "lane 2\n");
  resync(root);
  g(root, "commit", "-qm", "lane planner, re-checked");
  const mainMovesOn = (covered) => {
    g(root, "checkout", "-q", main);
    put(root, covered ? `${SKILL}/Model.tla` : "README.md", "main moved\n");
    if (covered) resync(root);
    commit(root, "main moves on");
  };
  return { root, main, mainMovesOn };
}

// When both sides changed the fingerprint line, the rewrite stops on coverage.txt; this keeps the lane's copy, so the
// joined content still needs a new fingerprint.
function rewrite(root, op, ...args) {
  try {
    g(root, op, ...args);
  } catch {
    g(root, "checkout", "--theirs", COV);
    g(root, "add", COV);
    execFileSync("git", [op, "--continue"], { cwd: root, env: { ...process.env, GIT_EDITOR: "true" } });
  }
}

test("a two-commit lane rebased onto a base with no covered change passes; onto a covered change it fails", () => {
  for (const covered of [false, true]) {
    const { root, main, mainMovesOn } = lane();
    mainMovesOn(covered);
    g(root, "checkout", "-q", "lane");
    rewrite(root, "rebase", "-q", main);
    if (covered) assert.match(all(root)[0] || "", notChecked);
    else assert.deepEqual(all(root), []);
  }
});

test("a two-commit lane cherry-picked onto a base with no covered change passes; onto a covered change it fails", () => {
  for (const covered of [false, true]) {
    const { root, main, mainMovesOn } = lane();
    mainMovesOn(covered);
    rewrite(root, "cherry-pick", `${main}..lane`);
    if (covered) assert.match(all(root)[0] || "", notChecked);
    else assert.deepEqual(all(root), []);
  }
});

test("an amend that follows the Fix text passes in both modes, for a plain commit and for a re-synced one", () => {
  for (const first of ["plain", "re-synced"]) {
    const root = fixture();
    put(root, first === "plain" ? "README.md" : "src/planner.js", "first\n");
    if (first === "re-synced") resync(root);
    commit(root, `${first} commit`);
    put(root, "src/planner.js", "forgot this\n");
    resync(root);
    assert.deepEqual(staged(root), [], first);
    g(root, "commit", "-q", "--amend", "--no-edit", "--reset-author");
    assert.deepEqual(all(root), [], first);
    // an amend that adds a covered edit and leaves the fingerprint alone (attack3 finding 5)
    put(root, "src/planner.js", "amended in, not re-checked\n");
    g(root, "add", "-A");
    g(root, "commit", "-q", "--amend", "--no-edit");
    assert.match(all(root)[0] || "", notChecked, first);
  }
});

test("rewrites that keep the content pass: amend then rebase, fixup and autosquash, squash of two re-checked commits", () => {
  const editor = { ...process.env, GIT_SEQUENCE_EDITOR: "sed -i -e '2s/^pick/squash/'", GIT_EDITOR: "true" };
  for (const flow of ["amend then rebase", "fixup", "squash"]) {
    const { root, main, mainMovesOn } = lane({ resyncFirst: true });
    if (flow === "amend then rebase") {
      put(root, "src/planner.js", "lane 2, amended\n");
      resync(root);
      g(root, "commit", "-q", "--amend", "--no-edit");
    }
    if (flow === "fixup") {
      put(root, "src/planner.js", "lane 2, fixed\n");
      resync(root);
      g(root, "commit", "-q", "--fixup", "HEAD");
    }
    mainMovesOn(false);
    g(root, "checkout", "-q", "lane");
    if (flow === "squash") execFileSync("git", ["rebase", "-q", "-i", main], { cwd: root, env: editor });
    else execFileSync("git", ["rebase", "-q", "-i", "--autosquash", main], { cwd: root, env: { ...process.env, GIT_SEQUENCE_EDITOR: "true" } });
    assert.deepEqual(all(root), [], flow);
  }
});

test("after a rewrite, a fresh clone and a gc that drops the old commits still pass", () => {
  for (const flow of ["amend", "rebase"]) {
    const { root, main, mainMovesOn } = lane();
    if (flow === "amend") {
      put(root, "src/planner.js", "lane 2, amended\n");
      resync(root);
      g(root, "commit", "-q", "--amend", "--no-edit");
    } else {
      mainMovesOn(false);
      g(root, "checkout", "-q", "lane");
      g(root, "rebase", "-q", main);
    }
    g(root, "checkout", "-q", main);
    g(root, "merge", "-q", "--no-ff", "--no-edit", "lane");
    assert.deepEqual(all(root), [], flow);
    const clone = fs.mkdtempSync(path.join(os.tmpdir(), "formal-sync-clone-"));
    g(clone, "clone", "-q", "--no-local", "--single-branch", "-b", main, root, ".");
    assert.deepEqual(all(clone), [], `${flow}: fresh clone`);
    g(root, "branch", "-q", "-D", "lane");
    g(root, "reflog", "expire", "--expire=now", "--all");
    g(root, "gc", "-q", "--prune=now");
    assert.deepEqual(all(root), [], `${flow}: after gc`);
  }
});

test("an entry for a model that no longer lags must be deleted", () => {
  const root = fixture();
  put(root, "scripts/verify/formal-sync-baseline.json", JSON.stringify({ "formal-demo": { reason: "old lag", fingerprint: "c".repeat(64) } }));
  commit(root, "baseline");
  assert.match(all(root)[0], /no longer lags .*Fix: delete the "formal-demo" entry/);
});

test("a lagging model passes only with a reason and its frozen fingerprint; a further change fails", () => {
  const root = fixture();
  put(root, "src/planner.js", "v2, the model lags\n");
  commit(root, "planner v2");
  assert.match(all(root)[0], notChecked);
  const lagging = fingerprints(root, "HEAD")["formal-demo"];
  const record = (entry) => {
    put(root, "scripts/verify/formal-sync-baseline.json", JSON.stringify({ "formal-demo": entry }));
    commit(root, "baseline");
  };
  record({ reason: "", fingerprint: lagging });
  assert.match(all(root)[0], /records a lag .* with no reason/, "an empty reason is no reason");
  record({ reason: "old lag" });
  assert.match(all(root)[0], notChecked, "a reason without the frozen fingerprint");
  record({ reason: "old lag", fingerprint: lagging });
  assert.deepEqual(all(root), []);
  put(root, "src/planner.js", "v3\n");
  commit(root, "planner v3 on a lagging model");
  assert.match(all(root)[0], /records a lag of this model for fingerprint [0-9a-f]{12}, and the content changed since/);
});

test("a skill with no coverage.txt fails", () => {
  const root = fixture();
  g(root, "rm", "-q", COV);
  g(root, "commit", "-qm", "drop coverage.txt");
  assert.match(all(root)[0], /formal-demo has no coverage\.txt in HEAD/);
});

test("--fingerprint prints one value per named skill and refuses an unknown skill", () => {
  const root = fixture();
  const value = printed(root);
  assert.equal(value, fingerprints(root)["formal-demo"]);
  assert.equal(main(["--fingerprint", "formal-nope"], root), 1);
});

// Past mistake: after 5421f22 the shift planner and selection code changed in 35 commits and the model was never re-run.
// The first of them is 79d5d85a (docs: fix the two stale pointers the final review found).
const HAS_HISTORY = (() => {
  try {
    g(REPO, "cat-file", "-e", "79d5d85a^{commit}");
    return true;
  } catch {
    return false;
  }
})();

test("real history: the drift that went unnoticed is detected", { skip: !HAS_HISTORY && "full git history needed" }, () => {
  const { files } = parseCoverage(fs.readFileSync(path.join(REPO, ".agents/skills/formal-date-scheduler/coverage.txt"), "utf8"));
  const at = (rev) => fingerprintOf(snapshot(REPO, rev), "formal-date-scheduler", files).fingerprint;
  assert.notEqual(at("79d5d85a"), at("79d5d85a^"), "79d5d85a changed the formal-date-scheduler fingerprint");
});

test("today's tree passes with the recorded baseline", { skip: !HAS_HISTORY && "full git history needed" }, () => {
  assert.equal(main(["--all"], REPO), 0);
});
