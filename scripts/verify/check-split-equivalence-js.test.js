const assert = require("node:assert/strict");
const test = require("node:test");

const { compare, testNames } = require("./check-split-equivalence.js");

const dropped = (before, after, file = "scripts/a.test.js") => compare({ [file]: before }, { [file]: after }).missing.map((m) => m.name);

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

// Review round 1 of silent-green-guards: the base (8756773e) read a title at the start of a line. The token scan read
// t.test only after ";", "{", "}" or "=>", so a subtest after a line with no semicolon could be deleted unseen.
test("a subtest on a new line after a statement with no semicolon is read: deleting it is reported", () => {
  const outer = (body) => 'test("outer", async (t) => {\n' + body + "});";
  assert.deepEqual(dropped(outer('  const a = 1\n  await t.test("sub", () => {})\n'), outer("  const a = 1\n")), ["js: sub"]);
  assert.deepEqual(dropped(outer('  foo()\n  t.test("sub2", () => {})\n'), outer("  foo()\n")), ["js: sub2"]);
  assert.deepEqual(dropped(outer('  const r = await\n    t.test("sub3", () => {})\n'), outer("")), ["js: sub3"]);
  const regex = 'const ok = 1\nconst hit = /x/\n  .test("abc")\nconst same = re\n  .test("abc")';
  assert.deepEqual([...testNames({ "scripts/a.test.js": regex }).keys()], [], "a .test( that starts a line has no receiver there");
});

// The same review: node:test skips a test whose skip option is the string "false", and the base read it as off.
test("a skip option that is a non-empty string switches the test off, as the base read it", () => {
  const plain = 'test("one", () => {});';
  const option = (value) => 'test("one", { skip: ' + value + " }, () => {});";
  for (const value of ['"false"', "'false'", '"0"', '"null"', '"undefined"', "``", "0n", "nullish"]) assert.deepEqual(dropped(plain, option(value)), ["js: one"], value);
  for (const value of ["false", "null", "undefined", "0", "0.5", '""', "''"]) assert.deepEqual(dropped(plain, option(value)), [], value);
});
