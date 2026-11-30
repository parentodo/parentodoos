const assert = require("node:assert/strict");
const test = require("node:test");

const fs = require("node:fs");
const path = require("node:path");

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
  for (const value of ["false", "undefined"]) assert.deepEqual(dropped(plain, option(value)), [], value);
});

// Review round 2 of silent-green-guards. node:test (22.23.5 and 26.13.1) judges a test only when skip and todo are absent,
// false or undefined: with { skip: 0 }, null or "" a failing body still ends the run with exit 0, "fail 0" and "skipped 1".
// So every options argument that is not plainly that reads as off.
const PLAIN = 'test("one", () => {});';
const withOptions = (options) => 'test("one", ' + options + ", () => {});";

const OFF_VALUES = ["true", "0.5", "0.1e1", "1", "null", "0", "0.0", "-0", "0x0", "0e5", '""', "''", "NaN", "flag", "why()", "`why`", "false || true", "false ? 0 : 1", "!false", "process.env.CI"];
for (const key of ["skip", "todo"]) {
  for (const value of OFF_VALUES) {
    test(`the option ${key}: ${value} switches the test off`, () => {
      assert.deepEqual(dropped(PLAIN, withOptions("{ " + key + ": " + value + " }")), ["js: one"]);
      assert.deepEqual(dropped(PLAIN, withOptions("{ plan: 2, " + key + ": " + value + ", concurrency: 1 }")), ["js: one"]);
    });
  }
}

const OFF_SHAPES = {
  "a spread that can carry skip (the input of review round 2)": '{ ...(process.env.CI ? {} : { skip: "local" }) }',
  "a spread of a variable": "{ plan: 2, ...shared }",
  "a computed key from a variable": "{ [k]: true }",
  "a computed key from a string": '{ ["skip"]: true }',
  "a shorthand skip": "{ skip }",
  "a getter named skip": "{ get skip() { return true; } }",
  "a method named todo": "{ todo() {} }",
  "a key written with an escape": '{ "sk\\u0069p": true }',
  "a prototype that carries skip": "{ __proto__: { skip: true } }",
  "a skip inside a nested object, which the base read as off": "{ plan: 2, extra: { skip: true } }",
  "a skip named inside a string value, which the base read as off": '{ plan: 2, name: "skip: later" }',
  "an object that is only part of the argument": "{ skip: false } || shared",
  "a line comment that names skip, which the base read as off": "{ concurrency: 1, // skip: later\n }",
  "a block comment that names todo": "{ concurrency: 1 /* todo: true */ }",
};
for (const [shape, options] of Object.entries(OFF_SHAPES)) {
  test(`options that are ${shape} switch the test off`, () => {
    assert.deepEqual(dropped(PLAIN, withOptions(options)), ["js: one"]);
  });
}

const ON_SHAPES = {
  "skip: false": "{ skip: false }",
  "todo: false with a quoted key and a trailing comma": '{ "todo": false, }',
  "skip and todo both false among other keys": "{ plan: 2, skip: false, todo: false, concurrency: 1 }",
  "skip: undefined": "{ skip: undefined }",
  "other keys only": "{ plan: 2, concurrency: true }",
  "a shorthand that is neither skip nor todo": "{ signal, timeout }",
  "an empty object": "{}",
  "a nested object that names neither": "{ plan: 1, extra: { retries: 2 } }",
};
for (const [shape, options] of Object.entries(ON_SHAPES)) {
  test(`options with ${shape} leave the test on`, () => {
    assert.deepEqual(dropped(PLAIN, withOptions(options)), []);
    assert.deepEqual([...testNames({ "scripts/a.test.js": withOptions(options) }).keys()], ["js: one"]);
  });
}

// scripts/dev/emulator-start-stall.test.js passes one LIMIT to five tests. Read as off, they could be deleted unseen.
test("a second argument that is no object literal leaves the test in the titles, so deleting it is reported", () => {
  for (const second of ["LIMIT, async (t) => {}", "optionsFor(1), () => {}", "() => {}, 1000", "function () {}", "run"]) {
    assert.deepEqual(dropped('test("one", ' + second + ");", ""), ["js: one"], second);
  }
});

test("a group whose options carry a spread switches every test inside it off", () => {
  const group = (options) => 'describe("g", ' + options + '() => {\n  test("inner", () => {});\n});\ntest("outside", () => {});';
  assert.deepEqual(dropped(group(""), group("{ ...shared }, ")), ["js: inner"]);
  assert.deepEqual(dropped(group(""), group("{ skip: 0 }, ")), ["js: inner"]);
  assert.deepEqual(dropped(group(""), group("{ skip: false }, ")), []);
});

test("a comment that names skip outside the options object switches nothing off", () => {
  const text = '// skip: later\ntest("one", /* todo */ { concurrency: 1 }, () => { /* skip: true */ }); // todo: more';
  assert.deepEqual([...testNames({ "scripts/a.test.js": text }).keys()], ["js: one"]);
});

test("a block after a call with a title alone is no options argument", () => {
  assert.deepEqual([...testNames({ "scripts/a.test.js": 'test("one")\n{ const skip = 1; }' }).keys()], ["js: one"]);
});

test("the body of a test is no part of its options", () => {
  const body = 'test("one", { plan: 2 }, () => { const todo = [1, 2]; run({ skip: true }, todo); });';
  assert.deepEqual([...testNames({ "scripts/a.test.js": body }).keys()], ["js: one"]);
});

test("JS test titles in all quote styles are extracted, keyed by title", () => {
  const files = {
    "scripts/a.test.js": [
      'test("double", () => {});',
      "  it('single', () => {});",
      "test(`tick`, () => {});",
      "test(`tick ${1}`, () => {});",
      "test(",
      '  "wrapped",',
      "  () => {},",
      ");",
      "  await t.test('sub', () => {});",
      "const fixture = 'test(\"inside string\", 1)';",
    ].join("\n"),
  };
  const names = [...testNames(files).keys()].sort();
  assert.deepEqual(names, ["js: double", "js: single", "js: sub", "js: tick", "js: tick ${}", "js: wrapped"]);
});

const TPL_LOOP = [
  'for (const subject of ["a", "b"]) {',
  "  test(`commit-msg refuses \"${subject}\" and shows the form to use`, () => {});",
  "}",
].join("\n");
const TPL_NAME = 'js: commit-msg refuses "${}" and shows the form to use';

test("a backtick title is read, with each interpolation as a placeholder", () => {
  const names = [...testNames({ "scripts/a.test.js": TPL_LOOP }).keys()];
  assert.deepEqual(names, [TPL_NAME]);
});

test("deleting a backtick test is reported as a dropped test", () => {
  const base = { "scripts/a.test.js": TPL_LOOP + '\ntest("kept", () => {});' };
  const head = { "scripts/a.test.js": 'test("kept", () => {});' };
  const result = compare(base, head);
  assert.deepEqual(result.missing.map((m) => m.name), [TPL_NAME]);
});

test("renaming a backtick test without an entry is reported", () => {
  const base = { "scripts/a.test.js": TPL_LOOP };
  const head = { "scripts/a.test.js": TPL_LOOP.replace("refuses", "rejects") };
  assert.deepEqual(compare(base, head).missing.map((m) => m.name), [TPL_NAME]);
});

test("each occurrence of one backtick identity counts: dropping one of two is reported", () => {
  const twice = "test(`rejects ${a}`, () => {});\ntest(`rejects ${b}`, () => {});";
  const once = "test(`rejects ${a}`, () => {});";
  const result = compare({ "scripts/a.test.js": twice }, { "scripts/a.test.js": once });
  assert.deepEqual(result.missing.map((m) => m.name), ["js: rejects ${}"]);
});

test("disabling a backtick test is a dropped test", () => {
  const base = { "scripts/a.test.js": "test(`x ${a}`, () => {});" };
  const head = { "scripts/a.test.js": "test.skip(`x ${a}`, () => {});" };
  assert.deepEqual(compare(base, head).missing.map((m) => m.name), ["js: x ${}"]);
});

test("a nested backtick string or a call with braces inside an interpolation does not end the title early", () => {
  const source = "test(`a ${f(`b ${g({ k: 1 })}`)} c`, () => {});";
  assert.deepEqual([...testNames({ "scripts/a.test.js": source }).keys()], ["js: a ${} c"]);
});

test("the repo's own backtick tests are all read (git-hooks.test.js loop)", () => {
  const file = "scripts/build/git-hooks.test.js";
  const text = fs.readFileSync(path.join(__dirname, "../..", file), "utf8");
  assert.ok([...testNames({ [file]: text }).keys()].includes(TPL_NAME));
});
