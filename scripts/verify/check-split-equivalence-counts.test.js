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
  assert.match(out.renameErrors[0], /removed-feature entry 'js: old name' \(scripts\/a\.test\.js\): "commit" 'abc1234' is not a commit of this range that deletes the test/);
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
    fs.writeFileSync(renames, JSON.stringify([removedEntry({ commit: "set in the next commit" })]));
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
    assert.match(before.stdout, /is not a commit of this range that deletes the test/);
  } finally {
    fs.rmSync(repo, { recursive: true, force: true });
  }
});
