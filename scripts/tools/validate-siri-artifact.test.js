const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const test = require("node:test");

const validator = path.join(__dirname, "validate-siri-artifact.js");
const actions = ["CaptureFuzzyTodoIntent", "OpenParentodoIntent", "CaptureFuzzyTodoToolIntent", "CaptureExactTodoToolIntent"];
const shortcuts = ["CaptureFuzzyTodoIntent", "OpenParentodoIntent"];
const tools = ["CaptureFuzzyTodoToolIntent", "CaptureExactTodoToolIntent"];

function fixture(t) {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), "parentodo-siri-artifact-"));
  t.after(() => fs.rmSync(root, { recursive: true, force: true }));
  const app = path.join(root, "Parentodo.app");
  const bin = path.join(root, "bin");
  const write = (relative, contents) => {
    const file = path.join(app, relative);
    fs.mkdirSync(path.dirname(file), { recursive: true });
    fs.writeFileSync(file, contents);
  };
  write("Info.plist", JSON.stringify({ CFBundleIdentifier: "com.2pac.parentodo.dev", CFBundleExecutable: "Parentodo", DTXcode: "2730", DTXcodeBuild: "27C5020n" }));
  write("Parentodo", "executable fixture");
  write("Metadata.appintents/version.json", JSON.stringify({ toolsVersion: "27C5020n", version: "3.0" }));
  write("Metadata.appintents/Skills.skillsc", "compiled skill fixture");
  write("Metadata.appintents/extract.actionsdata", JSON.stringify({
    actions: Object.fromEntries(actions.map((identifier) => [identifier, { identifier }])),
    autoShortcutProviderMangledName: "9Parentodo0A12AppShortcutsV",
    autoShortcuts: [
      { actionIdentifier: "CaptureFuzzyTodoIntent", phraseTemplates: [{ key: "${applicationName}에 투두 추가하고 싶어" }] },
      { actionIdentifier: "OpenParentodoIntent", phraseTemplates: [{ key: "${applicationName} 열기" }] },
    ],
  }));
  for (const locale of ["en", "ko", "ja"]) write(`${locale}.lproj/nlu.appintents/nlu.lzfse`, "trained phrases fixture");
  const analysisPath = path.join(root, "analysis.json");
  fs.writeFileSync(analysisPath, JSON.stringify({
    toolbox: { tools: tools.map((identifier) => ({ identifier })), skills: [{ identifier: "fuzzy-period-capture" }, { identifier: "add-todo-exact-day" }] },
    summary: { findingCounts: {} },
  }));
  fs.mkdirSync(bin);
  const executable = (name, body) => fs.writeFileSync(path.join(bin, name), `#!/usr/bin/env node\n${body}`, { mode: 0o755 });
  executable("plutil", `const fs = require('node:fs'); require('node:assert/strict').deepEqual(process.argv.slice(2, -1), ['-convert', 'json', '-o', '-']); process.stdout.write(fs.readFileSync(process.argv.at(-1)));`);
  executable("codesign", `require('node:assert/strict').deepEqual(process.argv.slice(2, -1), ['--verify', '--deep', '--strict']); require('node:fs').appendFileSync(process.env.COMMAND_LOG, 'codesign\\n'); process.exit(Number(process.env.CODESIGN_RC || 0));`);
  executable("xcrun", `
const fs = require('node:fs');
require('node:assert/strict').equal(process.argv[2], 'sirimetadataanalyzer');
require('node:assert/strict').deepEqual(process.argv.slice(4), ['--format', 'json']);
fs.appendFileSync(process.env.COMMAND_LOG, 'analyzer\\n');
if (process.env.MUTATE_APP === '1') fs.appendFileSync(require('node:path').join(process.argv[3], 'Parentodo'), 'changed');
process.stdout.write(fs.readFileSync(process.env.ANALYSIS_PATH));
process.exit(Number(process.env.ANALYZER_RC || 0));
`);
  return { root, app, bin, write, analysisPath, commandLog: path.join(root, "commands.log") };
}

function run(f, environment = {}) {
  return spawnSync(process.execPath, [validator, f.app], {
    encoding: "utf8",
    env: { ...process.env, PATH: `${f.bin}${path.delimiter}${process.env.PATH}`, ANALYSIS_PATH: f.analysisPath, COMMAND_LOG: f.commandLog, ...environment },
  });
}

function editJSON(file, change) {
  const value = JSON.parse(fs.readFileSync(file, "utf8"));
  change(value);
  fs.writeFileSync(file, JSON.stringify(value));
}

test("device builds disable the preview link that overwrites intent dependencies", () => {
  assert.match(fs.readFileSync(path.join(__dirname, "../../parentodo-ios/project.yml"), "utf8"), /^\s+"ENABLE_DEBUG_DYLIB\[sdk=iphoneos\*\]": NO$/m);
});

test("complete artifact emits a receipt bound to the exact app bytes", (t) => {
  const f = fixture(t);
  const result = run(f);
  assert.equal(result.status, 0, result.stderr);
  const receipt = JSON.parse(result.stdout);
  assert.equal(receipt.appPath, fs.realpathSync(f.app));
  assert.match(receipt.sha256, /^[0-9a-f]{64}$/);
  assert.deepEqual(receipt.actions, actions);
  assert.deepEqual(receipt.shortcuts, shortcuts);
  assert.deepEqual(receipt.tools, tools);
  assert.deepEqual(receipt.skills, ["fuzzy-period-capture", "add-todo-exact-day"]);
  assert.equal(fs.readFileSync(f.commandLog, "utf8"), "codesign\nanalyzer\n");
});

const mutations = [
  ["missing actionsdata", (f) => fs.rmSync(path.join(f.app, "Metadata.appintents/extract.actionsdata"))],
  ["empty actionsdata", (f) => f.write("Metadata.appintents/extract.actionsdata", "")],
  ["malformed actionsdata", (f) => f.write("Metadata.appintents/extract.actionsdata", "{")],
  ["empty metadata object", (f) => f.write("Metadata.appintents/extract.actionsdata", "{}")],
  ["missing compiled skill", (f) => fs.rmSync(path.join(f.app, "Metadata.appintents/Skills.skillsc"))],
  ["empty compiled skill", (f) => f.write("Metadata.appintents/Skills.skillsc", "")],
  ["missing Korean phrases", (f) => fs.rmSync(path.join(f.app, "ko.lproj/nlu.appintents/nlu.lzfse"))],
  ["copied raw skill", (f) => fs.mkdirSync(path.join(f.app, "Skills.skillsbundle"))],
  ["wrong app identity", (f) => editJSON(path.join(f.app, "Info.plist"), (v) => { v.CFBundleIdentifier = "other.app"; })],
  ["stale generator version", (f) => editJSON(path.join(f.app, "Metadata.appintents/version.json"), (v) => { v.toolsVersion = "old"; })],
  ["missing provider", (f) => editJSON(path.join(f.app, "Metadata.appintents/extract.actionsdata"), (v) => { delete v.autoShortcutProviderMangledName; })],
  ["empty shortcut phrases", (f) => editJSON(path.join(f.app, "Metadata.appintents/extract.actionsdata"), (v) => { v.autoShortcuts[0].phraseTemplates = []; })],
  ["missing Korean add phrase", (f) => editJSON(path.join(f.app, "Metadata.appintents/extract.actionsdata"), (v) => { v.autoShortcuts[0].phraseTemplates = [{ key: "${applicationName} fixture" }]; })],
  ["unexported skill", (f) => editJSON(f.analysisPath, (v) => { v.toolbox.skills = []; })],
  ["malformed analyzer output", (f) => fs.writeFileSync(f.analysisPath, "{")],
];
for (const identifier of actions) mutations.push([`missing action ${identifier}`, (f) => editJSON(path.join(f.app, "Metadata.appintents/extract.actionsdata"), (v) => { delete v.actions[identifier]; })]);
for (const identifier of shortcuts) mutations.push([`missing shortcut ${identifier}`, (f) => editJSON(path.join(f.app, "Metadata.appintents/extract.actionsdata"), (v) => { v.autoShortcuts = v.autoShortcuts.filter((s) => s.actionIdentifier !== identifier); })]);
for (const identifier of tools) mutations.push([`unexported tool ${identifier}`, (f) => editJSON(f.analysisPath, (v) => { v.toolbox.tools = v.toolbox.tools.filter((tool) => tool.identifier !== identifier); })]);

for (const [name, mutate] of mutations) {
  test(`rejects ${name}`, (t) => {
    const f = fixture(t);
    mutate(f);
    const result = run(f);
    assert.notEqual(result.status, 0);
    assert.match(result.stderr, /Siri artifact rejected:/);
    assert.equal(result.stdout, "");
  });
}

for (const [name, environment] of [
  ["invalid signature", { CODESIGN_RC: "1" }],
  ["analyzer failure", { ANALYZER_RC: "2" }],
  ["mutation during verification", { MUTATE_APP: "1" }],
]) {
  test(`rejects ${name}`, (t) => {
    const result = run(fixture(t), environment);
    assert.notEqual(result.status, 0);
    assert.match(result.stderr, /Siri artifact rejected:/);
    assert.equal(result.stdout, "");
  });
}

test("Xcode 26 builds skip the Siri checks and say so in the receipt", (t) => {
  const f = fixture(t);
  editJSON(path.join(f.app, "Info.plist"), (v) => { v.DTXcode = "2660"; });
  fs.rmSync(path.join(f.app, "Metadata.appintents/Skills.skillsc"));
  const result = run(f);
  assert.equal(result.status, 0, result.stderr);
  assert.match(result.stderr, /Siri artifact check skipped: built with Xcode 2660/);
  const receipt = JSON.parse(result.stdout);
  assert.equal(receipt.skipped, "Siri skills need Xcode 27");
  assert.equal(receipt.xcode, "2660");
  assert.equal(fs.existsSync(f.commandLog), false);
});

test("Xcode 26 builds still reject the wrong app identity", (t) => {
  const f = fixture(t);
  editJSON(path.join(f.app, "Info.plist"), (v) => { v.DTXcode = "2660"; v.CFBundleIdentifier = "other.app"; });
  const result = run(f);
  assert.notEqual(result.status, 0);
  assert.match(result.stderr, /Siri artifact rejected:/);
  assert.equal(result.stdout, "");
});
