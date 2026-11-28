const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const test = require("node:test");

const { compare, parseRenames } = require("./check-split-equivalence.js");

const SCRIPT = path.join(__dirname, "check-split-equivalence.js");
const A = "scripts/a.test.js";
const renameBase = { [A]: 'test("old name", () => {});\ntest("keep", () => {});' };
const entry = (over = {}) => ({ file: A, from: "js: old name", to: "js: new name", reason: "flaky bound removed", commit: "abc1234", ...over });

// split-eq-v2 (train-1 review follow-up, 2026-11-26): names are counted, and a test of a removed feature has its own entry.
const B = "scripts/b.test.js";
const C = "scripts/c.test.js";

test("a name in two files with one copy dropped is reported, though the name still exists", () => {
  const base = { [A]: 'test("x", () => {});', [B]: 'test("x", () => {});' };
  const head = { [A]: 'test("x", () => {});', [B]: "" };
  const result = compare(base, head, []);
  assert.deepEqual(result.missing.map((m) => [m.name, m.file, m.base, m.head]), [["js: x", B, 2, 1]]);
});

test("renaming one of two copies is accepted, and the entry is not stale while the other copy remains", () => {
  const base = { [A]: 'test("x", () => {});', [B]: 'test("x", () => {});' };
  const head = { [A]: 'test("x", () => {});', [B]: 'test("y", () => {});' };
  const result = compare(base, head, [entry({ file: B, from: "js: x", to: "js: y" })]);
  assert.deepEqual(result.missing, []);
  assert.deepEqual(result.renameErrors, []);
});

test("a rename into a name base has is accepted when the head has that name once more", () => {
  const base = { [B]: 'test("x", () => {});', [C]: 'test("y", () => {});' };
  const head = { [B]: 'test("y", () => {});', [C]: 'test("y", () => {});' };
  const result = compare(base, head, [entry({ file: B, from: "js: x", to: "js: y" })]);
  assert.deepEqual(result.missing, []);
  assert.deepEqual(result.renameErrors, []);
  const lost = compare(base, { [B]: 'test("y", () => {});', [C]: "" }, [entry({ file: B, from: "js: x", to: "js: y" })]);
  assert.deepEqual(lost.missing.map((m) => m.name), ["js: x"]);
  assert.match(lost.renameErrors[0], /head needs 2/);
});

const removedEntry = (over = {}) => ({ file: A, from: "js: old name", removed: true, reason: "the ATT feature is gone", commit: "abc1234", ...over });
const removedHead = { [A]: 'test("keep", () => {});' };

test("a removed-feature entry excuses its test only when its commit is in the range and deletes it", () => {
  const ok = compare(renameBase, removedHead, [removedEntry()], { commitInRange: () => true });
  assert.deepEqual(ok.missing, []);
  assert.deepEqual(ok.renameErrors, []);
  assert.deepEqual(ok.removedUsed.map((e) => e.from), ["js: old name"]);
  const out = compare(renameBase, removedHead, [removedEntry()], { commitInRange: () => false });
  assert.deepEqual(out.missing.map((m) => m.name), ["js: old name"]);
  assert.match(out.renameErrors[0], /removed-feature entry 'js: old name' \(scripts\/a\.test\.js\): "commit" 'abc1234' is not a commit of this change that removes the test/);
});

test("a self check refuses every removed-feature entry it would use", () => {
  const result = compare(renameBase, removedHead, [removedEntry()], { self: true, commitInRange: () => true });
  assert.deepEqual(result.missing.map((m) => m.name), ["js: old name"]);
  assert.match(result.renameErrors[0], /a test of a removed feature needs an independent receipt/);
});

test("parseRenames: a removed-feature entry needs removed: true, file, from, reason and commit, and no to", () => {
  assert.deepEqual(parseRenames(JSON.stringify([removedEntry()])).errors, []);
  const { reason, ...noReason } = removedEntry();
  assert.equal(parseRenames(JSON.stringify([noReason])).errors.length, 1);
  assert.equal(parseRenames(JSON.stringify([removedEntry({ reason: " " })])).errors.length, 1);
  assert.equal(parseRenames(JSON.stringify([removedEntry({ removed: "yes" })])).errors.length, 1);
  assert.equal(parseRenames(JSON.stringify([removedEntry({ to: "js: new name" })])).errors.length, 1);
  assert.equal(parseRenames(JSON.stringify([removedEntry({ commit: "HEAD~1" })])).errors.length, 1);
});

test("the CLI accepts a removed-feature entry whose commit deletes the test, and refuses it with --self or a wrong commit", () => {
  const repo = fs.mkdtempSync(path.join(os.tmpdir(), "split-eq-removed-"));
  try {
    const env = { ...process.env, GIT_CONFIG_GLOBAL: "/dev/null", GIT_CONFIG_NOSYSTEM: "1",
      GIT_AUTHOR_NAME: "t", GIT_AUTHOR_EMAIL: "t@e.test", GIT_COMMITTER_NAME: "t", GIT_COMMITTER_EMAIL: "t@e.test" };
    const sh = (...args) => spawnSync("git", args, { cwd: repo, encoding: "utf8", env }).stdout.trim();
    const run = (...args) => spawnSync("node", [SCRIPT, ...args], { cwd: repo, encoding: "utf8", env });
    const renames = path.join(repo, "scripts/verify/split-equivalence-renames.json");
    sh("init", "-q", "-b", "main");
    fs.mkdirSync(path.dirname(renames), { recursive: true });
    fs.writeFileSync(path.join(repo, A), 'test("old name", () => {});\ntest("keep", () => {});\n');
    sh("add", "-A"); sh("commit", "-q", "-m", "base");
    const base = sh("rev-parse", "HEAD");
    fs.writeFileSync(path.join(repo, A), 'test("keep", () => {});\n');
    fs.writeFileSync(renames, JSON.stringify([removedEntry({ commit: "0000000" })]));
    sh("add", "-A"); sh("commit", "-q", "-m", "delete the feature and its test");
    const deleting = sh("rev-parse", "HEAD");
    assert.equal(run(base, "HEAD").status, 1, "a commit that is not a sha excuses nothing");
    fs.writeFileSync(renames, JSON.stringify([removedEntry({ commit: deleting })]));
    sh("add", "-A"); sh("commit", "-q", "-m", "name the deleting commit");
    const ok = run(base, "HEAD");
    assert.equal(ok.status, 0, ok.stdout);
    assert.match(ok.stdout, /1 test\(s\) of a removed feature excused by entries/);
    const self = run("--self", base, "HEAD");
    assert.equal(self.status, 1, self.stdout);
    assert.match(self.stdout, /needs an independent receipt/);
    fs.writeFileSync(renames, JSON.stringify([removedEntry({ commit: base })]));
    sh("add", "-A"); sh("commit", "-q", "-m", "name a commit before the range");
    const before = run(base, "HEAD");
    assert.equal(before.status, 1, before.stdout);
    assert.match(before.stdout, /is not a commit of this change that removes the test/);
  } finally {
    fs.rmSync(repo, { recursive: true, force: true });
  }
});

// Review r1 of split-eq-v2: a second entry on file a excused a copy dropped from file b (P2, P3), and "commit" took
// any revision, so an entry could name its own commit as "HEAD" (P5).
function gitRepo(t) {
  const repo = fs.mkdtempSync(path.join(os.tmpdir(), "split-eq-probe-"));
  t.after(() => fs.rmSync(repo, { recursive: true, force: true }));
  const env = { ...process.env, GIT_CONFIG_GLOBAL: "/dev/null", GIT_CONFIG_NOSYSTEM: "1",
    GIT_AUTHOR_NAME: "t", GIT_AUTHOR_EMAIL: "t@e.test", GIT_COMMITTER_NAME: "t", GIT_COMMITTER_EMAIL: "t@e.test" };
  const sh = (...args) => spawnSync("git", args, { cwd: repo, encoding: "utf8", env }).stdout.trim();
  const put = (file, text) => { fs.mkdirSync(path.dirname(path.join(repo, file)), { recursive: true }); fs.writeFileSync(path.join(repo, file), text); };
  const commit = (message) => { sh("add", "-A"); sh("commit", "-q", "-m", message); return sh("rev-parse", "HEAD"); };
  const run = (...args) => spawnSync("node", [SCRIPT, ...args], { cwd: repo, encoding: "utf8", env });
  sh("init", "-q", "-b", "main");
  return { put, commit, run, stage: () => sh("add", "-A") };
}
const RENAMES = "scripts/verify/split-equivalence-renames.json";
const B2 = "scripts/b.test.js";

test("two entries on file a do not excuse a copy dropped from file b (duplicate removed entry, rename plus removal)", (t) => {
  const removedX = (commit) => ({ file: A, from: "js: x", removed: true, reason: "feature gone", commit });
  const renameX = (commit) => ({ file: A, from: "js: x", to: "js: y", reason: "renamed", commit });
  for (const [label, a, entries] of [
    ["duplicate removed entry", 'test("keep a", () => {});\n', (c) => [removedX(c), removedX(c)]],
    ["rename plus removal", 'test("y", () => {});\n', (c) => [renameX(c), removedX(c)]],
  ]) {
    const r = gitRepo(t);
    r.put(A, 'test("x", () => {});\ntest("keep a", () => {});\n');
    r.put(B2, 'test("x", () => {});\ntest("keep b", () => {});\n');
    const base = r.commit("base");
    r.put(A, a);
    r.put(RENAMES, "[]");
    const changed = r.commit("change a");
    r.put(B2, 'test("keep b", () => {});\n');
    r.put(RENAMES, JSON.stringify(entries(changed)));
    r.commit("drop b's copy");
    const result = r.run(base, "HEAD");
    assert.equal(result.status, 1, `${label}: ${result.stdout}`);
    assert.match(result.stdout, /test 'js: x'/, label);
  }
});

test("a removed-feature entry needs a hex sha: HEAD cannot name the deleting commit itself", (t) => {
  const r = gitRepo(t);
  r.put(A, 'test("x", () => {});\ntest("keep", () => {});\n');
  const base = r.commit("base");
  r.put(A, 'test("keep", () => {});\n');
  r.put(RENAMES, JSON.stringify([{ file: A, from: "js: x", removed: true, reason: "feature gone", commit: "HEAD" }]));
  r.commit("delete x and name HEAD");
  const result = r.run(base, "HEAD");
  assert.equal(result.status, 1, result.stdout);
  assert.match(result.stdout, /needs "commit" as a 7-40 digit hex sha, not 'HEAD'/);
});

test("two entries for the two copies one file loses are accepted; a third copy lost elsewhere stays red", () => {
  const base = { [A]: 'test("x", () => {});\ntest("x", () => {});', [B2]: 'test("x", () => {});' };
  const twoOut = [{ file: A, from: "js: x", removed: true, reason: "gone", commit: "abc1234" }, { file: A, from: "js: x", to: "js: z", reason: "renamed", commit: "abc1234" }];
  const ok = compare(base, { [A]: 'test("z", () => {});', [B2]: 'test("x", () => {});' }, twoOut, { commitInRange: () => true });
  assert.deepEqual(ok.missing, []);
  assert.deepEqual(ok.renameErrors, []);
  const lost = compare(base, { [A]: 'test("z", () => {});\ntest("x", () => {});', [B2]: "" }, twoOut, { commitInRange: () => true });
  assert.deepEqual(lost.missing.map((m) => m.name), ["js: x"]);
  assert.match(lost.renameErrors.join("\n"), /but that file loses only 1 of its 2 cop\(ies\)/);
});

// Review r2 of split-eq-v2: a rename entry that landed earlier excused a later drop of another same-named copy.
test("an old rename entry does not excuse a later drop of another copy in its file", (t) => {
  const r = gitRepo(t);
  r.put(A, 'test("x", () => {});\ntest("x", () => {});\n');
  r.commit("two tests named x in one file");
  r.put(A, 'test("y", () => {});\ntest("x", () => {});\n');
  r.put(RENAMES, JSON.stringify([{ file: A, from: "js: x", to: "js: y", reason: "renamed one copy", commit: "abc1234" }]));
  const renamed = r.commit("rename one copy with an entry");
  r.put(A, 'test("y", () => {});\n');
  r.put("scripts/c.test.js", 'test("y", () => {});\n');
  r.commit("drop the other x, add an unrelated y");
  const result = r.run(renamed, "HEAD");
  assert.equal(result.status, 1, result.stdout);
  assert.match(result.stdout, /test 'js: x'/);
  assert.match(result.stdout, /is not a commit of this change that removes the test/);
});

test("two removed entries for two same-named copies one file loses are accepted when they differ", () => {
  const base = { [A]: 'test("x", () => {});\ntest("x", () => {});' };
  const head = { [A]: "" };
  const one = { file: A, from: "js: x", removed: true, reason: "feature gone (first copy)", commit: "abc1234" };
  const ok = compare(base, head, [one, { ...one, reason: "feature gone (second copy)" }], { commitInRange: () => true });
  assert.deepEqual(ok.missing, []);
  assert.deepEqual(ok.renameErrors, []);
  const twice = compare(base, head, [one, one], { commitInRange: () => true });
  assert.match(twice.renameErrors.join("\n"), /the same entry is in the list more than once/);
});

// Review r3 of split-eq-v2: an entry from an earlier change excused a later drop when the range added any new "to".
// Hard stop: an entry is active only when its commit is in base..head.
test("an old rename entry excuses nothing later, even when the range adds a new test named like its target (r3 V1, V1b)", (t) => {
  for (const extra of ["", 'test("y", () => {});\n']) {
    const r = gitRepo(t);
    r.put(A, `test("x", () => {});\ntest("x", () => {});\ntest("ka", () => {});\n${extra}`);
    r.commit("two tests named x");
    r.put(A, `test("y", () => {});\ntest("x", () => {});\ntest("ka", () => {});\n${extra}`);
    r.put(RENAMES, JSON.stringify([{ file: A, from: "js: x", to: "js: y", reason: "renamed one copy", commit: "0000000" }]));
    const renaming = r.commit("rename one copy");
    r.put(RENAMES, JSON.stringify([{ file: A, from: "js: x", to: "js: y", reason: "renamed one copy", commit: renaming }]));
    const landed = r.commit("set the sha");
    r.put(A, `test("y", () => {});\ntest("y", () => {});\ntest("ka", () => {});\n${extra}`);
    r.commit("drop the other x, add a new y in a");
    for (const args of [[landed, "HEAD"], ["--self", landed, "HEAD"]]) {
      const result = r.run(...args);
      assert.equal(result.status, 1, `${args.join(" ")}: ${result.stdout}`);
      assert.match(result.stdout, /test 'js: x'/);
    }
  }
});

test("a landed rename entry is history: a later unrelated change is not red on it", (t) => {
  const r = gitRepo(t);
  r.put(A, 'test("x", () => {});\ntest("x", () => {});\n');
  r.commit("two tests named x");
  r.put(A, 'test("y", () => {});\ntest("x", () => {});\n');
  r.put(RENAMES, JSON.stringify([{ file: A, from: "js: x", to: "js: y", reason: "renamed one copy", commit: "0000000" }]));
  const renaming = r.commit("rename one copy");
  r.put(RENAMES, JSON.stringify([{ file: A, from: "js: x", to: "js: y", reason: "renamed one copy", commit: renaming }]));
  const landed = r.commit("set the sha");
  r.put("scripts/c.test.js", 'test("c", () => {});\n');
  r.commit("an unrelated test");
  const later = r.run(landed, "HEAD");
  assert.equal(later.status, 0, later.stdout);
  const whole = r.run(`${renaming}~1`, "HEAD");
  assert.equal(whole.status, 0, whole.stdout);
});

test("a placeholder commit is active in --staged only: the CLI asks for the real sha", (t) => {
  const r = gitRepo(t);
  r.put(A, 'test("x", () => {});\ntest("keep", () => {});\n');
  const base = r.commit("base");
  r.put(A, 'test("y", () => {});\ntest("keep", () => {});\n');
  r.put(RENAMES, JSON.stringify([{ file: A, from: "js: x", to: "js: y", reason: "renamed", commit: "0000000" }]));
  r.commit("rename with the placeholder");
  const result = r.run(base, "HEAD");
  assert.equal(result.status, 1, result.stdout);
  assert.match(result.stdout, /"commit" is still 0000000/);
  const staged = compare({ [A]: 'test("x", () => {});' }, { [A]: 'test("y", () => {});' }, [{ file: A, from: "js: x", to: "js: y", reason: "r", commit: "0000000" }], { staged: true });
  assert.deepEqual(staged.missing, []);
  const old = compare({ [A]: 'test("x", () => {});' }, { [A]: 'test("y", () => {});' }, [{ file: A, from: "js: x", to: "js: y", reason: "r", commit: "abc1234" }], { staged: true });
  assert.deepEqual(old.missing.map((m) => m.name), ["js: x"]);
});

// Review r4 of split-eq-v2: in --staged a placeholder entry that HEAD's commit already wrote excused a second drop.
test("pre-commit: a placeholder entry HEAD already holds does not excuse a later staged drop (r4 staged_leftover)", (t) => {
  for (const [label, base, first, entry, dropped] of [
    ["rename", 'test("x", () => {});\ntest("x", () => {});\n', 'test("x", () => {});\ntest("y", () => {});\n',
      { file: A, from: "js: x", to: "js: y", reason: "renamed one copy", commit: "0000000" }, 'test("y", () => {});\ntest("y", () => {});\n'],
    ["removed", 'test("x", () => {});\ntest("x", () => {});\ntest("w", () => {});\n', 'test("x", () => {});\ntest("w", () => {});\n',
      { file: A, from: "js: x", removed: true, reason: "feature gone", commit: "0000000" }, 'test("w", () => {});\n'],
  ]) {
    const r = gitRepo(t);
    r.put(A, base);
    r.commit("base");
    r.put(A, first);
    r.put(RENAMES, JSON.stringify([entry]));
    r.stage();
    const own = r.run("--staged");
    assert.equal(own.status, 0, `${label}: a new placeholder entry covers its own staged change: ${own.stdout}`);
    r.commit("first change with its placeholder entry");
    r.put(A, dropped);
    r.stage();
    const later = r.run("--staged");
    assert.equal(later.status, 1, `${label}: ${later.stdout}`);
    assert.match(later.stdout, /TEST_RENAME: test 'js: x'/, label);
  }
});
