const assert = require("node:assert/strict");
const test = require("node:test");

const { compare, testNames } = require("./check-split-equivalence.js");

const dropped = (before, after, file = "scripts/a.test.js") => compare({ [file]: before }, { [file]: after }).missing.map((m) => m.name);

// silent-green-guards U7: every test call is read, not only the first one that starts a line.
test("a second test on a line is read: deleting it is reported", () => {
  const base = 'test("a", () => {}); test("b", () => {});\ntest("c", () => {}); test(`d ${x}`, () => {});';
  const head = 'test("a", () => {});\ntest("c", () => {});';
  assert.deepEqual(dropped(base, head), ["js: b", "js: d ${}"]);
});

test("a second test on a line is read: disabling it is reported", () => {
  const base = 'test("a", () => {}); test("b", () => {});';
  assert.deepEqual(dropped(base, 'test("a", () => {}); test.skip("b", () => {});'), ["js: b"]);
  assert.deepEqual(dropped(base, 'test("a", () => {}); test("b", { skip: true }, () => {});'), ["js: b"]);
});

test("a regex's .test call and a title in a string or comment are not tests", () => {
  const text = 'const ok = /x/.test("abc");\nconst s = "test(\\"in a string\\", 1)"; // test("in a comment", 1)\ntest("real", () => {});';
  assert.deepEqual([...testNames({ "scripts/a.test.js": text }).keys()], ["js: real"]);
});

// A backtick nested in an interpolation used to end the string early, so the end of a skipped call was misplaced.
test("a skipped test or group whose title nests a backtick in an interpolation still reads as skipped", () => {
  const title = "`g ${`)`} y`";
  const group = (open) => open + "(" + title + ", () => {\n  test(\"inner\", () => {});\n});\ntest(\"outside\", () => {});";
  assert.deepEqual(dropped(group("describe"), group("describe.skip")), ["js: inner"]);
  const option = (opts) => "test(" + title + opts + ", () => {});\ntest(\"after\", () => {});";
  assert.deepEqual(dropped(option(""), option(", { skip: true }")), ["js: g ${} y"]);
  assert.deepEqual(dropped(option(""), option(", { todo: \"later\" }")), ["js: g ${} y"]);
  assert.deepEqual(dropped(option(""), option(", { skip: false }")), []);
});

test("a backtick title the scan cannot read fails closed, naming the file and line", () => {
  assert.throws(() => testNames({ "scripts/a.test.js": 'test("ok", () => {});\ntest(`broken ${x' }), /cannot read the backtick test title at scripts\/a\.test\.js:2.*Fix: /);
});
