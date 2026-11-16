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

function fixture(t, { swift, home, files = {}, siri }) {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), "l10n-"));
  t.after(() => fs.rmSync(root, { recursive: true, force: true }));
  const sources = path.join(root, "parentodo-ios/Parentodo/Sources");
  const resources = path.join(root, "parentodo-ios/Parentodo/Resources");
  fs.mkdirSync(sources, { recursive: true });
  fs.mkdirSync(resources, { recursive: true });
  for (const [name, text] of Object.entries({ "View.swift": swift ?? "", ...files })) {
    fs.mkdirSync(path.dirname(path.join(sources, name)), { recursive: true });
    fs.writeFileSync(path.join(sources, name), text);
  }
  fs.writeFileSync(
    path.join(resources, "Home.xcstrings"),
    JSON.stringify({ sourceLanguage: "en", strings: home ?? {}, version: "1.0" })
  );
  for (const [language, text] of Object.entries(siri ?? {})) {
    fs.mkdirSync(path.join(resources, `${language}.lproj`), { recursive: true });
    fs.writeFileSync(path.join(resources, `${language}.lproj/Siri.strings`), text);
  }
  return root;
}

function run(root, options = { userTextFiles: [], allowlist: [] }) {
  const lines = [];
  const code = main(root, (line) => lines.push(line), options);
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
  assert.match(output, /home\.count — ja reads no format arguments, en reads %1 integer/);
});

test("fails when a String(localized:) key has no catalog entry", (t) => {
  const root = fixture(t, {
    swift: 'let body = String(\n  localized: "home.body",\n  defaultValue: "Body \\(count(of: "x"))",\n  table: "Home"\n)',
    home: { "home.title": TITLE },
  });
  const { code, output } = run(root);
  assert.equal(code, 1);
  assert.match(output, /View\.swift:1: Home\/home\.body — no entry in Home\.xcstrings/);
});

test("resolves String(localized:) and LocalizedStringResource keys in their table", (t) => {
  const root = fixture(t, {
    swift: [
      'let a = String(localized: "home.title", defaultValue: "Title", table: "Home", bundle: .main)',
      'let b = LocalizedStringResource("Open", table: "Siri")',
      'let c = SiriDialog.text("Open", spoken: request)',
    ].join("\n"),
    home: { "home.title": TITLE },
    siri: { en: '"Open" = "Open";', ja: '/* ja */\n"Open" = "開く";', ko: '"Open" = "열기";' },
  });
  const { code, output } = run(root);
  assert.equal(code, 0, output);
  assert.match(output, /2 references resolve/);
});

test("fails when String(localized:) or LocalizedStringResource names no table", (t) => {
  const root = fixture(t, {
    swift: [
      'let a = String(localized: "home.title", defaultValue: "Title")',
      'let b = LocalizedStringResource("Open")',
      'static let title: LocalizedStringResource = "Open ParenTodo"',
    ].join("\n"),
    home: { "home.title": TITLE },
  });
  const { code, output } = run(root);
  assert.equal(code, 1);
  assert.match(output, /View\.swift:1: String\(localized:\) "home\.title" has no table:/);
  assert.match(output, /View\.swift:2: LocalizedStringResource\(\) "Open" has no table:/);
  assert.match(output, /View\.swift:3: LocalizedStringResource = "Open ParenTodo" reads Localizable/);
});

test("fails when a Siri.strings key is missing from one language", (t) => {
  const root = fixture(t, {
    swift: 'SiriDialog.dialog("Which day?", spoken: spoken)',
    siri: {
      en: '"Which day?" = "Which day?";\n"Saved \\"%@\\" for %@ %d." = "Saved \\"%@\\" for %2$@ %3$d.";',
      ja: '"Which day?" = "何日？";\n"Saved \\"%@\\" for %@ %d." = "「%@」を%3$d年%2$@に保存したよ。";',
      ko: '"Saved \\"%@\\" for %@ %d." = "\\"%@\\" 항목을 %3$d년 %2$@에 저장했습니다.";',
    },
  });
  const { code, output } = run(root);
  assert.equal(code, 1);
  assert.match(output, /Siri\/Which day\? — missing from ko\.lproj\/Siri\.strings/);
  assert.doesNotMatch(output, /format argument/);
});

test("fails when a Siri.strings translation drops a positional argument", (t) => {
  const root = fixture(t, {
    siri: {
      en: '"For %@ %d." = "For %1$@ %2$d.";',
      ja: '"For %@ %d." = "%2$d年に。";',
      ko: '"For %@ %d." = "%2$d년 %1$@.";',
    },
  });
  const { code, output } = run(root);
  assert.equal(code, 1);
  assert.match(output, /Siri\/For %@ %d\. — ja reads %2 integer, en reads %1 object, %2 integer/);
});

const SCHEDULER = [
  "enum Scheduler {",
  "    // \"Comment text is ignored.\"",
  "    static func make(title: String) -> (String, String, String) {",
  '        precondition(!title.isEmpty, "Title must not be empty")',
  '        CrashLogger.debugLog("[Scheduler] built \\(title)")',
  '        let id = "\\(title)_initial_daily"',
  '        let kind = "batch_daily_habits"',
  '        let body = String(localized: "home.title", defaultValue: "Time for \\(title)", table: "Home")',
  '        return (id + kind, body, "Still time today: \\(title)")',
  "    }",
  "}",
].join("\n");

test("fails on an English literal in a user-text file", (t) => {
  const root = fixture(t, { files: { "Models/Scheduler.swift": SCHEDULER }, home: { "home.title": TITLE } });
  const { code, output } = run(root, { userTextFiles: ["Models/Scheduler.swift"], allowlist: [] });
  assert.equal(code, 1);
  assert.match(
    output,
    /Models\/Scheduler\.swift:9: "Still time today: " is English shown to the user — localize it, or add it to the internal allowlist with a reason/
  );
  assert.equal(output.match(/is English shown/g).length, 1, output);
});

test("passes when the English literal is allowlisted as internal", (t) => {
  const root = fixture(t, { files: { "Models/Scheduler.swift": SCHEDULER }, home: { "home.title": TITLE } });
  const allowlist = [{ file: "Models/Scheduler.swift", literal: "Still time today: ", reason: "fixture" }];
  const { code, output } = run(root, { userTextFiles: ["Models/Scheduler.swift"], allowlist });
  assert.equal(code, 0, output);
});

test("passes a multi-line literal inside a localization call and a Siri key passed by variable", (t) => {
  const swift = [
    "enum Flow {",
    "    static func text(_ spoken: String) -> String {",
    '        let names = ["January", "February"]',
    "        let note = String(",
    '            localized: "home.title",',
    '            defaultValue: """',
    "            A long note \\",
    "            that wraps.",
    '            """,',
    '            table: "Home"',
    "        )",
    "        return SiriDialog.text(names[0], spoken: spoken) + note",
    "    }",
    "}",
  ].join("\n");
  const root = fixture(t, {
    files: { "App/Flow.swift": swift },
    home: { "home.title": TITLE },
    siri: {
      en: '"January" = "January";\n"February" = "February";',
      ja: '"January" = "1月";\n"February" = "2月";',
      ko: '"January" = "1월";\n"February" = "2월";',
    },
  });
  const { code, output } = run(root, { userTextFiles: ["App/Flow.swift"], allowlist: [] });
  assert.equal(code, 0, output);
});

test("fails when an allowlisted literal no longer appears", (t) => {
  const root = fixture(t, { files: { "Models/Scheduler.swift": "enum Scheduler {}" } });
  const allowlist = [{ file: "Models/Scheduler.swift", literal: "Gone text", reason: "fixture" }];
  const { code, output } = run(root, { userTextFiles: ["Models/Scheduler.swift"], allowlist });
  assert.equal(code, 1);
  assert.match(output, /Models\/Scheduler\.swift: allowlisted "Gone text" no longer appears/);
});

test("resolves a ParameterSummary key with its parameters spelled ${name}", (t) => {
  const swift = 'static var parameterSummary: some ParameterSummary {\n    Summary("Add \\(\\.$request)", table: "Siri")\n}';
  const root = fixture(t, {
    files: { "App/Intent.swift": swift },
    siri: {
      en: '"Add ${request}" = "Add ${request}";',
      ja: '"Add ${request}" = "${request}を追加";',
      ko: '"Add ${request}" = "${request} 추가";',
    },
  });
  const { code, output } = run(root, { userTextFiles: ["App/Intent.swift"], allowlist: [] });
  assert.equal(code, 0, output);
  assert.match(output, /1 references resolve/);
});

test("fails when a ParameterSummary or an AppShortcut shortTitle reads Localizable", (t) => {
  const swift = [
    'Summary("Add \\(\\.$request)")',
    'AppShortcut(intent: Open(), phrases: [], shortTitle: "Open ParenTodo", systemImageName: "house")',
  ].join("\n");
  const root = fixture(t, {
    files: { "App/Intent.swift": swift },
    siri: {
      en: '"Open ParenTodo" = "Open ParenTodo";',
      ja: '"Open ParenTodo" = "ParenTodoを開く";',
      ko: '"Open ParenTodo" = "ParenTodo 열기";',
    },
  });
  const { code, output } = run(root, { userTextFiles: ["App/Intent.swift"], allowlist: [] });
  assert.equal(code, 1);
  assert.match(output, /Intent\.swift:1: Summary\(\) "Add \$\{request\}" has no table:/);
  assert.match(output, /Intent\.swift:2: shortTitle: "Open ParenTodo" reads Localizable/);
  assert.match(output, /2 problem/);
});

test("checks a fallback passed apart from its computed key against the catalog en value", (t) => {
  const swift = [
    "var key: String { stale ? \"home.title\" : \"home.empty\" }",
    'var fallback: String { stale ? "Title" : "Nothing yet" }',
  ].join("\n");
  const root = fixture(t, { files: { "Views/Row.swift": swift }, home: { "home.title": TITLE, "home.empty": TITLE } });
  const allowlist = [
    { file: "Views/Row.swift", literal: "Title", key: "Home/home.title" },
    { file: "Views/Row.swift", literal: "Nothing yet", key: "Home/home.empty" },
  ];
  const { code, output } = run(root, { userTextFiles: ["Views/Row.swift"], allowlist });
  assert.equal(code, 1);
  assert.match(output, /Views\/Row\.swift: fallback "Nothing yet" does not match Home\/home\.empty en "Title"/);
  assert.equal(output.match(/ERROR/g).length, 1, output);
});

test("one literal can back two fallback entries", (t) => {
  const swift = 'let pair = flag ? ("home.title", "Title") : ("home.again", "Title")';
  const root = fixture(t, { files: { "Store/Pair.swift": swift }, home: { "home.title": TITLE, "home.again": TITLE } });
  const allowlist = [
    { file: "Store/Pair.swift", literal: "Title", key: "Home/home.title" },
    { file: "Store/Pair.swift", literal: "Title", key: "Home/home.again" },
  ];
  const { code, output } = run(root, { userTextFiles: ["Store/Pair.swift"], allowlist });
  assert.equal(code, 0, output);
});

function catalog(root, name, sourceLanguage, strings) {
  fs.writeFileSync(
    path.join(root, `parentodo-ios/Parentodo/Resources/${name}.xcstrings`),
    JSON.stringify({ sourceLanguage, strings, version: "1.0" })
  );
}

test("fails when a catalog's sourceLanguage is not en or an entry lacks en or ko", (t) => {
  const root = fixture(t, { home: { "home.title": entry({ ja: "タイトル", ko: "제목" }), "home.ok": TITLE } });
  catalog(root, "AppShortcuts", "ko", { "${applicationName} 열기": entry({ en: "Open ${applicationName}", ja: "${applicationName}を開く" }) });
  const { code, output } = run(root);
  assert.equal(code, 1);
  assert.match(output, /AppShortcuts\.xcstrings — sourceLanguage is ko; every catalog must use en/);
  assert.match(output, /Home\/home\.title — no en value/);
  assert.match(output, /AppShortcuts\/\$\{applicationName\} 열기 — no ko value/);
  assert.match(output, /3 problem/);
});

test("resolves AppShortcut phrases in AppShortcuts with tokens spelled ${name}", (t) => {
  const swift = [
    "AppShortcut(",
    "    intent: OpenIntent(),",
    '    phrases: ["\\(.applicationName) 열기", "\\(.applicationName) 실행"],',
    '    shortTitle: LocalizedStringResource("Open", table: "Siri"),',
    '    systemImageName: "house"',
    ")",
  ].join("\n");
  const root = fixture(t, {
    files: { "App/Shortcuts.swift": swift },
    siri: { en: '"Open" = "Open";', ja: '"Open" = "開く";', ko: '"Open" = "열기";' },
  });
  catalog(root, "AppShortcuts", "en", {
    "${applicationName} 열기": entry({ en: "Open ${applicationName}", ja: "${applicationName}を開く", ko: "${applicationName} 열기" }),
  });
  const { code, output } = run(root, { userTextFiles: ["App/Shortcuts.swift"], allowlist: [] });
  assert.equal(code, 1);
  assert.match(output, /Shortcuts\.swift:3: AppShortcuts\/\$\{applicationName\} 실행 — no entry in AppShortcuts\.xcstrings/);
  assert.match(output, /1 problem/);
});

function plural(forms) {
  return { variations: { plural: Object.fromEntries(Object.entries(forms).map(([form, value]) => [form, unit(value)])) } };
}

test("accepts plural forms that each read a subset of the arguments", (t) => {
  const root = fixture(t, {
    home: {
      "home.count": {
        localizations: {
          en: plural({ one: "One todo", other: "%lld todos" }),
          ja: plural({ other: "%lld件のTodo" }),
          ko: plural({ other: "할 일 %lld개" }),
        },
      },
    },
  });
  const { code, output } = run(root);
  assert.equal(code, 0, output);
});

test("fails when a translation changes an argument's type or position", (t) => {
  const root = fixture(t, {
    home: {
      "home.count": entry({ en: "%1$@ has %2$lld todos", ja: "%1$@は%2$@件", ko: "%2$@의 할 일 %1$lld개" }),
      "home.plural": {
        localizations: {
          en: plural({ one: "One todo", other: "%lld todos" }),
          ja: plural({ other: "%@件" }),
          ko: plural({ other: "할 일 %lld개" }),
        },
      },
    },
  });
  const { code, output } = run(root);
  assert.equal(code, 1);
  assert.match(output, /home\.count — ja reads %1 object, %2 object, en reads %1 object, %2 integer/);
  assert.match(output, /home\.count — ko reads %1 integer, %2 object, en reads %1 object, %2 integer/);
  assert.match(output, /home\.plural — ja reads %1 object, en reads %1 integer/);
  assert.match(output, /3 problem/);
});

test("fails when a named Image is neither hidden from nor labelled for VoiceOver", (t) => {
  const swift = [
    "HStack {",
    '    Image(systemName: guide.icon)',
    "        .font(.title)",
    "        .frame(width: 24, height: 24)",
    '    Image("google_logo").resizable()',
    '    Image(systemName: "plus").accessibilityHidden(true)',
    "    Image(systemName: icon)",
    "        .foregroundStyle(.red)",
    '        .accessibilityLabel(AppStrings.home("home.title", defaultValue: "Title"))',
    '    Image(decorative: "hero")',
    "    Image(uiImage: photo)",
    "    if flag { Image(systemName: \"checkmark\").padding() } else { EmptyView() }",
    "}",
  ].join("\n");
  const root = fixture(t, { swift, home: { "home.title": TITLE } });
  const { code, output } = run(root);
  assert.equal(code, 1);
  assert.match(output, /View\.swift:2: Image\(systemName: guide\.icon\) has no accessibilityHidden or accessibilityLabel/);
  assert.match(output, /View\.swift:5: Image\("google_logo"\) has no accessibilityHidden/);
  assert.match(output, /View\.swift:12: Image\(systemName: "checkmark"\) has no/);
  assert.match(output, /3 problem/);
});

test("accepts a symbol passed as a DS control's labelled icon and flags it anywhere else", (t) => {
  const label = 'AppStrings.home("home.title", defaultValue: "Title")';
  const swift = [
    "DSButton(",
    '    icon: Image(systemName: "calendar"),',
    `    accessibilityLabel: ${label},`,
    "    variant: .grey,",
    '    accessibilityIdentifier: "a"',
    ") { open() }",
    `DSButton(${label}, icon: Image(systemName: "plus"), accessibilityIdentifier: "b") { add() }`,
    "DSSectionHeader(",
    `    ${label},`,
    "    style: .setting,",
    `    accessory: .order(Image(systemName: "arrow.up.arrow.down"), DSAction(${label}, accessibilityIdentifier: "c") { edit() })`,
    ")",
    'Image(systemName: "star")',
    'DSButton(icon: Image(systemName: "trash"), variant: .grey, accessibilityIdentifier: "d") { remove() }',
    'Card(icon: Image(systemName: "bell"), accessibilityLabel: title)',
    '.order(Image(systemName: "arrow.up"))',
  ].join("\n");
  const root = fixture(t, { swift, home: { "home.title": TITLE } });
  const { code, output } = run(root);
  assert.equal(code, 1);
  assert.match(output, /View\.swift:13: Image\(systemName: "star"\) has no/);
  assert.match(output, /View\.swift:14: Image\(systemName: "trash"\) has no/);
  assert.match(output, /View\.swift:15: Image\(systemName: "bell"\) has no/);
  assert.match(output, /View\.swift:16: Image\(systemName: "arrow\.up"\) has no/);
  assert.match(output, /4 problem/);
});

test("accepts a DSTabItem icon and a conditional DSButton icon, and still flags bare images", (t) => {
  const label = 'AppStrings.home("home.title", defaultValue: "Title")';
  const swift = [
    "private struct MainTabItem: DSTabItem {",
    "    var icon: Image {",
    "        switch tab {",
    '        case .home: Image(systemName: "house")',
    '        case .status: Image(systemName: "checkmark.circle")',
    "        }",
    "    }",
    "    var accessibilityLabel: String { title }",
    '    var badge: Image { Image(systemName: "dot") }',
    "}",
    "struct Row {",
    '    var icon: Image { Image(systemName: "bell") }',
    "}",
    "DSButton(",
    `    ${label},`,
    '    icon: done ? Image(systemName: "checkmark.circle.fill") : nil,',
    '    accessibilityIdentifier: "a"',
    ") { complete() }",
    'DSButton(icon: done ? Image(systemName: "xmark") : nil, variant: .grey, accessibilityIdentifier: "b") { close() }',
    'Image(systemName: "star")',
  ].join("\n");
  const root = fixture(t, { swift, home: { "home.title": TITLE } });
  const { code, output } = run(root);
  assert.equal(code, 1);
  assert.match(output, /View\.swift:9: Image\(systemName: "dot"\) has no/);
  assert.match(output, /View\.swift:12: Image\(systemName: "bell"\) has no/);
  assert.match(output, /View\.swift:19: Image\(systemName: "xmark"\) has no/);
  assert.match(output, /View\.swift:20: Image\(systemName: "star"\) has no/);
  assert.match(output, /4 problem/);
});

test("skips the VoiceOver image rule only in a file that is entirely #if DEBUG", (t) => {
  const debugOnly = ["#if DEBUG", 'Image(systemName: "house.fill")', "#endif", ""].join("\n");
  assert.equal(run(fixture(t, { swift: debugOnly })).code, 0);

  const mixed = ['Image(systemName: "house.fill")', "#if DEBUG", "EmptyView()", "#endif"].join("\n");
  const { code, output } = run(fixture(t, { swift: mixed }));
  assert.equal(code, 1);
  assert.match(output, /View\.swift:1: Image\(systemName: "house\.fill"\) has no accessibilityHidden/);
});

test("fails when a ContentUnavailableView reads its symbol by name", (t) => {
  const swift = [
    'ContentUnavailableView("Empty", systemImage: "archivebox")',
    "ContentUnavailableView {",
    '    Label("Empty", systemImage: "checklist")',
    "} description: { EmptyView() }",
    "ContentUnavailableView {",
    '    Label { Text("Empty") } icon: { Image(systemName: "checklist").accessibilityHidden(true) }',
    "}",
  ].join("\n");
  const root = fixture(t, { swift });
  const { code, output } = run(root);
  assert.equal(code, 1);
  assert.match(output, /View\.swift:1: ContentUnavailableView systemImage: is read by name/);
  assert.match(output, /View\.swift:3: ContentUnavailableView systemImage: is read by name/);
  assert.match(output, /2 problem/);
});
