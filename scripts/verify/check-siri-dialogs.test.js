const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const test = require("node:test");
const { check } = require("./check-siri-dialogs.js");

const SOURCE = 'let a = SiriDialog.text("What is the task?")\nlet b = LocalizedStringResource("Which day?", table: "Siri")\n';
const TABLE = '"What is the task?" = "x";\n"Which day?" = "y";\n';

function fixture(t, locales = ["en", "ko"]) {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), "siri-dialogs-"));
  t.after(() => fs.rmSync(root, { recursive: true, force: true }));
  const resources = path.join(root, "Resources");
  const sources = path.join(root, "Sources");
  fs.mkdirSync(sources, { recursive: true });
  fs.writeFileSync(path.join(sources, "Intent.swift"), SOURCE);
  for (const locale of locales) {
    const dir = path.join(resources, `${locale}.lproj`);
    fs.mkdirSync(dir, { recursive: true });
    fs.writeFileSync(path.join(dir, "Common.strings"), '"unrelated" = "value";\n');
    fs.writeFileSync(path.join(dir, "Siri.strings"), TABLE);
  }
  return { resources, sources };
}

test("every shipped localization carries the table", (t) => {
  const f = fixture(t);
  assert.deepEqual(check(f.resources, f.sources), []);
});

test("a new language without the table is refused", (t) => {
  const f = fixture(t);
  fs.mkdirSync(path.join(f.resources, "ja.lproj"));
  fs.writeFileSync(path.join(f.resources, "ja.lproj/Common.strings"), '"unrelated" = "value";\n');
  const problems = check(f.resources, f.sources);
  assert.equal(problems.length, 1);
  assert.match(problems[0], /ja\.lproj\/Siri\.strings is missing/);
});

test("a locale missing a key is refused", (t) => {
  const f = fixture(t);
  fs.writeFileSync(path.join(f.resources, "ko.lproj/Siri.strings"), '"What is the task?" = "x";\n');
  const problems = check(f.resources, f.sources);
  assert.equal(problems.length, 1);
  assert.match(problems[0], /ko\.lproj\/Siri\.strings misses: Which day\?/);
});

test("an unknown key in a locale is refused", (t) => {
  const f = fixture(t);
  fs.appendFileSync(path.join(f.resources, "ko.lproj/Siri.strings"), '"gone" = "z";\n');
  const problems = check(f.resources, f.sources);
  assert.equal(problems.length, 1);
  assert.match(problems[0], /unknown keys: gone/);
});

test("a dialog key used in code but missing from the table is refused", (t) => {
  const f = fixture(t);
  fs.writeFileSync(
    path.join(f.sources, "Intent.swift"),
    'let c = SiriDialog.text("What should I add, and for which period?")\n'
  );
  const problems = check(f.resources, f.sources);
  assert.equal(problems.length, 1);
  assert.match(problems[0], /used in code but missing from en\.lproj/);
});

test("a missing English baseline is refused", (t) => {
  const f = fixture(t);
  fs.rmSync(path.join(f.resources, "en.lproj/Siri.strings"));
  const problems = check(f.resources, f.sources);
  assert.equal(problems.length, 1);
  assert.match(problems[0], /en\.lproj\/Siri\.strings is missing/);
});

test("a commented out key is not counted", (t) => {
  const f = fixture(t);
  fs.writeFileSync(
    path.join(f.sources, "Intent.swift"),
    '// let gone = SiriDialog.text("retired")\n/* let also = SiriDialog.text("older") */\n' + SOURCE
  );
  fs.appendFileSync(
    path.join(f.resources, "ko.lproj/Siri.strings"),
    '/* "retired" = "x"; */\n// "older" = "y";\n'
  );
  assert.deepEqual(check(f.resources, f.sources), []);
});

function writeSource(f, source) {
  fs.writeFileSync(path.join(f.sources, "Intent.swift"), source);
}

function missingKeys(problems) {
  return problems
    .filter((p) => /used in code but missing/.test(p))
    .map((p) => p.replace(/^.*missing from en\.lproj\/Siri\.strings: /, ""))
    .sort();
}

test("a key held in a local constant is checked", (t) => {
  const f = fixture(t);
  writeSource(f, 'func a() -> String {\n    let template = "Not in the table"\n    return SiriDialog.text(template, spoken: "")\n}\n');
  assert.deepEqual(missingKeys(check(f.resources, f.sources)), ["Not in the table"]);
});

test("every branch assigned to a variable is checked", (t) => {
  const f = fixture(t);
  writeSource(
    f,
    [
      "func a(kind: Int) -> String {",
      "    let template: String",
      "    switch kind {",
      '    case 0: template = "Which day?"',
      '    default: template = "Branch missing"',
      "    }",
      "    return SiriDialog.text(template, spoken: \"\")",
      "}",
      "func b(next: Bool) -> String {",
      "    let template = next",
      '        ? "What is the task?"',
      '        : "Ternary missing"',
      "    return SiriDialog.text(template, spoken: \"\")",
      "}",
      "",
    ].join("\n")
  );
  assert.deepEqual(missingKeys(check(f.resources, f.sources)), ["Branch missing", "Ternary missing"]);
});

test("a key held in a static let is checked", (t) => {
  const f = fixture(t);
  writeSource(
    f,
    'enum Lines {\n    static let busy = "Static missing"\n}\nfunc a() -> String {\n    SiriDialog.text(Lines.busy, spoken: "")\n}\n'
  );
  assert.deepEqual(missingKeys(check(f.resources, f.sources)), ["Static missing"]);
});

test("every element of an indexed array is checked", (t) => {
  const f = fixture(t);
  writeSource(
    f,
    'func a(i: Int) -> String {\n    let names = [\n        "Which day?", "Array missing"\n    ]\n    return SiriDialog.text(names[i - 1], spoken: "")\n}\n'
  );
  assert.deepEqual(missingKeys(check(f.resources, f.sources)), ["Array missing"]);
});

test("every literal returned by a helper function is checked", (t) => {
  const f = fixture(t);
  writeSource(
    f,
    [
      "func reasonText(for reason: String) -> String {",
      "    switch reason {",
      '    case "x": return "Which day?"',
      '    default: return "Helper missing"',
      "    }",
      "}",
      'func a(r: String) -> IntentDialog { SiriDialog.dialog(reasonText(for: r), spoken: "") }',
      "",
    ].join("\n")
  );
  assert.deepEqual(missingKeys(check(f.resources, f.sources)), ["Helper missing"]);
});

test("a dialog literal and a Siri resource held in a variable are checked", (t) => {
  const f = fixture(t);
  writeSource(
    f,
    'let a = SiriDialog.dialog("Dialog missing", spoken: "")\nlet title = "Resource missing"\nlet b = LocalizedStringResource(title, table: "Siri")\n'
  );
  assert.deepEqual(missingKeys(check(f.resources, f.sources)), ["Dialog missing", "Resource missing"]);
});

test("a key that cannot be resolved statically is refused with its call site", (t) => {
  const f = fixture(t);
  writeSource(f, 'func a(key: String) -> String {\n    SiriDialog.text(key, spoken: "")\n}\n');
  const problems = check(f.resources, f.sources);
  assert.equal(problems.length, 1);
  assert.match(problems[0], /Intent\.swift:2 .*SiriDialog\.text\(key/);
  assert.match(problems[0], /string literal/);
});

test("an interpolated literal is refused with its call site", (t) => {
  const f = fixture(t);
  writeSource(f, 'let a = SiriDialog.text("Day \\(n)", spoken: "")\n');
  const problems = check(f.resources, f.sources);
  assert.equal(problems.length, 1);
  assert.match(problems[0], /Intent\.swift:1 /);
});

test("resolved keys that are all in the table pass", (t) => {
  const f = fixture(t);
  writeSource(
    f,
    [
      "/* a block comment",
      "   spanning lines */",
      "func a(next: Bool, i: Int) -> String {",
      '    let template = next ? "Which day?" : "What is the task?"',
      '    let names = ["Which day?", "What is the task?"]',
      '    return SiriDialog.text(template, spoken: "") + SiriDialog.text(names[i], spoken: "")',
      "}",
      "",
    ].join("\n")
  );
  assert.deepEqual(check(f.resources, f.sources), []);
});

test("blank lines and comments above a call site keep its reported line exact", (t) => {
  const f = fixture(t);
  writeSource(
    f,
    [
      "import AppIntents",
      "",
      "",
      "// a line comment after blank lines",
      "/* a block comment",
      "",
      "   spanning lines */",
      "",
      "    // an indented comment",
      "func a(key: String) -> String {",
      '    SiriDialog.text(key, spoken: "")',
      "}",
      "",
    ].join("\n")
  );
  const problems = check(f.resources, f.sources);
  assert.equal(problems.length, 1);
  assert.match(problems[0], /Intent\.swift:11 .*SiriDialog\.text\(key/);
});

// Each entry is code that holds a comment marker inside a string literal or a
// comment. A later `"*/"` would close a block comment opened by mistake and so
// hide the call site between them.
const MARKERS_OUTSIDE_CODE = [
  ['a "/*" in a plain string', 'let s = "a /* not a comment"'],
  ["an escaped quote before the marker", 'let s = "say \\"/*\\" here"'],
  ['a "/*" in a multi-line string', 'let s = """\n    open /* inside\n    // and a slash pair\n    """'],
  ['a quote and a "/*" in a raw string', 'let s = #"raw "/*" quote"#'],
  ["a raw string ending in a backslash", 'let s = #"C:\\"# + "/*"'],
  ['a "/*" inside a line comment', '// say "/*" here'],
  ['a "//" in a string before code on the same line', 'let s = "http://x"; let t = "/*"'],
];

for (const [name, code] of MARKERS_OUTSIDE_CODE) {
  test(`${name} does not hide a later call site`, (t) => {
    const f = fixture(t);
    const line = code.split("\n").length + 2;
    writeSource(
      f,
      `${code}\nfunc a(key: String) -> String {\n    SiriDialog.text(key, spoken: "")\n}\nlet z = "*/"\n`
    );
    const problems = check(f.resources, f.sources);
    assert.equal(problems.length, 1, problems.join("\n"));
    assert.match(problems[0], new RegExp(`Intent\\.swift:${line} .*SiriDialog\\.text\\(key`));
  });
}

test("a call site after a string literal on the same line is checked", (t) => {
  const f = fixture(t);
  writeSource(f, 'let u = "http://x"; let v = SiriDialog.text("Same line missing")\n');
  assert.deepEqual(missingKeys(check(f.resources, f.sources)), ["Same line missing"]);
});

test("comment markers in a table value do not hide later keys", () => {
  const { parseKeys } = require("./check-siri-dialogs.js");
  const keys = parseKeys('"a" = "open /*";\n"b" = "x // y";\n"c" = "close */";\n/* "d" = "gone"; */\n');
  assert.deepEqual([...keys].sort(), ["a", "b", "c"]);
});
