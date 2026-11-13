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
