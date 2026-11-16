const test = require("node:test");
const assert = require("node:assert");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { execFileSync, spawn, spawnSync } = require("node:child_process");
const { once } = require("node:events");

const SCRIPT = path.join(__dirname, "xcodebuild-test.sh");

function fixture(testTypes, uiTestTypes = {}) {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), "xct-fixture-"));
  fs.mkdirSync(path.join(root, "scripts", "build"), { recursive: true });
  fs.copyFileSync(SCRIPT, path.join(root, "scripts", "build", "xcodebuild-test.sh"));
  fs.mkdirSync(path.join(root, "scripts", "build", "lib"), { recursive: true });
  fs.copyFileSync(path.join(__dirname, "lib", "ui-test-lock.sh"), path.join(root, "scripts", "build", "lib", "ui-test-lock.sh"));
  fs.writeFileSync(path.join(root, "scripts", "build", "ui-test-simulator.js"), [
    "#!/usr/bin/env node",
    'const [mode, arg] = process.argv.slice(2);',
    'const id = "AAAAAAAA-1111-2222-3333-444444444444";',
    'if (mode === "destination" ? arg !== `platform=iOS Simulator,id=${id}` : mode !== "prepare" || arg !== id) process.exit(2);',
    "console.log(id);",
    "",
  ].join("\n"), { mode: 0o755 });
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
  const tmp = path.join(root, "tmp");
  fs.mkdirSync(tmp, { recursive: true });
  fs.writeFileSync(
    path.join(bin, "xcodebuild"),
    scriptBody || "#!/bin/sh\necho 'Test run with 1 test'\n",
    { mode: 0o755 },
  );
  return spawnSync("bash", [path.join(root, "scripts", "build", "xcodebuild-test.sh"), ...args], {
    encoding: "utf8",
    timeout: 30000,
    env: { ...process.env, PATH: `${bin}:${process.env.PATH}`, TMPDIR: tmp },
  });
}

function deadPid() {
  const result = spawnSync("true", [], { stdio: "ignore" });
  assert.ok(result.pid > 0, "could not spawn a throwaway process");
  return result.pid;
}

function uiLock(root, udid = "AAAAAAAA-1111-2222-3333-444444444444") {
  return path.join(root, "tmp", `parentodo-ui-test-${udid}`);
}

function holdLock(root, udid = "AAAAAAAA-1111-2222-3333-444444444444") {
  const fifo = path.join(root, "hold.fifo");
  fs.mkdirSync(path.join(root, "tmp"), { recursive: true });
  execFileSync("mkfifo", [fifo]);
  const lib = path.join(root, "scripts", "build", "lib", "ui-test-lock.sh");
  const holder = spawn("bash", ["-c",
    `source '${lib}' && ui_test_lock_acquire '${udid}' holder && { echo READY; read -r _ < '${fifo}'; ui_test_lock_release '${udid}'; }`,
  ], { env: { ...process.env, TMPDIR: path.join(root, "tmp") }, stdio: ["ignore", "pipe", "pipe"] });
  let stderr = "";
  holder.stderr.on("data", (chunk) => { stderr += chunk; });
  const ready = new Promise((resolve, reject) => {
    let stdout = "";
    holder.stdout.on("data", (chunk) => { stdout += chunk; if (stdout.includes("READY\n")) resolve(); });
    holder.on("exit", (code) => reject(new Error(`holder exited ${code} before READY: ${stderr}`)));
  });
  return { fifo, holder, ready };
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

test("accepts a type declared on the same line as its attributes", () => {
  const root = fixture({
    "DateSelectionTests.swift": "@Suite struct DateSelectionTests {\n}\n",
    "NewEditTests.swift": '@Suite("NewEdit", .serialized) @MainActor final class NewEditCalendarTests {\n}\n',
  });
  for (const suite of ["DateSelectionTests", "NewEditCalendarTests"]) {
    const result = run(root, ["-destination", "x", "-derivedDataPath", "/nonexistent-dd", `-only-testing:ParentodoTests/${suite}`]);
    assert.strictEqual(result.status, 0, `${suite} must get past validation: ${result.stderr}`);
  }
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
  const result = run(root, [
    "-destination", "platform=iOS Simulator,id=AAAAAAAA-1111-2222-3333-444444444444",
    "-derivedDataPath", "/nonexistent-dd",
    "-only-testing:ParentodoUITests/HomeTodoExpansionUITests",
  ]);
  assert.strictEqual(result.status, 0, "a suite declared under ParentodoUITests must get past validation");
  assert.match(result.stdout, /EXECUTED=1 RESULT=pass/);
});

test("forces single-destination non-parallel UI execution on the UI scheme", () => {
  const root = fixture(
    { "StatusPeriodTests.swift": "struct PastWindowCompletionStatsTests {}\n" },
    { "HomeTodoExpansionUITests.swift": "final class HomeTodoExpansionUITests: LoginUITestBase {}\n" },
  );
  const result = run(root, [
    "-destination", "platform=iOS Simulator,id=AAAAAAAA-1111-2222-3333-444444444444",
    "-only-testing:ParentodoUITests/HomeTodoExpansionUITests",
  ], "#!/bin/bash\nprintf '%s\\n' \"$@\"\necho 'Test run with 1 test'\n");
  assert.strictEqual(result.status, 0, result.stderr);
  assert.match(result.stdout, /-scheme\nParentodoUITests/);
  assert.match(result.stdout, /-parallel-testing-enabled\nNO/);
  assert.match(result.stdout, /-maximum-concurrent-test-simulator-destinations\n1/);
});

for (const [name, args] of [
  ["no destination", ["-only-testing:ParentodoUITests/HomeTodoExpansionUITests"]],
  ["two destinations", [
    "-destination", "platform=iOS Simulator,id=AAAAAAAA-1111-2222-3333-444444444444",
    "-destination", "platform=iOS Simulator,id=BBBBBBBB-1111-2222-3333-444444444444",
    "-only-testing:ParentodoUITests/HomeTodoExpansionUITests",
  ]],
  ["a name-only destination", [
    "-destination", "platform=iOS Simulator,name=iPhone 18 Pro",
    "-only-testing:ParentodoUITests/HomeTodoExpansionUITests",
  ]],
  ["another simulator", [
    "-destination", "platform=iOS Simulator,id=BBBBBBBB-1111-2222-3333-444444444444",
    "-only-testing:ParentodoUITests/HomeTodoExpansionUITests",
  ]],
  ["a destination after the separator", [
    "-only-testing:ParentodoUITests/HomeTodoExpansionUITests",
    "--", "-destination", "platform=iOS Simulator,name=iPhone 18 Pro",
  ]],
]) {
  test(`refuses UI tests with ${name} before xcodebuild`, () => {
    const root = fixture(
      { "StatusPeriodTests.swift": "struct PastWindowCompletionStatsTests {}\n" },
      { "HomeTodoExpansionUITests.swift": "final class HomeTodoExpansionUITests: LoginUITestBase {}\n" },
    );
    const result = run(root, args, "#!/bin/bash\necho BUILD_STARTED\necho 'Test run with 1 test'\n");
    assert.strictEqual(result.status, 2, result.stdout + result.stderr);
    assert.doesNotMatch(result.stdout, /BUILD_STARTED/);
  });
}

test("rejects an empty suite selector even when the UI directory is missing", () => {
  const root = fixture({ "StatusPeriodTests.swift": "struct PastWindowCompletionStatsTests {}\n" });
  const result = run(root, ["-destination", "x", "-only-testing:ParentodoUITests/"]);
  assert.strictEqual(result.status, 4);
  assert.match(result.stderr, /names no suite/);
});

test("refuses a simulator test before xcodebuild when simulator preparation fails", () => {
  const root = fixture({ "A.swift": "struct ATests {}\n" });
  fs.writeFileSync(path.join(root, "scripts", "build", "sim-guard.sh"),
    "#!/bin/bash\nexit 1\n");
  const result = run(root, [
    "-destination", "platform=iOS Simulator,id=AAAAAAAA-1111-2222-3333-444444444444",
    "-only-testing:ParentodoTests/ATests",
  ], "#!/bin/bash\necho BUILD_STARTED\necho 'Test run with 1 test'\n");
  assert.equal(result.status, 1);
  assert.doesNotMatch(result.stdout, /BUILD_STARTED/);
});

test("keeps a name-based unit destination working without simulator preparation", () => {
  const root = fixture({ "A.swift": "struct ATests {}\n" });
  const result = run(root, [
    "-destination", "platform=iOS Simulator,name=iPhone",
    "-only-testing:ParentodoTests/ATests",
  ], "#!/bin/bash\necho BUILD_STARTED\necho 'Test run with 1 test'\n");
  assert.equal(result.status, 0, result.stderr);
  assert.match(result.stdout, /BUILD_STARTED/);
});

test("refuses a second direct UI run while another live run owns the simulator", async (t) => {
  const root = fixture(
    { "A.swift": "struct ATests {}\n" },
    { "HomeTodoExpansionUITests.swift": "final class HomeTodoExpansionUITests: LoginUITestBase {}\n" },
  );
  const lockHolder = holdLock(root);
  t.after(() => { lockHolder.holder.kill("SIGKILL"); fs.rmSync(root, { recursive: true, force: true }); });
  await lockHolder.ready;

  const result = run(root, [
    "-destination", "platform=iOS Simulator,id=AAAAAAAA-1111-2222-3333-444444444444",
    "-only-testing:ParentodoUITests/HomeTodoExpansionUITests",
  ], "#!/bin/bash\necho BUILD_STARTED\necho 'Test run with 1 test'\n");
  assert.equal(result.status, 2, result.stdout + result.stderr);
  assert.match(result.stderr, /another UI run owns/);
  assert.doesNotMatch(result.stdout, /BUILD_STARTED/);
});

test("refuses an incomplete lock record instead of treating it as dead", (t) => {
  const root = fixture(
    { "A.swift": "struct ATests {}\n" },
    { "HomeTodoExpansionUITests.swift": "final class HomeTodoExpansionUITests: LoginUITestBase {}\n" },
  );
  t.after(() => fs.rmSync(root, { recursive: true, force: true }));
  const lock = uiLock(root);
  fs.mkdirSync(lock, { recursive: true });
  fs.writeFileSync(path.join(lock, "pid"), `${process.pid}\n`);

  const result = run(root, [
    "-destination", "platform=iOS Simulator,id=AAAAAAAA-1111-2222-3333-444444444444",
    "-only-testing:ParentodoUITests/HomeTodoExpansionUITests",
  ], "#!/bin/bash\necho BUILD_STARTED\necho 'Test run with 1 test'\n");
  assert.equal(result.status, 2, result.stdout + result.stderr);
  assert.match(result.stderr, /incomplete owner record/);
  assert.doesNotMatch(result.stdout, /BUILD_STARTED/);
});

test("refuses a stale UI lock record and leaves it in place", (t) => {
  const root = fixture(
    { "A.swift": "struct ATests {}\n" },
    { "HomeTodoExpansionUITests.swift": "final class HomeTodoExpansionUITests: LoginUITestBase {}\n" },
  );
  t.after(() => fs.rmSync(root, { recursive: true, force: true }));
  const lock = uiLock(root);
  const dead = deadPid();
  fs.mkdirSync(lock, { recursive: true });
  fs.writeFileSync(path.join(lock, "pid"), `${dead}\n`);
  fs.writeFileSync(path.join(lock, "start"), "Mon Jan  1 00:00:00 2001\n");

  const result = run(root, [
    "-destination", "platform=iOS Simulator,id=AAAAAAAA-1111-2222-3333-444444444444",
    "-only-testing:ParentodoUITests/HomeTodoExpansionUITests",
  ], "#!/bin/bash\necho BUILD_STARTED\necho 'Test run with 1 test'\n");
  assert.equal(result.status, 2, result.stdout + result.stderr);
  assert.match(result.stderr, /another UI run owns/);
  assert.doesNotMatch(result.stdout, /BUILD_STARTED/);
  assert.equal(fs.readFileSync(path.join(lock, "pid"), "utf8").trim(), String(dead));
  assert.ok(fs.existsSync(lock));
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
