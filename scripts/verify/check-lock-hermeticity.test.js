const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const test = require("node:test");
const { scan, message, inScope, REAL_LOCK_EXCEPTIONS } = require("./check-lock-hermeticity.js");

// Fixtures are copied from the tree at 845ecb78, before 6243cdb3c and faf9ebc1 made the four lock test files
// hermetic, and from a planted reader. The fixed tree is 84ad1ebc7 and later.
const fixture = (name) => fs.readFileSync(path.join(__dirname, "fixtures", "lock-hermeticity", name), "utf8");
const rules = (file, text) => scan(file, text).map((f) => f.rule + ":" + f.line);

test("the pre-fix gate-hold-check.test.js runs the shipped gate-hold-check.sh, and is refused", () => {
  assert.deepEqual(rules("scripts/build/lib/gate-hold-check.test.js", fixture("prefix-gate-hold-check.txt")), ["SHIPPED_READER:6"]);
});

test("the pre-fix gate-hold.test.js builds the reader's path from scriptsRoot and a const, and is refused", () => {
  assert.deepEqual(rules("scripts/build/gate-hold.test.js", fixture("prefix-gate-hold.txt")), ["SHIPPED_READER:5"]);
});

test("a copy of a lock script with no re-point helper is refused", () => {
  assert.deepEqual(rules("scripts/build/lib/gate-hold-check.test.js", fixture("prefix-unrepointed-copy.txt")), ["UNREPOINTED_COPY:3"]);
});

test("a lock fixture that copies a lock script with no re-point helper is refused", () => {
  assert.deepEqual(rules("scripts/build/git-hooks.fixture.js", fixture("prefix-unrepointed-copy.txt")), ["UNREPOINTED_COPY:3"]);
});

test("a copy in one function is refused even when a re-point helper sits in another function of the file", () => {
  assert.deepEqual(rules("scripts/verify/run-merge-gate.test.js", fixture("prefix-run-merge-gate.txt")), ["UNREPOINTED_COPY:5"]);
});

test("a planted test that reads the real lock is refused by name", () => {
  const found = scan("scripts/build/zz-planted.test.js", fixture("planted-real-lock.txt"));
  assert.deepEqual(found.map((f) => f.rule + ":" + f.line), ["REAL_LOCK:3"]);
  assert.match(message(found[0]), /zz-planted\.test\.js:3/, "the finding names the file and line");
  assert.match(message(found[0]), /lock-fixture\.js/, "the fix names the fixture");
});

test("a file whose only use of the real lock path is a string, or that reads a reader's text to anchor a copy, passes", () => {
  assert.deepEqual(scan("scripts/build/lib/lock-fixture.js", fixture("exception-real-lock.txt")), []);
  assert.deepEqual(scan("scripts/build/lib/lock-fixture.js", fixture("lock-fixture-reader-text.txt")), []);
  assert.deepEqual(Object.keys(REAL_LOCK_EXCEPTIONS).sort(), [
    "scripts/build/lib/flock-unit.test.js",
    "scripts/build/lib/lock-fixture.js",
    "scripts/build/lib/test-env.test.js",
    "scripts/verify/agent-command-lock-settings.test.js",
    "scripts/verify/agent-command-lock.test.js",
  ]);
});

test("the scope is every test file under scripts/ and the two lock fixtures", () => {
  assert.ok(inScope("scripts/build/push-std.test.js"));
  assert.ok(inScope("scripts/build/git-hooks.fixture.js"));
  assert.ok(inScope("scripts/build/lib/lock-fixture.js"));
  assert.ok(!inScope("scripts/verify/check-lock-hermeticity.js"));
  assert.ok(!inScope("scripts/verify/fixtures/lock-hermeticity/planted-real-lock.txt"));
});

test("this tree passes the check", () => {
  const run = spawnSync(process.execPath, [path.join(__dirname, "check-lock-hermeticity.js"), "--all"], { cwd: path.join(__dirname, "..", ".."), encoding: "utf8" });
  assert.equal(run.status, 0, "the check fails on today's tree: " + run.stdout + run.stderr);
});
