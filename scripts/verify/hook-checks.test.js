const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const test = require("node:test");

const root = path.join(__dirname, "..", "..");

// A small git repo with the layout the checks expect and a copy of one check, so a fixture can be staged without
// touching this repo's index. files: path -> content.
function sandbox(t, check, files, copies = []) {
  const repo = fs.mkdtempSync(path.join(os.tmpdir(), "parentodo-hook-checks-"));
  t.after(() => fs.rmSync(repo, { recursive: true, force: true }));
  const git = (...args) => spawnSync("git", args, { cwd: repo, encoding: "utf8" });
  git("init", "-q", "-b", "lane");
  git("config", "user.email", "test@example.com");
  git("config", "user.name", "Test");
  for (const file of [`scripts/verify/checks.d/${check}`, ...copies]) {
    fs.mkdirSync(path.dirname(path.join(repo, file)), { recursive: true });
    fs.copyFileSync(path.join(root, file), path.join(repo, file));
  }
  for (const [file, content] of Object.entries(files)) {
    fs.mkdirSync(path.dirname(path.join(repo, file)), { recursive: true });
    fs.writeFileSync(path.join(repo, file), content);
  }
  git("add", "-A");
  const run = (mode) => spawnSync("bash", [path.join(repo, "scripts/verify/checks.d", check), mode], { cwd: repo, encoding: "utf8" });
  return { repo, git, run };
}

const realCheck = (check, mode) => spawnSync("bash", [path.join(root, "scripts/verify/checks.d", check), mode], { cwd: root, encoding: "utf8" });

// --- 10-swiftlint ---
// ScheduleResolver+Resolution.swift:68 at e9375c42 (the parent of 499e84f9, which wrapped it): 136 columns. The dead
// .githooks hook never saw it, and the lint failure surfaced later on a build Mac.
const LONG_LINE_E9375C42 = [
  "struct ScheduleDateRange { let start: Int; let end: Int }",
  "enum Resolver {",
  "    static func lastCoveredDay(start: Int, pastEnd: Int, calendar: Int) -> Int { pastEnd }",
  "    static func range(startDate: Int, pastEnd: Int, calendar: Int) -> ScheduleDateRange {",
  "            return ScheduleDateRange(start: startDate, end: Self.lastCoveredDay(start: startDate, pastEnd: pastEnd, calendar: calendar))",
  "    }",
  "}",
  "",
].join("\n");
// The sandbox file name is not the real one: the fixture is the line, and no app source is read.
const SWIFT = "parentodo-ios/Parentodo/Sources/Models/LongLine.swift";

test("10-swiftlint refuses the 136-column line of e9375c42, staged or in the tree", (t) => {
  const { run } = sandbox(t, "10-swiftlint.sh", { [SWIFT]: LONG_LINE_E9375C42 }, ["parentodo-ios/.swiftlint.yml"]);
  for (const mode of ["--staged", "--all"]) {
    const result = run(mode);
    assert.equal(result.status, 1, result.stdout + result.stderr);
    assert.match(result.stdout, /SWIFTLINT: Line Length Violation: .*136 characters \(line_length\) at parentodo-ios\/Parentodo\/Sources\/Models\/LongLine\.swift:5\. Fix: /);
  }
});

test("10-swiftlint passes the wrapped line of 499e84f9 and ignores a Swift file outside the app sources", (t) => {
  const wrapped = LONG_LINE_E9375C42.replace("pastEnd: pastEnd, calendar: calendar))", "pastEnd: pastEnd,\n                calendar: calendar))");
  const { run } = sandbox(t, "10-swiftlint.sh", { [SWIFT]: wrapped, "tools/Other.swift": LONG_LINE_E9375C42 }, ["parentodo-ios/.swiftlint.yml"]);
  const result = run("--staged");
  assert.equal(result.status, 0, result.stdout + result.stderr);
});

// --- 12-project-yml ---
// project.yml at ead6ea9d (the first commit of the app) set the bundle id through bundleIdPrefix.
const YML_OK = "name: Parentodo\ntargets:\n  Parentodo:\n    settings:\n      configs:\n        Debug:\n          PRODUCT_BUNDLE_IDENTIFIER: com.2pac.parentodo.dev\n";

test("12-project-yml refuses bundleIdPrefix, a missing bundle id, and broken YAML", (t) => {
  const prefix = sandbox(t, "12-project-yml.sh", { "parentodo-ios/project.yml": `name: Parentodo\noptions:\n  bundleIdPrefix: com.parentodo\n${YML_OK.slice(16)}` });
  const refused = prefix.run("--staged");
  assert.equal(refused.status, 1, refused.stdout + refused.stderr);
  assert.match(refused.stdout, /PROJECT-YML: bundleIdPrefix .* at parentodo-ios\/project\.yml:3\. Fix: delete that line/);

  const missing = sandbox(t, "12-project-yml.sh", { "parentodo-ios/project.yml": "name: Parentodo\ntargets:\n  Parentodo:\n    type: application\n" });
  assert.match(missing.run("--all").stdout, /PROJECT-YML: no target sets an explicit PRODUCT_BUNDLE_IDENTIFIER/);

  const broken = sandbox(t, "12-project-yml.sh", { "parentodo-ios/project.yml": `${YML_OK}  Bad: [unclosed\n` });
  const result = broken.run("--all");
  assert.equal(result.status, 1);
  assert.match(result.stdout, /PROJECT-YML: the file is not valid YAML/);
});

test("12-project-yml passes a sound file, skips --staged when project.yml is not staged, and passes today's tree", (t) => {
  const { run, git } = sandbox(t, "12-project-yml.sh", { "parentodo-ios/project.yml": YML_OK });
  assert.equal(run("--staged").status, 0);
  git("commit", "-q", "--no-verify", "-m", "seed");
  assert.equal(run("--staged").status, 0);
  const real = realCheck("12-project-yml.sh", "--all");
  assert.equal(real.status, 0, real.stdout + real.stderr);
});

// --- 13-doc-source-paths ---
// docs/architecture/Guide.md before ff3f1a21 named Sources/Repositories/TodoMutationOperationGuideCodecRepository.swift,
// a file that no longer existed; ff3f1a21 fixed the docs and put the gate in the .githooks hook that no clone ran.
test("13-doc-source-paths refuses the stale path ff3f1a21 fixed and names the document", (t) => {
  const stale = "# Guide\n\nSource: `parentodo-ios/Parentodo/Sources/Repositories/TodoMutationOperationGuideCodecRepository.swift`\n";
  const { run } = sandbox(t, "13-doc-source-paths.sh", { "docs/architecture/Guide.md": stale }, ["scripts/verify/check-doc-source-paths.sh"]);
  for (const mode of ["--staged", "--all"]) {
    const result = run(mode);
    assert.equal(result.status, 1, result.stdout + result.stderr);
    assert.match(result.stdout, /DOC-PATH: .*\(parentodo-ios\/Parentodo\/Sources\/Repositories\/TodoMutationOperationGuideCodecRepository\.swift\) at docs\/architecture\/Guide\.md:1\. Fix: /);
  }
});

test("13-doc-source-paths passes when the named file exists, and on today's tree", (t) => {
  const doc = "# Foo\n\nSource: `parentodo-ios/Parentodo/Sources/Models/Foo.swift`\n";
  const { run } = sandbox(t, "13-doc-source-paths.sh", { "docs/Foo.md": doc, "parentodo-ios/Parentodo/Sources/Models/Foo.swift": "struct Foo {}\n" }, ["scripts/verify/check-doc-source-paths.sh"]);
  assert.equal(run("--staged").status, 0);
  const real = realCheck("13-doc-source-paths.sh", "--all");
  assert.equal(real.status, 0, real.stdout + real.stderr);
});
