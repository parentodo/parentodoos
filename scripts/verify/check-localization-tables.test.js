const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { main } = require("./check-localization-tables");

function unit(value) {
  return { stringUnit: { state: "translated", value } };
}

function entry(values) {
  return { localizations: Object.fromEntries(Object.entries(values).map(([lang, v]) => [lang, unit(v)])) };
}

function fixture(t, { swift, home }) {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), "l10n-"));
  t.after(() => fs.rmSync(root, { recursive: true, force: true }));
  const sources = path.join(root, "parentodo-ios/Parentodo/Sources");
  const resources = path.join(root, "parentodo-ios/Parentodo/Resources");
  fs.mkdirSync(sources, { recursive: true });
  fs.mkdirSync(resources, { recursive: true });
  fs.writeFileSync(path.join(sources, "View.swift"), swift);
  fs.writeFileSync(
    path.join(resources, "Home.xcstrings"),
    JSON.stringify({ sourceLanguage: "en", strings: home, version: "1.0" })
  );
  return root;
}

function run(root) {
  const lines = [];
  const code = main(root, (line) => lines.push(line));
  return { code, output: lines.join("\n") };
}

const TITLE = entry({ en: "Title", ja: "タイトル", ko: "제목" });

test("passes when every used key has a ja value", (t) => {
  const root = fixture(t, {
    swift: 'Text(AppStrings.home("home.title", defaultValue: "Title"))',
    home: { "home.title": TITLE },
  });
  assert.equal(run(root).code, 0);
});

test("fails when a used key has no catalog entry", (t) => {
  const root = fixture(t, {
    swift: 'Text(AppStrings.home(\n  "home.empty",\n  defaultValue: "No todos yet"\n))',
    home: { "home.title": TITLE },
  });
  const { code, output } = run(root);
  assert.equal(code, 1);
  assert.match(output, /View\.swift:1: Home\/home\.empty — no entry in Home\.xcstrings/);
});

test("fails when an entry lacks ja", (t) => {
  const root = fixture(t, {
    swift: 'Text(AppStrings.home("home.title", defaultValue: "Title"))',
    home: { "home.title": entry({ en: "Title", ko: "제목" }) },
  });
  const { code, output } = run(root);
  assert.equal(code, 1);
  assert.match(output, /Home\/home\.title — no ja value/);
});

test("fails when a translation drops a format argument", (t) => {
  const root = fixture(t, {
    swift: 'AppStrings.format("Home", "home.count", defaultValue: "%d selected", count)',
    home: { "home.count": entry({ en: "%d selected", ja: "選択中", ko: "%d개 선택" }) },
  });
  const { code, output } = run(root);
  assert.equal(code, 1);
  assert.match(output, /home\.count — ja has 0 format argument\(s\), en has 1/);
});
