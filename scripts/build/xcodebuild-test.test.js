const test = require("node:test");
const assert = require("node:assert");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { spawnSync } = require("node:child_process");

const SCRIPT = path.join(__dirname, "xcodebuild-test.sh");

function fixture(testTypes, uiTestTypes = {}) {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), "xct-fixture-"));
  fs.mkdirSync(path.join(root, "scripts", "build"), { recursive: true });
  fs.copyFileSync(SCRIPT, path.join(root, "scripts", "build", "xcodebuild-test.sh"));
  const testsDir = path.join(root, "parentodo-ios", "ParentodoTests");
  fs.mkdirSync(testsDir, { recursive: true });
  for (const [file, body] of Object.entries(testTypes)) {
    fs.writeFileSync(path.join(testsDir, file), body);
  }
  if (Object.keys(uiTestTypes).length > 0) {
    const uiTestsDir = path.join(root, "parentodo-ios", "ParentodoUITests");
    fs.mkdirSync(uiTestsDir, { recursive: true });
    for (const [file, body] of Object.entries(uiTestTypes)) {
      fs.writeFileSync(path.join(uiTestsDir, file), body);
    }
  }
  return root;
}

function run(root, args, scriptBody) {
  const bin = path.join(root, "fake-bin");
  fs.mkdirSync(bin, { recursive: true });
  fs.writeFileSync(
    path.join(bin, "xcodebuild"),
    scriptBody || "#!/bin/sh\necho 'Test run with 1 test'\n",
    { mode: 0o755 },
  );
  return spawnSync("bash", [path.join(root, "scripts", "build", "xcodebuild-test.sh"), ...args], {
    encoding: "utf8",
    timeout: 30000,
    env: { ...process.env, PATH: `${bin}:${process.env.PATH}` },
  });
}

test("counts a Swift Testing suite even when the XCTest summary says zero", () => {
  const root = fixture({ "ShiftTests.swift": "struct ShiftIntegrityTests {}\n" });
  const fake = `#!/bin/sh
printf 'Test run with 3 tests in 1 suite passed after 2.864 seconds.\\n'
printf 'Executed 0 tests, with 0 failures (0 unexpected) in 0.000 seconds\\n'
exit 0
`;
  const result = run(root, ["-destination", "x", "-derivedDataPath", "/nonexistent-dd", "-only-testing:ParentodoTests/ShiftIntegrityTests"], fake);
  assert.strictEqual(result.status, 0, result.stderr);
  assert.match(result.stdout, /EXECUTED=3 RESULT=pass/);
});

test("still refuses a log where both summaries report zero", () => {
  const root = fixture({ "ShiftTests.swift": "struct ShiftIntegrityTests {}\n" });
  const fake = `#!/bin/sh
printf 'Test run with 0 tests in 0 suites\\n'
printf 'Executed 0 tests, with 0 failures (0 unexpected) in 0.000 seconds\\n'
exit 0
`;
  const result = run(root, ["-destination", "x", "-derivedDataPath", "/nonexistent-dd", "-only-testing:ParentodoTests/ShiftIntegrityTests"], fake);
  assert.strictEqual(result.status, 5);
  assert.match(result.stderr, /0 tests executed/);
});

test("refuses a selector that matches no test type and names near misses", () => {
  const root = fixture({
    "StatusPeriodTests.swift": "struct PastWindowCompletionStatsTests {}\n",
  });
  const result = run(root, ["-destination", "x", "-only-testing:ParentodoTests/StatusPeriodPastWindowCompletionTests"]);
  assert.strictEqual(result.status, 4);
  assert.match(result.stderr, /matches no test type/);
  assert.match(result.stderr, /Selectors take a struct\/class name, not a file name/);
});

test("accepts a selector that matches a declared type", () => {
  const root = fixture({
    "StatusPeriodTests.swift": "struct PastWindowCompletionStatsTests {}\n",
  });
  const result = run(root, ["-destination", "x", "-derivedDataPath", "/nonexistent-dd", "-only-testing:ParentodoTests/PastWindowCompletionStatsTests"]);
  assert.notStrictEqual(result.status, 4, "a matching selector must get past validation");
});

test("refuses an empty selector list instead of silently running everything", () => {
  const root = fixture({ "A.swift": "struct ATests {}\n" });
  const result = run(root, ["-destination", "x"]);
  assert.strictEqual(result.status, 2);
  assert.match(result.stderr, /pass at least one -only-testing/);
});

test("matches XCTest classes as well as Swift Testing structs", () => {
  const root = fixture({ "Legacy.swift": "final class LoginUITests: XCTestCase {}\n" });
  const result = run(root, ["-destination", "x", "-derivedDataPath", "/nonexistent-dd", "-only-testing:ParentodoTests/LoginUITests"]);
  assert.notStrictEqual(result.status, 4);
});

test("accepts a selector from the ParentodoUITests target", () => {
  const root = fixture(
    { "StatusPeriodTests.swift": "struct PastWindowCompletionStatsTests {}\n" },
    { "HomeTodoExpansionUITests.swift": "final class HomeTodoExpansionUITests: LoginUITestBase {}\n" },
  );
  const result = run(root, ["-destination", "x", "-derivedDataPath", "/nonexistent-dd", "-only-testing:ParentodoUITests/HomeTodoExpansionUITests"]);
  assert.strictEqual(result.status, 0, "a suite declared under ParentodoUITests must get past validation");
  assert.match(result.stdout, /EXECUTED=1 RESULT=pass/);
});

test("rejects an empty suite selector even when the UI directory is missing", () => {
  const root = fixture({ "StatusPeriodTests.swift": "struct PastWindowCompletionStatsTests {}\n" });
  const result = run(root, ["-destination", "x", "-only-testing:ParentodoUITests/"]);
  assert.strictEqual(result.status, 4);
  assert.match(result.stderr, /names no suite/);
});

test("rejects a UI suite selected under ParentodoTests", () => {
  const root = fixture(
    { "StatusPeriodTests.swift": "struct PastWindowCompletionStatsTests {}\n" },
    { "HomeTodoExpansionUITests.swift": "final class HomeTodoExpansionUITests: LoginUITestBase {}\n" },
  );
  const result = run(root, ["-destination", "x", "-only-testing:ParentodoTests/HomeTodoExpansionUITests"]);
  assert.strictEqual(result.status, 4);
  assert.match(result.stderr, /matches no test type under ParentodoTests/);
});

test("rejects an unknown target prefix and names both accepted targets", () => {
  const root = fixture(
    { "StatusPeriodTests.swift": "struct PastWindowCompletionStatsTests {}\n" },
    { "HomeTodoExpansionUITests.swift": "final class HomeTodoExpansionUITests: LoginUITestBase {}\n" },
  );
  const result = run(root, ["-destination", "x", "-only-testing:ParentodoAppTests/PastWindowCompletionStatsTests"]);
  assert.strictEqual(result.status, 4);
  assert.match(result.stderr, /ParentodoTests/);
  assert.match(result.stderr, /ParentodoUITests/);
});
