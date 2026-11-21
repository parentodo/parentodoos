"use strict";
const assert = require("node:assert/strict");
const test = require("node:test");
const { run, otelPin, emulatorLiterals, displayName, fonts, toolWords, testReferences } = require("./check-repo-guards");

function ctx(files) {
  return { files: Object.keys(files), read: (rel) => (rel in files ? files[rel] : null) };
}

const LIFECYCLE = "parentodo-ios/Parentodo/Sources/Repositories/TodoLifecycleAPIClientRepository.swift";
const ENDPOINTS = "parentodo-ios/Parentodo/Sources/Models/EmulatorEndpoints.swift";

test("FN_OTEL_PIN: a caret range fails, the exact pin passes", () => {
  const bad = ctx({ "functions/package.json": '{\n  "dependencies": {\n    "@opentelemetry/api": "^1.9.0"\n  }\n}' });
  const problems = otelPin(bad);
  assert.equal(problems.length, 1);
  assert.match(problems[0], /^FN_OTEL_PIN: @opentelemetry\/api is '\^1\.9\.0', not exact 1\.9\.0 at functions\/package\.json:3\. Fix: set/);
  assert.deepEqual(otelPin(ctx({ "functions/package.json": '{"dependencies":{"@opentelemetry/api":"1.9.0"}}' })), []);
});

// Past mistake: 75fdd05b wrote the emulator address into a URL string, bypassing the port offset.
test("EMULATOR_PORT_LITERAL: a hard-coded 127.0.0.1:5001 URL (75fdd05b) fails; EmulatorEndpoints may hold it", () => {
  const files = {
    [LIFECYCLE]: '            baseURL = "http://127.0.0.1:5001/\\(projectID)/us-central1/restoreMember"\n',
    [ENDPOINTS]: 'static let host = "127.0.0.1"\nstatic let defaultFunctionsPort = 5001\n',
  };
  const problems = emulatorLiterals(ctx(files));
  assert.equal(problems.length, 1);
  assert.match(problems[0], /^EMULATOR_PORT_LITERAL: emulator address .* written in code at .*TodoLifecycleAPIClientRepository\.swift:1\. Fix: use EmulatorEndpoints\.host/);
});

// Past mistake: c43c31c3 added a Korean display name; any language that drifts from project.yml breaks Siri's app match.
test("DISPLAY_NAME: a localized name that differs from project.yml fails", () => {
  const files = {
    "parentodo-ios/project.yml": '        INFOPLIST_KEY_CFBundleDisplayName: "ParenTodo"\n',
    "parentodo-ios/Parentodo/Resources/ko.lproj/InfoPlist.strings": '"CFBundleDisplayName" = "패런투두";\n',
    "parentodo-ios/Parentodo/Resources/ja.lproj/InfoPlist.strings": '"CFBundleDisplayName" = "ParenTodo";\n',
  };
  const problems = displayName(ctx(files));
  assert.equal(problems.length, 1);
  assert.match(problems[0], /ko\.lproj\/InfoPlist\.strings names the app '패런투두' but .*project\.yml says 'ParenTodo'/);
});

test("FONT_REGISTERED: a bundled font missing from UIAppFonts fails, and a dead entry fails", () => {
  const plist = "<key>UIAppFonts</key>\n<array>\n<string>A.ttf</string>\n<string>Gone.ttf</string>\n</array>";
  const files = {
    "parentodo-ios/Parentodo/Resources/Info.plist": plist,
    "parentodo-ios/Parentodo/Resources/Fonts/A.ttf": "",
    "parentodo-ios/Parentodo/Resources/Fonts/B.ttf": "",
  };
  const problems = fonts(ctx(files));
  assert.equal(problems.length, 2);
  assert.match(problems[0], /font B\.ttf is bundled but not in UIAppFonts/);
  assert.match(problems[1], /lists Gone\.ttf, which is not in/);
});

test("TOOL_WORDS: agent-tool names in scripts and AGENTS docs fail; the modularity walker is allowed", () => {
  const files = {
    "scripts/build/x.sh": "# the orca worker leases a slot\n",
    "docs-only/AGENTS.md": "run omo lanes\n",
    "scripts/verify/check-modularity.js": '  ".omc",\n  ".omx",\n',
    "scripts/build/clean.sh": "# omoplata is fine\n",
  };
  const problems = toolWords(ctx(files));
  assert.equal(problems.length, 2);
  assert.match(problems[0], /'orca' names an agent tool at scripts\/build\/x\.sh:1\. Fix:/);
});

// Review misc-r2 nit 4: an allow used to hide the whole line, so a real tool word beside the allowed name passed.
test("TOOL_WORDS: an allowed name does not hide a tool word on the same line", () => {
  const rel = "scripts/review/review-receipt-identity.test.js";
  assert.deepEqual(toolWords(ctx({ [rel]: 'const reviewer = "omo-native-code-reviewer";\n' })), []);
  const problems = toolWords(ctx({ [rel]: 'const reviewer = "omo-native-code-reviewer"; // ran in omx\n' }));
  assert.equal(problems.length, 1);
  assert.match(problems[0], /^TOOL_WORDS: 'omx' names an agent tool at scripts\/review\/review-receipt-identity\.test\.js:1\./);
});

// Past mistake: docs/policies/operations/simulator-debugging.md at 531a63e8 line 137 told agents to run
// -only-testing:ParentodoUITests/LoginUITest/testFullOnboarding; that class no longer exists.
test("TEST_REFERENCE: a dead UI test name in docs (531a63e8) fails; a live one passes", () => {
  const files = {
    "docs/policies/operations/simulator-debugging.md": "  -only-testing:ParentodoUITests/LoginUITest/testFullOnboarding \\\n",
    ".agents/skills/verify-onboarding/SKILL.md": "-only-testing:ParentodoUITests/UserFlowUITests/testFlow\n",
    "parentodo-ios/ParentodoUITests/UserFlowUITests.swift": "final class UserFlowUITests {\n  func testFlow() {}\n}\n",
  };
  const problems = testReferences(ctx(files));
  assert.equal(problems.length, 1);
  assert.match(problems[0], /^TEST_REFERENCE: LoginUITest is not a test type in ParentodoUITests at docs\/policies\/operations\/simulator-debugging\.md:1\. Fix:/);
  files["parentodo-ios/ParentodoUITests/UserFlowUITests.swift"] = "final class UserFlowUITests {\n  func testOther() {}\n}\n";
  assert.match(testReferences(ctx(files))[1], /UserFlowUITests\/testFlow does not exist/);
});

test("run applies every rule to an empty tree without throwing", () => {
  assert.deepEqual(run(ctx({})), []);
});
