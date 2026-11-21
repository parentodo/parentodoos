const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const { parseCustomRules } = require("./check-swiftlint-ratchet");

const REPO_ROOT = path.resolve(__dirname, "../..");
const CONFIG = path.join(REPO_ROOT, "parentodo-ios/.swiftlint.yml");
const SOURCES = path.join(REPO_ROOT, "parentodo-ios/Parentodo/Sources");
const EXAMPLES = path.join(REPO_ROOT, "parentodo-ios/ParentodoTests/Lint/LintFixExamples.swift");

const view = (body, extra = "") =>
  "import SwiftUI\n\nstruct Fixture: View {\n" + extra + "    var body: some View {\n" + body + "\n    }\n}\n";
const fn = (body) => "import Foundation\n\nfunc fixture() async {\n" + body + "\n}\n";

// sha: the commit that introduced the copied line. null: no past commit has the mistake, so the
// fixture is written by hand.
const FIXTURES = [
  { rule: "no_print_statement", sha: null, path: "App/Fixture.swift",
    bad: fn('    print("loaded")'), good: fn('    CrashLogger.debugLog("loaded")') },
  { rule: "no_nslog", sha: null, path: "App/Fixture.swift",
    bad: fn('    NSLog("loaded")'), good: fn('    CrashLogger.log("loaded")') },
  { rule: "no_fatal_error", sha: null, path: "Models/Fixture.swift",
    bad: fn('    fatalError("unreachable")'), good: fn("    return") },
  { rule: "no_todo_comment", sha: null, path: "Models/Fixture.swift",
    bad: fn("    // TODO: [#12] retry later"), good: fn("    // Retries come from the caller.") },
  { rule: "no_hardcoded_hex_color", sha: null, path: "Models/Fixture.swift",
    bad: fn('    _ = "#FFAA00"'), good: fn('    _ = "inkSecondary"') },
  { rule: "no_raw_hex_color_in_views", sha: null, path: "Views/Fixture/Fixture.swift",
    bad: view("        Text(\"a\").foregroundStyle(Color(red: 0.9, green: 0.9, blue: 0.9))"),
    good: view("        Text(\"a\").foregroundStyle(DSColor.inkSecondary)") },
  { rule: "view_raw_color", sha: "d8e8575c", from: "Views/Auth/LoginSheet.swift:51", path: "Views/Fixture/Fixture.swift",
    bad: view("        Rectangle()\n        .shadow(color: .black.opacity(0.06), radius: 16, y: -6)"),
    good: view("        Rectangle()\n        .dsSurface(.dialog)") },
  { rule: "no_foreground_color", sha: "e1f437ea", from: "Views/Filter/FilterView.swift:30", path: "Views/Fixture/Fixture.swift",
    bad: view("        Image(systemName: \"xmark\")\n                        .foregroundColor(DSColor.iconPrimary)"),
    good: view("        Image(systemName: \"xmark\")\n                        .foregroundStyle(DSColor.iconPrimary)") },
  { rule: "no_magic_number_in_view", sha: "10a2f0a3", from: "Views/Shared/GuideTodoTitlePreview.swift:152", path: "Views/Fixture/Fixture.swift",
    bad: view("        Rectangle()\n                    .frame(height: 255)"),
    good: view("        Rectangle()\n                    .frame(height: DSControlHeight.contentCard)") },
  { rule: "view_raw_font", sha: "fd09c196", from: "Views/Auth/LoginSheet.swift:97", path: "Views/Fixture/Fixture.swift",
    bad: view("        Text(\"a\")\n            .font(.system(size: providerLabelSize, weight: .medium))", "    let providerLabelSize: CGFloat = 17\n"),
    good: view("        Text(\"a\").dsText(.body)") },
  { rule: "view_raw_opacity", sha: "fcaa9e83", from: "Views/Shared/GuideTodoTitlePreview.swift:158", path: "Views/Fixture/Fixture.swift",
    bad: view("        LinearGradient(colors: [DSColor.fillCream.opacity(0.35)], startPoint: .top, endPoint: .bottom)"),
    good: view("        LinearGradient(colors: [DSColor.fillCream.opacity(DSOpacity.disabled)], startPoint: .top, endPoint: .bottom)") },
  { rule: "no_size_category", sha: "6551615e", from: "Views/Onboarding/ChildCountCard.swift:10", path: "Views/Fixture/Fixture.swift",
    bad: view("        Text(sizeCategory.isAccessibilityCategory ? \"a\" : \"b\")", "    @Environment(\\.sizeCategory) private var sizeCategory\n"),
    good: view("        Text(dynamicTypeSize.isAccessibilitySize ? \"a\" : \"b\")", "    @Environment(\\.dynamicTypeSize) private var dynamicTypeSize\n") },
  { rule: "no_uiscreen_main", sha: null, path: "Views/Fixture/Fixture.swift",
    bad: view("        Rectangle().frame(width: UIScreen.main.bounds.width)"),
    good: view("        Rectangle().frame(maxWidth: .infinity)") },
  { rule: "no_viewthatfits", sha: "ef2842cf", from: "DesignSystem/Components/Modal.swift:63", path: "DesignSystem/Components/Fixture.swift",
    bad: view("        ViewThatFits(in: .horizontal) {\n            HStack { Text(\"a\") }\n            VStack { Text(\"a\") }\n        }"),
    good: view("        DSModalButtonLayout(rowSpacing: DSSpacing.space24, stackSpacing: DSSpacing.space20) { Text(\"a\") }") },
  { rule: "view_timer_task", sha: "d8bab83d", from: "Views/Main/HomeView.swift:189", path: "Views/Fixture/Fixture.swift",
    bad: view("        Button(\"a\") {\n            Task { @MainActor in\n                try? await Task.sleep(for: .seconds(voiceOverEnabled ? 45 : 10))\n            }\n        }", "    let voiceOverEnabled = false\n"),
    good: view("        Text(\"a\")\n            .task(id: voiceOverEnabled) { try? await Task.sleep(for: .seconds(voiceOverEnabled ? 45 : 10)) }", "    let voiceOverEnabled = false\n") },
  { rule: "view_timer_task", sha: null, path: "Views/Fixture/Fixture.swift",
    bad: view("        Button(\"a\") {\n            Task {\n                // let the toast show first\n                CrashLogger.log(\"toast shown\")\n                try? await Task.sleep(for: .seconds(2))\n            }\n        }"),
    good: view("        Text(\"a\")\n            .task(id: 1) {\n                // let the toast show first\n                try? await Task.sleep(for: .seconds(2))\n            }") },
  { rule: "view_task_in_lifecycle", sha: null, path: "Views/Fixture/Fixture.swift",
    bad: view("        Text(\"a\")\n            .onChange(of: value) { _, newValue in\n                Task { await load(newValue) }\n            }", "    let value = 0\n    func load(_ value: Int) async {}\n"),
    good: view("        Text(\"a\")\n            .task(id: value) { await load(value) }", "    let value = 0\n    func load(_ value: Int) async {}\n") },
  { rule: "sleep_duration", sha: "6551615e", from: "Views/Onboarding/OnboardingFlowView.swift:174", path: "Models/Fixture.swift",
    bad: fn("            try? await Task.sleep(nanoseconds: 700_000_000)"),
    good: fn("            try? await Task.sleep(for: .milliseconds(700))") },
  { rule: "accessibility_id_kebab_case", sha: null, path: "Views/Fixture/Fixture.swift",
    bad: view("        Text(\"a\").accessibilityIdentifier(\"homeAddTodo_\\(id)\")", "    let id = 1\n"),
    good: view("        Text(\"a\").accessibilityIdentifier(\"home-add-todo-\\(id)\")", "    let id = 1\n") },
  { rule: "no_published_wrapper", sha: null, path: "ViewModels/Fixture.swift",
    bad: "import Combine\n\nfinal class Fixture: ObservableObject {\n    @Published var count = 0\n}\n",
    good: "import Observation\n\n@Observable final class Fixture {\n    var count = 0\n}\n" },
  { rule: "no_stateobject", sha: null, path: "Views/Fixture/Fixture.swift",
    bad: view("        Text(\"a\")", "    @StateObject private var model = Model()\n"),
    good: view("        Text(\"a\")", "    @State private var model = Model()\n") },
  { rule: "no_observedobject", sha: null, path: "Views/Fixture/Fixture.swift",
    bad: view("        Text(\"a\")", "    @ObservedObject var model: Model\n"),
    good: view("        Text(\"a\")", "    let model: Model\n") },
  { rule: "ds_component_raw_value", sha: null, path: "DesignSystem/Components/Fixture.swift",
    bad: view("        Text(\"a\").padding(12)"), good: view("        Text(\"a\").padding(DSSpacing.space12)") },
  { rule: "ds_component_raw_color", sha: null, path: "DesignSystem/Components/Fixture.swift",
    bad: view("        Rectangle().fill(Color.black)"), good: view("        Rectangle().fill(DSColor.fillPrimary)") },
  { rule: "ds_component_raw_font", sha: null, path: "DesignSystem/Components/Fixture.swift",
    bad: view("        Text(\"a\").font(.body)"), good: view("        Text(\"a\").dsText(.body)") },
  { rule: "ds_component_raw_surface", sha: null, path: "DesignSystem/Components/Fixture.swift",
    bad: view("        Text(\"a\").cornerRadius(DSRadius.cardLarge)"), good: view("        Text(\"a\").dsSurface(.sectionCard)") },
];

function lintFixtures() {
  const root = fs.realpathSync(fs.mkdtempSync(path.join(os.tmpdir(), "swiftlint-rules-")));
  const files = [];
  FIXTURES.forEach((fixture, index) => {
    for (const kind of ["bad", "good"]) {
      const file = path.join(root, kind, String(index), "Parentodo/Sources", fixture.path);
      fs.mkdirSync(path.dirname(file), { recursive: true });
      fs.writeFileSync(file, fixture[kind]);
      files.push(file);
    }
  });
  // File paths, not the directory: SwiftLint applies the config's "included" to a directory.
  const run = spawnSync("swiftlint", ["lint", "--quiet", "--no-cache", "--reporter", "json", "--config", CONFIG, ...files], {
    encoding: "utf8",
    maxBuffer: 64 * 1024 * 1024,
  });
  assert.equal(run.error, undefined, "swiftlint must be installed (brew install swiftlint)");
  const hits = new Map();
  for (const v of JSON.parse(run.stdout || "[]")) {
    const rel = path.relative(root, v.file).split(path.sep);
    const key = rel[0] + "/" + rel[1];
    if (!hits.has(key)) hits.set(key, []);
    hits.get(key).push(v.rule_id);
  }
  fs.rmSync(root, { recursive: true, force: true });
  return hits;
}

const rules = parseCustomRules(fs.readFileSync(CONFIG, "utf8"));
const hits = lintFixtures();

test("every custom rule has a fixture, so no rule can match nothing", () => {
  const covered = new Set(FIXTURES.map((f) => f.rule));
  const missing = [...rules.keys()].filter((id) => !covered.has(id));
  assert.deepEqual(missing, []);
  const unknown = FIXTURES.map((f) => f.rule).filter((id) => !rules.has(id));
  assert.deepEqual(unknown, []);
});

FIXTURES.forEach((fixture, index) => {
  const origin = fixture.sha ? "the line from " + fixture.sha + " (" + fixture.from + ")" : "a hand-written mistake";
  test(fixture.rule + " fails on " + origin + " and passes on the fix", () => {
    assert.ok((hits.get("bad/" + index) || []).includes(fixture.rule), fixture.rule + " did not fire on its bad fixture");
    assert.deepEqual(hits.get("good/" + index) || [], [], "the good fixture must lint clean");
  });
});

test("every custom rule blocks: severity error, an id and a Fix line", () => {
  for (const rule of rules.values()) {
    assert.equal(rule.severity, "error", rule.id + " must be severity error");
    assert.match(rule.message, /\[LINT:[A-Z0-9_]+\]/, rule.id + " message needs [LINT:ID]");
    assert.match(rule.message, /Fix:/, rule.id + " message needs a Fix line");
  }
});

test("every Example line in a lint message is compiled in LintFixExamples.swift", () => {
  const examples = fs.readFileSync(EXAMPLES, "utf8");
  const lines = [...rules.values()].flatMap((rule) =>
    rule.message.split("\n").filter((l) => l.startsWith("Example: ")).map((l) => [rule.id, l.slice(9).trim()]),
  );
  assert.ok(lines.length >= 8, "expected the Example lines, found " + lines.length);
  for (const [id, example] of lines) {
    assert.ok(examples.includes(example), id + ": '" + example + "' is not in ParentodoTests/Lint/LintFixExamples.swift");
  }
});

test("every design-system symbol a lint message names exists in Sources", () => {
  const sources = [];
  const walk = (dir) => {
    for (const entry of fs.readdirSync(dir, { withFileTypes: true })) {
      const full = path.join(dir, entry.name);
      if (entry.isDirectory()) walk(full);
      else if (entry.name.endsWith(".swift")) sources.push(fs.readFileSync(full, "utf8"));
    }
  };
  walk(SOURCES);
  const text = sources.join("\n");
  const missing = [];
  for (const rule of rules.values()) {
    for (const [, type, member] of rule.message.matchAll(/\b((?:DS[A-Z]\w*)|CrashLogger)(?:\.(\w+)(?![\w*]))?/g)) {
      if (member === "swift") continue;
      if (!new RegExp("\\b(enum|struct|class|extension|protocol)\\s+" + type + "\\b").test(text)) missing.push(rule.id + ": " + type);
      if (member && !new RegExp("\\b(let|var|func|case)\\s+([^\\n]*\\s)?" + member + "\\b").test(text)) missing.push(rule.id + ": " + type + "." + member);
    }
  }
  assert.deepEqual(missing, []);
});
