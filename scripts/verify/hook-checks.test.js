const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const test = require("node:test");

const root = path.join(__dirname, "..", "..");
// A check run by hand finds its tree from its own path; the runner's variable must not leak in from an outer hook.
const baseEnv = { ...process.env };
for (const name of ["PARENTODO_CHECK_ROOT", "GIT_DIR", "GIT_INDEX_FILE", "GIT_WORK_TREE", "GIT_PREFIX"]) delete baseEnv[name];

// A PATH that holds only the named commands, to show what a check says on a machine without the others.
function pathWith(t, commands) {
  const bin = fs.mkdtempSync(path.join(os.tmpdir(), "parentodo-hook-checks-bin-"));
  t.after(() => fs.rmSync(bin, { recursive: true, force: true }));
  for (const command of commands) {
    const found = spawnSync("bash", ["-c", `command -v ${command}`], { encoding: "utf8" }).stdout.trim();
    assert.ok(found.startsWith("/"), `${command} is not on this machine`);
    fs.symlinkSync(found, path.join(bin, command));
  }
  return bin;
}

// A small git repo with the layout the checks expect and a copy of one check, so a fixture can be staged without
// touching this repo's index. files: path -> content.
function sandbox(t, check, files, copies = []) {
  const repo = fs.mkdtempSync(path.join(os.tmpdir(), "parentodo-hook-checks-"));
  t.after(() => fs.rmSync(repo, { recursive: true, force: true }));
  const git = (...args) => spawnSync("git", args, { cwd: repo, encoding: "utf8" });
  git("init", "-q", "-b", "lane");
  git("config", "user.email", "test@example.com");
  git("config", "user.name", "Test");
  for (const file of [`scripts/verify/checks.d/${check}`, "scripts/verify/lib/changed-paths.js", "scripts/verify/lib/select.js", "scripts/verify/lib/select.sh", "scripts/verify/lib/run-check.sh", "scripts/verify/lib/tree-bytes.js", ...copies]) {
    fs.mkdirSync(path.dirname(path.join(repo, file)), { recursive: true });
    fs.copyFileSync(path.join(root, file), path.join(repo, file));
  }
  for (const [file, content] of Object.entries(files)) {
    fs.mkdirSync(path.dirname(path.join(repo, file)), { recursive: true });
    fs.writeFileSync(path.join(repo, file), content);
  }
  git("add", "-A");
  const run = (mode, env = {}) => spawnSync("bash", [path.join(repo, "scripts/verify/checks.d", check), mode], { cwd: repo, encoding: "utf8", env: { ...baseEnv, ...env } });
  return { repo, git, run };
}

const realCheck = (check, mode) => spawnSync("bash", [path.join(root, "scripts/verify/checks.d", check), mode], { cwd: root, encoding: "utf8", env: baseEnv });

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

// Review r1 of gate-no-stamp, N1: SwiftLint's own cache is keyed on path and mtime, so a file whose old mtime was put
// back passed from the cache. The merge gate lints every file.
test("10-swiftlint lints with --no-cache under MERGE_GATE=true, and a lane keeps the SwiftLint cache", (t) => {
  const { run } = sandbox(t, "10-swiftlint.sh", { [SWIFT]: "struct Fine {}\n" }, ["parentodo-ios/.swiftlint.yml"]);
  const bin = fs.mkdtempSync(path.join(os.tmpdir(), "parentodo-hook-checks-bin-"));
  t.after(() => fs.rmSync(bin, { recursive: true, force: true }));
  const argsLog = path.join(bin, "args.log");
  fs.writeFileSync(path.join(bin, "swiftlint"), "#!/bin/sh\necho \"$*\" >> '" + argsLog + "'\n", { mode: 0o755 });
  const lint = (gate) => {
    fs.rmSync(argsLog, { force: true });
    const result = run("--all", { PATH: bin + path.delimiter + process.env.PATH, MERGE_GATE: gate });
    assert.equal(result.status, 0, result.stdout + result.stderr);
    return fs.readFileSync(argsLog, "utf8");
  };
  assert.match(lint("true"), /(^| )--no-cache( |$)/);
  assert.doesNotMatch(lint("false"), /--no-cache/);
});

// A lane push calls this check with --staged over the pushed range. A changed .swiftlint.yml can break a file that
// the push does not touch, which only --all saw.
test("10-swiftlint --staged lints every tracked file when .swiftlint.yml or the check itself is staged", (t) => {
  const { run, repo, git } = sandbox(t, "10-swiftlint.sh", { [SWIFT]: LONG_LINE_E9375C42 }, ["parentodo-ios/.swiftlint.yml"]);
  git("commit", "-qm", "base");
  fs.writeFileSync(path.join(repo, "docs.md"), "x\n");
  git("add", "-A");
  assert.equal(run("--staged").status, 0, "the long line is not staged");
  fs.appendFileSync(path.join(repo, "parentodo-ios/.swiftlint.yml"), "\n# a rule change\n");
  git("add", "-A");
  const result = run("--staged");
  assert.equal(result.status, 1, result.stdout + result.stderr);
  assert.match(result.stdout, /SWIFTLINT: Line Length Violation: .* at parentodo-ios\/Parentodo\/Sources\/Models\/LongLine\.swift:5\. Fix: /);
  git("reset", "-q", "--hard");
  fs.appendFileSync(path.join(repo, "scripts/verify/checks.d/10-swiftlint.sh"), "# an edit\n");
  git("add", "-A");
  assert.equal(run("--staged").status, 1, "a staged copy of the check");
  git("reset", "-q", "--hard");
  fs.appendFileSync(path.join(repo, "scripts/verify/lib/changed-paths.js"), "// an edit\n");
  git("add", "-A");
  const helper = run("--staged");
  assert.equal(helper.status, 1, "a staged copy of the listing the select helper loads: " + helper.stdout + helper.stderr);
  assert.match(helper.stdout, /SWIFTLINT: Line Length Violation: .*LongLine\.swift:5\. Fix: /);
});

// Review misc-r2 blocker 1: .swiftlint.yml excludes the generated DSColor.swift, so a token commit, whose only staged
// Swift file is that one, got "No lintable files found" and was refused with a Fix that did not help.
const DSCOLOR = "parentodo-ios/Parentodo/Sources/DesignSystem/Tokens/DSColor.swift";

test("10-swiftlint passes a token commit whose only Swift file is the excluded DSColor.swift, and still lints the rest", (t) => {
  const { run, repo, git } = sandbox(t, "10-swiftlint.sh", { [DSCOLOR]: LONG_LINE_E9375C42 }, ["parentodo-ios/.swiftlint.yml"]);
  for (const mode of ["--staged", "--all"]) {
    const result = run(mode);
    assert.equal(result.status, 0, mode + ": " + result.stdout + result.stderr);
  }
  fs.mkdirSync(path.dirname(path.join(repo, SWIFT)), { recursive: true });
  fs.writeFileSync(path.join(repo, SWIFT), LONG_LINE_E9375C42);
  git("add", "-A");
  const result = run("--staged");
  assert.equal(result.status, 1, result.stdout + result.stderr);
  assert.match(result.stdout, /SWIFTLINT: Line Length Violation: .* at parentodo-ios\/Parentodo\/Sources\/Models\/LongLine\.swift:5\. Fix: /);
  assert.doesNotMatch(result.stdout, /DSColor/);
});

// --- 12-project-yml ---
// project.yml at ead6ea9d (the first commit of the app) set the bundle id through bundleIdPrefix.
const ARM_PHASE = (keys) => `targetTemplates:\n  App:\n    preBuildScripts:\n      - name: "[Hooks] Arm git hooks"\n        script: |\n          /bin/sh scripts/build/install-git-hooks.sh --ensure\n${keys}`;
const YML_OK = `name: Parentodo\ntargets:\n  Parentodo:\n    settings:\n      configs:\n        Debug:\n          PRODUCT_BUNDLE_IDENTIFIER: com.2pac.parentodo.dev\n${ARM_PHASE("        basedOnDependencyAnalysis: false\n")}`;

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

// project.yml:69 at 1156a385: the key was typed at the end of the comment line, so YAML read it as comment text and the
// phase fell back to dependency analysis. A text match for "basedOnDependencyAnalysis: false" passed it.
test("12-project-yml fails when grep cannot search project.yml, where a read error passed as no match", (t) => {
  const { run } = sandbox(t, "12-project-yml.sh", { "parentodo-ios/project.yml": `name: Parentodo\noptions:\n  bundleIdPrefix: com.parentodo\n${YML_OK.slice(16)}` });
  const bin = fs.mkdtempSync(path.join(os.tmpdir(), "parentodo-hook-checks-grep-"));
  t.after(() => fs.rmSync(bin, { recursive: true, force: true }));
  const grep = spawnSync("bash", ["-c", "command -v grep"], { encoding: "utf8" }).stdout.trim();
  fs.writeFileSync(path.join(bin, "grep"), `#!/bin/bash\ncase "$*" in *bundleIdPrefix*) echo "grep: parentodo-ios/project.yml: Input/output error" >&2; exit 2 ;; esac\nexec ${grep} "$@"\n`, { mode: 0o755 });
  const result = run("--all", { PATH: `${bin}${path.delimiter}${process.env.PATH}` });
  assert.equal(result.status, 1, result.stdout + result.stderr);
  assert.match(result.stdout + result.stderr, /^PROJECT-YML: .*could not be searched \(grep ended with exit 2\).* at parentodo-ios\/project\.yml:1\. Fix: \S/m);
});

test("12-project-yml refuses the arm phase of 1156a385, whose basedOnDependencyAnalysis sat inside a comment, and a removed arm phase", (t) => {
  const swallowed = ARM_PHASE("        # A fresh clone runs no git hook until something arms it, so this runs on every build.        basedOnDependencyAnalysis: false\n");
  const base = YML_OK.slice(0, YML_OK.indexOf("targetTemplates:"));
  const { run } = sandbox(t, "12-project-yml.sh", { "parentodo-ios/project.yml": base + swallowed });
  for (const mode of ["--staged", "--all"]) {
    const result = run(mode);
    assert.equal(result.status, 1, result.stdout + result.stderr);
    assert.match(result.stdout, /^PROJECT-YML: the build phase "\[Hooks\] Arm git hooks" does not set basedOnDependencyAnalysis: false .* at parentodo-ios\/project\.yml:11\. Fix: put basedOnDependencyAnalysis: false on its own line/m);
  }

  const removed = sandbox(t, "12-project-yml.sh", { "parentodo-ios/project.yml": base });
  const result = removed.run("--all");
  assert.equal(result.status, 1, result.stdout + result.stderr);
  assert.match(result.stdout, /^PROJECT-YML: no target has the build phase "\[Hooks\] Arm git hooks".* Fix: restore that phase/m);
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

const { assertVerdict } = require("./lib/assert-verdict");

// --- the tree under check ---
// Review finding 1 (2026-11-21): only the pipefail check read the index; the others read the files on disk. The runner
// now hands every check the tree to read, and each check has to read that tree and no other.
test("10, 12, 13, 20 and 52 read the tree that PARENTODO_CHECK_ROOT names, not the checkout that holds the check", (t) => {
  const copies = ["parentodo-ios/.swiftlint.yml", "scripts/verify/check-doc-source-paths.sh", "scripts/verify/check-shell-pipefail.js", "scripts/verify/lib/shell-ast.js", "scripts/verify/check-require-exports.js", "functions/tools/js-tokens.js",
    "scripts/verify/shell-parser/package.json", "scripts/verify/shell-parser/package-lock.json", "scripts/verify/shell-parser/manifest.sha256", "scripts/build/build-paths.sh",
    ...["10-swiftlint.sh", "13-doc-source-paths.sh", "20-shell-pipefail.sh", "52-require-exports.sh"].map((name) => `scripts/verify/checks.d/${name}`)];
  const tree = sandbox(t, "12-project-yml.sh", {
    "parentodo-ios/project.yml": "name: Parentodo\noptions:\n  bundleIdPrefix: com.parentodo\n",
    [SWIFT]: LONG_LINE_E9375C42,
    "docs/architecture/Guide.md": "Source: `parentodo-ios/Parentodo/Sources/Repositories/Gone.swift`\n",
    "scripts/tools/count.sh": "#!/bin/bash\nls | wc -l\n",
    // The probe of the review: a name that the required module does not export.
    "scripts/probe.js": 'const { b } = require("./probe-mod");\nmodule.exports = { b };\n',
    "scripts/probe-mod.js": "module.exports = { a: 1 };\n",
  }, copies);
  tree.git("update-index", "--chmod=+x", "scripts/tools/count.sh");
  for (const [check, id] of [["10-swiftlint.sh", "SWIFTLINT"], ["12-project-yml.sh", "PROJECT-YML"], ["13-doc-source-paths.sh", "DOC-PATH"], ["20-shell-pipefail.sh", "SHELL-PIPEFAIL"], ["52-require-exports.sh", "REQUIRE:MISSING_EXPORT"]]) {
    const result = spawnSync("bash", [path.join(root, "scripts/verify/checks.d", check), "--all"], { cwd: root, encoding: "utf8", env: { ...baseEnv, PARENTODO_CHECK_ROOT: tree.repo } });
    assertVerdict(result, id, check);
    const here = realCheck(check, "--all");
    assert.equal(here.status, 0, `${check} on today's tree: ${here.stdout}${here.stderr}`);
  }
});

// --- missing tools ---
// Review probe D1: without yq and ruby the check printed "the file is not valid YAML ... at project.yml:28. Fix: repair
// the indentation", because "ruby: command not found" was read as a YAML error.
test("12-project-yml says to install yq when neither yq nor ruby is on the machine", (t) => {
  const { run } = sandbox(t, "12-project-yml.sh", { "parentodo-ios/project.yml": YML_OK });
  const result = run("--all", { PATH: pathWith(t, ["bash", "env", "git", "grep", "head", "cut", "dirname"]) });
  assert.equal(result.status, 1, result.stdout + result.stderr);
  assert.match(result.stdout, /PROJECT-YML: neither yq nor ruby is installed.* at parentodo-ios\/project\.yml:1\. Fix: brew install yq/);
  assert.doesNotMatch(result.stdout, /not valid YAML/);
});

// Review hooks-r3 nit 4: a node that exits 3 left only node's stderr and exit 3, which run-checks.sh reports as a
// broken check, not a finding with a fix.
test("12-project-yml names the fix when node or the YAML-to-JSON step fails", (t) => {
  const { run } = sandbox(t, "12-project-yml.sh", { "parentodo-ios/project.yml": YML_OK });
  const bin = fs.mkdtempSync(path.join(os.tmpdir(), "parentodo-hook-checks-stub-"));
  t.after(() => fs.rmSync(bin, { recursive: true, force: true }));
  fs.writeFileSync(path.join(bin, "node"), "#!/bin/sh\necho 'node: broken' >&2\nexit 3\n", { mode: 0o755 });
  const brokenNode = run("--all", { PATH: `${bin}:${process.env.PATH}` });
  assert.equal(brokenNode.status, 1, brokenNode.stdout + brokenNode.stderr);
  assert.match(brokenNode.stdout, /^PROJECT-YML: the build phase "\[Hooks\] Arm git hooks" could not be read, because (yq|ruby) \(YAML to JSON\) or node failed .* at parentodo-ios\/project\.yml:1\. Fix: run "(yq|ruby) --version" and "node --version"/m);

  fs.rmSync(path.join(bin, "node"));
  fs.writeFileSync(path.join(bin, "yq"), "#!/bin/sh\n[ \"$1\" = -o=json ] || exit 0\necho 'yq: broken' >&2\nexit 4\n", { mode: 0o755 });
  const brokenYq = run("--all", { PATH: `${bin}:${process.env.PATH}` });
  assert.equal(brokenYq.status, 1, brokenYq.stdout + brokenYq.stderr);
  assert.match(brokenYq.stdout, /^PROJECT-YML: .* could not be read, because yq \(YAML to JSON\) or node failed .* Fix: run "yq --version"/m);
});

test("11-architecture says to install Xcode when the checker is not built yet and swift is not on the machine", (t) => {
  const { run, repo } = sandbox(t, "11-architecture.sh", { "parentodo-ios/ArchitectureRules/Package.swift": "// swift-tools-version:5.9\n" }, ["scripts/build/build-paths.sh"]);
  const result = run("--all", { PATH: pathWith(t, ["bash", "env", "git", "dirname", "shasum", "perl", "cut", "mkdir", "stat"]), PARENTODO_BUILD_VOLUME_ROOT: repo });
  assert.equal(result.status, 1, result.stdout + result.stderr);
  assert.match(result.stdout, /ARCH: the Swift toolchain \(xcrun and swift\) is not installed.*Fix: install Xcode/);
  assert.doesNotMatch(result.stdout, /does not build/);
});

// 11-architecture runs the rules package's own tests when the staged content changes the package, so a rule whose
// tests fail is refused at the push that changes it. A change to only the app sources runs no rule test.
test("11-architecture runs the ArchitectureRules tests when the rules package is staged, and only then", (t) => {
  const bin = fs.mkdtempSync(path.join(os.tmpdir(), "parentodo-check11-bin-"));
  t.after(() => fs.rmSync(bin, { recursive: true, force: true }));
  const swiftLog = path.join(bin, "swift.log");
  fs.writeFileSync(path.join(bin, "swift"), [
    "#!/bin/bash",
    '[ "$1" = --version ] && { echo "Swift version 6.2"; exit 0; }',
    'echo "swift $*" >> "$FAKE_SWIFT_LOG"',
    'exit "${FAKE_TEST_RC:-0}"',
    "",
  ].join("\n"), { mode: 0o755 });
  const PATH = pathWith(t, ["bash", "env", "git", "dirname", "shasum", "perl", "cut", "mkdir", "stat", "tail", "touch", "uname", "xcode-select"]) + ":" + bin;
  const env = (tree) => ({ PATH, PARENTODO_BUILD_VOLUME_ROOT: tree.repo, FAKE_SWIFT_LOG: swiftLog });
  const key = (tree) => tree.run("--key", env(tree)).stdout.trim();
  const cacheChecker = (tree) => {
    const dir = path.join(tree.repo, "DerivedData", "architecture-check", key(tree));
    fs.mkdirSync(dir, { recursive: true });
    fs.writeFileSync(path.join(dir, "architecture-check"), "#!/bin/bash\nexit 0\n", { mode: 0o755 });
  };
  const swiftCalls = () => (fs.existsSync(swiftLog) ? fs.readFileSync(swiftLog, "utf8") : "");

  const rules = sandbox(t, "11-architecture.sh", {
    "parentodo-ios/ArchitectureRules/Package.swift": "// swift-tools-version: 5.9\n",
    "parentodo-ios/ArchitectureRules/Tests/ArchitectureRulesTests/RuleTests.swift": "import XCTest\n",
    "parentodo-ios/Parentodo/Sources/App.swift": "struct App {}\n",
  }, ["scripts/build/build-paths.sh"]);
  cacheChecker(rules);
  fs.rmSync(swiftLog, { force: true });
  const passed = rules.run("--staged", env(rules));
  assert.equal(passed.status, 0, passed.stdout + passed.stderr);
  assert.match(swiftCalls(), /^swift test -c release --package-path parentodo-ios\/ArchitectureRules$/m);
  const failed = rules.run("--staged", { ...env(rules), FAKE_TEST_RC: "1" });
  assert.equal(failed.status, 1, failed.stdout + failed.stderr);
  assert.match(failed.stdout, /ARCH: the ArchitectureRules rule tests fail.*Fix: run swift test/);

  const sources = sandbox(t, "11-architecture.sh", {
    "parentodo-ios/Parentodo/Sources/App.swift": "struct App {}\n",
  }, ["scripts/build/build-paths.sh"]);
  cacheChecker(sources);
  fs.rmSync(swiftLog, { force: true });
  const plain = sources.run("--staged", env(sources));
  assert.equal(plain.status, 0, plain.stdout + plain.stderr);
  assert.doesNotMatch(swiftCalls(), /swift test/, "a sources-only commit runs no rule test");

  // --all, --warm and --key never run the rule tests, whatever is staged; verify-arch.sh owns the test pass at --all.
  for (const mode of ["--all", "--warm"]) {
    fs.rmSync(swiftLog, { force: true });
    const other = rules.run(mode, env(rules));
    assert.equal(other.status, 0, mode + ": " + other.stdout + other.stderr);
    assert.doesNotMatch(swiftCalls(), /swift test/, mode + " runs no rule test");
  }
});

// Review probe B5: with an unreadable index these two checks exited 0, because the git failure was swallowed.
test("10-swiftlint and 13-doc-source-paths stop when git cannot read the index", (t) => {
  const { run, repo } = sandbox(t, "10-swiftlint.sh", { [SWIFT]: "struct Fine {}\n" }, ["parentodo-ios/.swiftlint.yml", "scripts/verify/check-doc-source-paths.sh", "scripts/verify/checks.d/13-doc-source-paths.sh"]);
  fs.writeFileSync(path.join(repo, "garbage-index"), "not an index\n");
  const env = { GIT_INDEX_FILE: path.join(repo, "garbage-index") };
  assert.notEqual(run("--staged", env).status, 0);
  assert.notEqual(run("--all", env).status, 0);
  const docs = spawnSync("bash", [path.join(repo, "scripts/verify/checks.d/13-doc-source-paths.sh"), "--staged"], { cwd: repo, encoding: "utf8", env: { ...baseEnv, ...env } });
  assert.notEqual(docs.status, 0);
});

// --- 50-functions-tests ---
// The check with the selector, the tracer and the unit-test glob it calls. The sandboxes hold small test files of their
// own and the list of what each reads (scripts/verify/functions-test-deps.txt).
const FUNCTIONS_COPIES = ["scripts/build/build-paths.sh", "scripts/build/lib/functions-deps.sh", "scripts/build/lib/proc-start.sh", "scripts/verify/functions-test-deps.js", "scripts/verify/functions-test-trace.js", "functions/tools/unit-tests.js"];
const DEPS_LIST = "scripts/verify/functions-test-deps.txt";
const A_TEST_LINES = "functions/test/a.test.js\tfunctions/test/a.test.js\n";
// The first review ran the checks in a fresh worktree and in a snapshot: both have no functions/node_modules, and the
// push was refused until someone ran npm ci by hand.
test("50-functions-tests installs the functions dependencies itself, once per package-lock.json, and says so", (t) => {
  const { run, repo } = sandbox(t, "50-functions-tests.sh", {
    "functions/package.json": '{ "name": "functions" }\n',
    "functions/package-lock.json": '{ "lockfileVersion": 3 }\n',
    "functions/test/a.test.js": 'require("dep"); require("node:test")("a test", () => {});\n',
    [DEPS_LIST]: A_TEST_LINES,
  }, FUNCTIONS_COPIES);
  const bin = fs.mkdtempSync(path.join(os.tmpdir(), "parentodo-fake-npm-"));
  t.after(() => fs.rmSync(bin, { recursive: true, force: true }));
  const calls = path.join(bin, "calls.txt");
  fs.writeFileSync(path.join(bin, "npm"), `#!/usr/bin/env bash\necho "$*" >> "${calls}"\nmkdir -p node_modules/dep node_modules/firebase-admin && echo "module.exports = 1;" > node_modules/dep/index.js && echo "{}" > node_modules/firebase-admin/package.json && echo "{}" > node_modules/.package-lock.json\n`, { mode: 0o755 });
  const env = { PATH: `${bin}:${process.env.PATH}`, PARENTODO_BUILD_VOLUME_ROOT: path.join(repo, "volume") };
  fs.mkdirSync(path.join(repo, "volume"));

  const first = run("--all", env);
  assert.equal(first.status, 0, first.stdout + first.stderr);
  assert.match(first.stderr, /FUNCTIONS: installing the functions dependencies once for this package-lock\.json \(npm ci --ignore-scripts/);
  assert.equal(fs.readFileSync(calls, "utf8"), "ci --ignore-scripts --no-audit --no-fund\n");

  fs.unlinkSync(path.join(repo, "functions/node_modules"));
  const second = run("--all", env);
  assert.equal(second.status, 0, second.stdout + second.stderr);
  assert.doesNotMatch(second.stderr, /installing/);
  assert.equal(fs.readFileSync(calls, "utf8").trim().split("\n").length, 1, "the installed copy is used again");
});

test("50-functions-tests names the network when npm ci fails, and a failing test when the tests fail", (t) => {
  const { run, repo } = sandbox(t, "50-functions-tests.sh", {
    "functions/package.json": '{ "name": "functions" }\n',
    "functions/package-lock.json": '{ "lockfileVersion": 3 }\n',
    "functions/test/a.test.js": 'require("node:test")("a test", () => { throw new Error("broken"); });\n',
    [DEPS_LIST]: A_TEST_LINES,
  }, FUNCTIONS_COPIES);
  const bin = fs.mkdtempSync(path.join(os.tmpdir(), "parentodo-fake-npm-"));
  t.after(() => fs.rmSync(bin, { recursive: true, force: true }));
  fs.writeFileSync(path.join(bin, "npm"), "#!/usr/bin/env bash\necho 'npm error network'\nexit 1\n", { mode: 0o755 });
  const env = { PATH: `${bin}:${process.env.PATH}`, PARENTODO_BUILD_VOLUME_ROOT: path.join(repo, "volume") };
  fs.mkdirSync(path.join(repo, "volume"));
  const offline = run("--all", env);
  assert.equal(offline.status, 1);
  assert.match(offline.stderr, /npm error network\nFUNCTIONS:NODE_MODULES_MISSING: npm ci could not install.*Fix: connect to the network/);

  fs.mkdirSync(path.join(repo, "functions/node_modules/firebase-admin"), { recursive: true });
  fs.writeFileSync(path.join(repo, "functions/node_modules/firebase-admin/package.json"), "{}\n");
  fs.writeFileSync(path.join(repo, "functions/node_modules/.package-lock.json"), "{}\n");
  const failing = run("--all", env);
  assert.equal(failing.status, 1);
  assert.match(failing.stderr, /✖ a test \([\d.]+ms\)\nFUNCTIONS:TESTS_FAILED: /);
});

// Every commit that staged a functions/ file ran all 27 test files, the graph replays among them: 89 to 100 CPU
// minutes for one commit on the phone (owner order of 2026-11-25). The check now asks which tests read a staged path.
const MARKING_TEST = (name) => `require("node:test")("${name}", () => { require("node:fs").appendFileSync(process.env.MARK, "${name}\\n"); });\n`;
function stagedSandbox(t) {
  const made = sandbox(t, "50-functions-tests.sh", {
    "functions/package.json": '{ "name": "functions" }\n',
    "functions/package-lock.json": '{ "lockfileVersion": 3 }\n',
    "functions/node_modules/firebase-admin/package.json": "{}\n",
    "functions/node_modules/.package-lock.json": "{}\n",
    "functions/src/a.js": "module.exports = 1;\n",
    "functions/test/a.test.js": MARKING_TEST("a"),
    "functions/test/b.test.js": MARKING_TEST("b"),
    [DEPS_LIST]: ["functions/test/a.test.js\tfunctions/src/a", "functions/test/a.test.js\tfunctions/src/a.js", "functions/test/a.test.js\tfunctions/test/a.test.js", "functions/test/b.test.js\tfunctions/test/b.test.js", "functions/test/b.test.js\tdata/list/", "functions/test/b.test.js\tparentodo-ios/ParentodoTests/Fixtures/ShiftParity/vectors.json", ""].join("\n"),
  }, [...FUNCTIONS_COPIES, "scripts/verify/run-checks.sh", "scripts/verify/lib/run-check.sh"]);
  made.git("commit", "-qm", "base");
  const mark = path.join(made.repo, "ran.txt");
  // Stages exactly this change (content null: a deletion) and runs the check. ran: the tests that ran, sorted.
  made.staged = (file, content = "changed\n", prepare = () => {}) => {
    made.git("reset", "-q", "--hard");
    fs.rmSync(mark, { force: true });
    if (content === null) made.git("rm", "-q", "--", file);
    else {
      fs.mkdirSync(path.dirname(path.join(made.repo, file)), { recursive: true });
      fs.writeFileSync(path.join(made.repo, file), content);
      made.git("add", "--", file);
    }
    prepare();
    const result = made.run("--staged", { MARK: mark });
    return { ...result, ran: fs.existsSync(mark) ? fs.readFileSync(mark, "utf8").trim().split("\n").sort() : [] };
  };
  made.mark = mark;
  return made;
}

test("50-functions-tests --staged runs no functions test for a docs commit, and says so in one line", (t) => {
  const { staged } = stagedSandbox(t);
  const docs = staged("docs/note.md");
  assert.equal(docs.status, 0, docs.stdout + docs.stderr);
  assert.deepEqual(docs.ran, []);
  assert.equal(docs.stderr, "FUNCTIONS: no functions test reads a changed file (1 changed), 0 of 2 run\n");
});

test("50-functions-tests --staged runs the tests that read a staged path: a changed or deleted module, a new file in a listed folder, a staged test", (t) => {
  const { staged } = stagedSandbox(t);
  const source = staged("functions/src/a.js");
  assert.equal(source.status, 0, source.stdout + source.stderr);
  assert.deepEqual(source.ran, ["a"]);
  assert.equal(source.stderr, "FUNCTIONS: 1 of 2 test files selected (a.test.js reads functions/src/a.js), 1 skipped: they read no changed file\n");
  assert.deepEqual(staged("functions/src/a.js", null).ran, ["a"], "a deleted module");
  // Staging only vectors.json skipped the test that regenerates and compares the vectors (review of formal/node-replay, nit 8).
  assert.deepEqual(staged("parentodo-ios/ParentodoTests/Fixtures/ShiftParity/vectors.json").ran, ["b"]);
  assert.deepEqual(staged("data/list/new.json").ran, ["b"], "a new file in a folder the test lists");
  assert.deepEqual(staged("functions/test/b.test.js", MARKING_TEST("b") + "// edited\n").ran, ["b"]);
  assert.deepEqual(staged("functions/test/c.test.js", MARKING_TEST("c")).ran, ["c"], "a new test file has no entry yet");
  // A deleted test file is not handed to node --test (it would fail as a missing file).
  const deleted = staged("functions/test/b.test.js", null);
  assert.equal(deleted.status, 0, deleted.stdout + deleted.stderr);
  assert.deepEqual(deleted.ran, []);
});

test("50-functions-tests --staged fails a commit whose selected test reads a path the list lacks, or fails", (t) => {
  const { staged } = stagedSandbox(t);
  const drift = staged("functions/test/a.test.js", 'require("../src/a");\n' + MARKING_TEST("a"));
  assert.equal(drift.status, 0, "the list already names functions/src/a.js: " + drift.stderr);
  const stale = staged("functions/test/b.test.js", 'require("../src/a");\n' + MARKING_TEST("b"));
  assert.equal(stale.status, 1);
  assert.match(stale.stderr, /FUNCTIONS:DEPS_STALE: functions\/test\/b\.test\.js reads 2 path\(s\) that scripts\/verify\/functions-test-deps\.txt does not list for it \(functions\/src\/a, functions\/src\/a\.js\)/);
  assert.match(stale.stderr, /Fix: node scripts\/verify\/functions-test-deps\.js --record functions\/test\/b\.test\.js && git add scripts\/verify\/functions-test-deps\.txt/);
  const failing = staged("functions/test/a.test.js", 'require("node:test")("a test", () => { throw new Error("broken"); });\n');
  assert.equal(failing.status, 1);
  assert.match(failing.stderr, /✖ a test \([\d.]+ms\)\nFUNCTIONS:TESTS_FAILED: .*node --test test\/a\.test\.js/);
});

test("50-functions-tests --staged fails a commit whose staged module breaks a test that reads it, and passes when the test holds", (t) => {
  const { staged, git, repo } = stagedSandbox(t);
  fs.writeFileSync(path.join(repo, "functions/test/a.test.js"), 'require("node:test")("a reads src/a", () => { require("node:assert").equal(require("../src/a"), 1); require("node:fs").appendFileSync(process.env.MARK, "a\\n"); });\n');
  git("commit", "-qam", "a.test.js reads functions/src/a.js");
  const holds = staged("functions/src/a.js", "module.exports = 1; // same value\n");
  assert.equal(holds.status, 0, holds.stdout + holds.stderr);
  assert.deepEqual(holds.ran, ["a"]);
  const breaks = staged("functions/src/a.js", "module.exports = 2;\n");
  assert.equal(breaks.status, 1, breaks.stdout + breaks.stderr);
  assert.match(breaks.stderr, /^FUNCTIONS: 1 of 2 test files selected \(a\.test\.js reads functions\/src\/a\.js\)/);
  assert.match(breaks.stderr, /✖ a reads src\/a \([\d.]+ms\)\nFUNCTIONS:TESTS_FAILED: /);
});

test("50-functions-tests --staged runs the full set, never none, on a harness change and on any selector failure", (t) => {
  const { staged, repo } = stagedSandbox(t);
  const lock = staged("functions/package-lock.json", '{ "lockfileVersion": 3, "x": 1 }\n');
  assert.equal(lock.status, 0, lock.stdout + lock.stderr);
  assert.deepEqual(lock.ran, ["a", "b"]);
  assert.equal(lock.stderr, "FUNCTIONS: full set (2): functions/package-lock.json changed, and it can change what every test does\n");

  // The files the selector needs are broken on disk; the commit itself is docs only.
  const broken = (file, content) => staged("docs/note.md", "changed\n", () => (content === null ? fs.rmSync(path.join(repo, file)) : fs.writeFileSync(path.join(repo, file), content)));
  for (const [content, why] of [[null, "a missing list"], ["<<<<<<< HEAD\n", "a half-merged list"], ["functions/test/a.test.js functions/src/a.js\n", "a line without a tab"]]) {
    const result = broken(DEPS_LIST, content);
    assert.deepEqual(result.ran, ["a", "b"], why);
    assert.match(result.stderr, /^FUNCTIONS: full set \(2\): selector error: /, why);
    assert.equal(result.status, 1, why + ": the full run then refuses the broken list");
    assert.match(result.stderr, /FUNCTIONS:DEPS_STALE: /, why);
  }
  for (const [content, why] of [[null, "no selector"], ["process.exit(7);\n", "a selector that crashes"], ['console.log("maybe");\n', "an unknown answer"], ['console.log("some");\n', "some with no test"], ["", "no answer"]]) {
    const result = broken("scripts/verify/functions-test-deps.js", content);
    assert.deepEqual(result.ran, ["a", "b"], why);
    assert.match(result.stderr, /^FUNCTIONS: full set: selector error: /, why);
    assert.equal(result.status, 0, why + ": " + result.stderr);
  }
});

test("50-functions-tests --staged runs the full set when only the check or the helper that selects for it is staged", (t) => {
  const { staged, repo } = stagedSandbox(t);
  for (const file of ["scripts/verify/checks.d/50-functions-tests.sh", "scripts/verify/lib/select.js", "scripts/verify/lib/select.sh", "scripts/verify/lib/changed-paths.js"]) {
    const mark = file.endsWith(".js") ? "// touched" : "# touched";
    const result = staged(file, fs.readFileSync(path.join(repo, file), "utf8") + "\n" + mark + "\n");
    assert.equal(result.status, 0, file + ": " + result.stdout + result.stderr);
    assert.deepEqual(result.ran, ["a", "b"], file);
    assert.match(result.stderr, new RegExp("^FUNCTIONS: full set \\(2\\): " + file.replace(/\./g, "\\.") + " changed"), file);
  }
});

// A lane push ran every check with --all on its tip: the whole functions suite, whatever the push changed.
test("a lane push (run-checks.sh --range) runs no functions test for a docs range and only the selected ones for a functions change", (t) => {
  const { repo, git, mark } = stagedSandbox(t);
  const commit = (file) => {
    fs.mkdirSync(path.dirname(path.join(repo, file)), { recursive: true });
    fs.writeFileSync(path.join(repo, file), "changed in " + file + "\n");
    git("add", "-A");
    git("-c", "core.hooksPath=/dev/null", "commit", "-qm", "docs: " + file);
    return git("rev-parse", "HEAD").stdout.trim();
  };
  const range = (base) => {
    fs.rmSync(mark, { force: true });
    const result = spawnSync("bash", [path.join(repo, "scripts/verify/run-checks.sh"), "--range", base, "HEAD"], { cwd: repo, encoding: "utf8", env: { ...baseEnv, MARK: mark } });
    return { ...result, ran: fs.existsSync(mark) ? fs.readFileSync(mark, "utf8").trim().split("\n").sort() : [] };
  };
  const base = git("rev-parse", "HEAD").stdout.trim();
  commit("docs/a.md");
  const docs = commit("docs/b.md");
  const quiet = range(base);
  assert.equal(quiet.status, 0, quiet.stdout + quiet.stderr);
  assert.deepEqual(quiet.ran, []);
  assert.equal(quiet.stderr, "FUNCTIONS: no functions test reads a changed file (2 changed), 0 of 2 run\n");
  assert.match(quiet.stdout, /^run-checks: 1 checks passed \(--range on range [0-9a-f]{12}\.\.[0-9a-f]{12}\)\n$/);

  commit("functions/src/a.js");
  commit("docs/c.md");
  const some = range(docs);
  assert.equal(some.status, 0, some.stdout + some.stderr);
  assert.deepEqual(some.ran, ["a"]);
  assert.match(some.stderr, /^FUNCTIONS: 1 of 2 test files selected \(a\.test\.js reads functions\/src\/a\.js\), 1 skipped/);
});

// An empty functions/node_modules (seen twice on build Macs) passed a directory test: the install was skipped and the
// tests died with MODULE_NOT_FOUND. The same held for an empty cache copy.
test("50-functions-tests installs when functions/node_modules or its cache has no firebase-admin, and keeps a folder with files", (t) => {
  const { run, repo } = sandbox(t, "50-functions-tests.sh", {
    "functions/package.json": '{ "name": "functions" }\n',
    "functions/package-lock.json": '{ "lockfileVersion": 3 }\n',
    "functions/test/a.test.js": 'require("dep"); require("node:test")("a test", () => {});\n',
    [DEPS_LIST]: A_TEST_LINES,
  }, FUNCTIONS_COPIES);
  const bin = fs.mkdtempSync(path.join(os.tmpdir(), "parentodo-fake-npm-"));
  t.after(() => fs.rmSync(bin, { recursive: true, force: true }));
  const calls = path.join(bin, "calls.txt");
  fs.writeFileSync(path.join(bin, "npm"), `#!/usr/bin/env bash\necho "$*" >> "${calls}"\nmkdir -p node_modules/dep node_modules/firebase-admin && echo "module.exports = 1;" > node_modules/dep/index.js && echo "{}" > node_modules/firebase-admin/package.json && echo "{}" > node_modules/.package-lock.json\n`, { mode: 0o755 });
  const env = { PATH: `${bin}:${process.env.PATH}`, PARENTODO_BUILD_VOLUME_ROOT: path.join(repo, "volume") };
  fs.mkdirSync(path.join(repo, "volume"));
  const modules = path.join(repo, "functions/node_modules");
  const installs = () => (fs.existsSync(calls) ? fs.readFileSync(calls, "utf8").trim().split("\n").length : 0);

  fs.mkdirSync(modules);
  const empty = run("--all", env);
  assert.equal(empty.status, 0, empty.stdout + empty.stderr);
  assert.equal(installs(), 1, "an empty functions/node_modules is not an install");
  assert.ok(fs.lstatSync(modules).isSymbolicLink(), "the empty folder is replaced by the link to the cache");

  const cache = fs.realpathSync(modules);
  fs.rmSync(cache, { recursive: true });
  fs.mkdirSync(cache);
  const emptyCache = run("--all", env);
  assert.equal(emptyCache.status, 0, emptyCache.stdout + emptyCache.stderr);
  assert.equal(installs(), 2, "an empty cache copy is installed again");

  fs.unlinkSync(modules);
  fs.mkdirSync(path.join(modules, "dep"), { recursive: true });
  const broken = run("--all", env);
  assert.equal(broken.status, 1);
  assert.match(broken.stderr, /FUNCTIONS:NODE_MODULES_MISSING: functions\/node_modules has files but no finished npm install with firebase-admin.*Fix: rm -rf functions\/node_modules, then run scripts\/verify\/checks\.d\/50-functions-tests\.sh --link/);
  assert.ok(fs.existsSync(path.join(modules, "dep")), "a folder with files is left as it is");
});

test("50-functions-tests fails when the installed copy cannot be moved into the cache and no other run left one there", (t) => {
  const { run, repo } = sandbox(t, "50-functions-tests.sh", {
    "functions/package.json": '{ "name": "functions" }\n',
    "functions/package-lock.json": '{ "lockfileVersion": 3 }\n',
    "functions/test/a.test.js": 'require("node:test")("a test", () => {});\n',
    [DEPS_LIST]: A_TEST_LINES,
  }, FUNCTIONS_COPIES);
  const bin = fs.mkdtempSync(path.join(os.tmpdir(), "parentodo-fake-npm-"));
  t.after(() => fs.rmSync(bin, { recursive: true, force: true }));
  fs.writeFileSync(path.join(bin, "npm"), '#!/usr/bin/env bash\nmkdir -p node_modules/firebase-admin && echo "{}" > node_modules/firebase-admin/package.json && echo "{}" > node_modules/.package-lock.json\nmkdir -p "${PWD%.tmp.*}/left-by-a-broken-run"\n', { mode: 0o755 });
  fs.mkdirSync(path.join(repo, "volume"));
  const result = run("--all", { PATH: `${bin}:${process.env.PATH}`, PARENTODO_BUILD_VOLUME_ROOT: path.join(repo, "volume") });
  assert.equal(result.status, 1, "the check passed on a functions/node_modules link that points at no install: " + result.stdout + result.stderr);
  assert.match(result.stderr, /^FUNCTIONS:NODE_MODULES_MISSING: the installed functions dependencies could not be moved to .*functions-node-modules\/\w+, and no other run left an install there, at functions\/package-lock\.json:1\. Fix: \S/m);
});

// An interrupted npm ci can leave firebase-admin extracted with no hidden lockfile; the tests then died with
// MODULE_NOT_FOUND under FUNCTIONS:TESTS_FAILED, which names the wrong fix.
test("50-functions-tests does not count firebase-admin without npm's .package-lock.json as installed", (t) => {
  const { run, repo } = sandbox(t, "50-functions-tests.sh", {
    "functions/package.json": '{ "name": "functions" }\n',
    "functions/package-lock.json": '{ "lockfileVersion": 3 }\n',
    "functions/test/a.test.js": 'require("dep"); require("node:test")("a test", () => {});\n',
    [DEPS_LIST]: A_TEST_LINES,
  }, FUNCTIONS_COPIES);
  const bin = fs.mkdtempSync(path.join(os.tmpdir(), "parentodo-fake-npm-"));
  t.after(() => fs.rmSync(bin, { recursive: true, force: true }));
  const calls = path.join(bin, "calls.txt");
  fs.writeFileSync(path.join(bin, "npm"), `#!/usr/bin/env bash\necho "$*" >> "${calls}"\nmkdir -p node_modules/dep node_modules/firebase-admin && echo "module.exports = 1;" > node_modules/dep/index.js && echo "{}" > node_modules/firebase-admin/package.json && echo "{}" > node_modules/.package-lock.json\n`, { mode: 0o755 });
  const env = { PATH: `${bin}:${process.env.PATH}`, PARENTODO_BUILD_VOLUME_ROOT: path.join(repo, "volume") };
  fs.mkdirSync(path.join(repo, "volume"));
  const modules = path.join(repo, "functions/node_modules");
  const installs = () => (fs.existsSync(calls) ? fs.readFileSync(calls, "utf8").trim().split("\n").length : 0);

  fs.mkdirSync(path.join(modules, "firebase-admin"), { recursive: true });
  fs.writeFileSync(path.join(modules, "firebase-admin/package.json"), "{}\n");
  const partial = run("--all", env);
  assert.equal(partial.status, 1);
  assert.match(partial.stderr, /FUNCTIONS:NODE_MODULES_MISSING: functions\/node_modules has files but no finished npm install with firebase-admin.*Fix: rm -rf functions\/node_modules, then run scripts\/verify\/checks\.d\/50-functions-tests\.sh --link/);
  assert.equal(installs(), 0);

  fs.rmSync(modules, { recursive: true });
  assert.equal(run("--all", env).status, 0);
  const cache = fs.realpathSync(modules);
  fs.unlinkSync(path.join(cache, ".package-lock.json"));
  const partialCache = run("--all", env);
  assert.equal(partialCache.status, 0, partialCache.stdout + partialCache.stderr);
  assert.equal(installs(), 2, "a cache copy without .package-lock.json is installed again");
});
