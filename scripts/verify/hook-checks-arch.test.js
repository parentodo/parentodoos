const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const test = require("node:test");

const { pathWith, sandbox } = require("./hook-checks.fixture.js");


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
  const PATH = pathWith(t, ["bash", "env", "git", "dirname", "shasum", "perl", "cut", "mkdir", "stat", "tail", "touch", "uname", "xcode-select", "basename", "mktemp", "cat", "rm", "node"]) + ":" + bin;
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
