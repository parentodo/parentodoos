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
  for (const lib of ["ui-test-lock.sh", "proc-start.sh", "m4-simulator.sh", "m4-simulator.js"]) fs.copyFileSync(path.join(__dirname, "lib", lib), path.join(root, "scripts", "build", "lib", lib));
  fs.writeFileSync(path.join(root, "scripts", "build", "ui-test-simulator.js"), [
    "#!/usr/bin/env node",
    'const [mode, arg] = process.argv.slice(2);',
    'const ids = ["AAAAAAAA-1111-2222-3333-444444444444", "BBBBBBBB-1111-2222-3333-444444444444"];',
    'const id = mode === "destination" ? ids.find((candidate) => arg === `platform=iOS Simulator,id=${candidate}`) : mode === "prepare" ? ids.find((candidate) => arg === candidate) : undefined;',
    "if (!id) process.exit(2);",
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

function run(root, args, scriptBody, env = {}) {
  const bin = path.join(root, "fake-bin");
  fs.mkdirSync(bin, { recursive: true });
  const tmp = path.join(root, "tmp");
  fs.mkdirSync(tmp, { recursive: true });
  fs.writeFileSync(
    path.join(bin, "xcodebuild"),
    scriptBody || "#!/bin/sh\necho 'Test run with 1 test'\n",
    { mode: 0o755 },
  );
  // Every case runs as another Mac than the M4 unless it sets FAKE_LOCAL_HOSTNAME.
  fs.writeFileSync(path.join(bin, "scutil"), '#!/bin/bash\n[ "$*" = "--get LocalHostName" ] && echo "${FAKE_LOCAL_HOSTNAME:-Test-Mac}"\n', { mode: 0o755 });
  return spawnSync("bash", [path.join(root, "scripts", "build", "xcodebuild-test.sh"), ...args], {
    encoding: "utf8",
    timeout: 600000,
    env: { ...process.env, PATH: `${bin}:${process.env.PATH}`, TMPDIR: tmp, PARENTODO_CONFIG_DIR: path.join(root, "config"), PARENTODO_UI_TEST_WAIT_SECONDS: "300", ...env },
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
  ["an unknown simulator", [
    "-destination", "platform=iOS Simulator,id=CCCCCCCC-1111-2222-3333-444444444444",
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

test("on a machine allowed two UI runs, a run on simulator B proceeds while another holds simulator A", async (t) => {
  const root = fixture(
    { "A.swift": "struct ATests {}\n" },
    { "HomeTodoExpansionUITests.swift": "final class HomeTodoExpansionUITests: LoginUITestBase {}\n" },
  );
  const lockHolder = holdLock(root);
  t.after(() => { lockHolder.holder.kill("SIGKILL"); fs.rmSync(root, { recursive: true, force: true }); });
  await lockHolder.ready;

  const result = run(root, [
    "-destination", "platform=iOS Simulator,id=BBBBBBBB-1111-2222-3333-444444444444",
    "-only-testing:ParentodoUITests/HomeTodoExpansionUITests",
  ], "#!/bin/bash\necho BUILD_STARTED\necho 'Test run with 1 test'\n", { PARENTODO_UI_TEST_MAX_CONCURRENT: "2" });
  assert.equal(result.status, 0, result.stdout + result.stderr);
  assert.match(result.stdout, /BUILD_STARTED/);
});

test("by default a UI run on simulator B waits for simulator A's run and gives up at its timeout", async (t) => {
  const root = fixture(
    { "A.swift": "struct ATests {}\n" },
    { "HomeTodoExpansionUITests.swift": "final class HomeTodoExpansionUITests: LoginUITestBase {}\n" },
  );
  const lockHolder = holdLock(root);
  t.after(() => { lockHolder.holder.kill("SIGKILL"); fs.rmSync(root, { recursive: true, force: true }); });
  await lockHolder.ready;

  const result = run(root, [
    "-destination", "platform=iOS Simulator,id=BBBBBBBB-1111-2222-3333-444444444444",
    "-only-testing:ParentodoUITests/HomeTodoExpansionUITests",
  ], "#!/bin/bash\necho BUILD_STARTED\necho 'Test run with 1 test'\n", { PARENTODO_UI_TEST_WAIT_SECONDS: "1", PARENTODO_UI_TEST_WAIT_POLL_SECONDS: "0.2" });
  assert.equal(result.status, 2);
  assert.match(result.stderr, /waiting for a UI run slot/);
  assert.match(result.stderr, /at most 1/);
  assert.doesNotMatch(result.stdout, /BUILD_STARTED/);
});

test("a UI run without a single destination names the iPhone 12 requirement", () => {
  const root = fixture(
    { "A.swift": "struct ATests {}\n" },
    { "HomeTodoExpansionUITests.swift": "final class HomeTodoExpansionUITests: LoginUITestBase {}\n" },
  );
  const result = run(root, ["-only-testing:ParentodoUITests/HomeTodoExpansionUITests"]);
  assert.equal(result.status, 2);
  assert.match(result.stderr, /iPhone 12-type or iPhone Duo simulator/);
  assert.doesNotMatch(result.stderr, /iPhone 18 Pro/);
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

const SIM = "platform=iOS Simulator,id=AAAAAAAA-1111-2222-3333-444444444444";
const XCTESTRUN = "Parentodo_Parentodo_iphonesimulator26.5-x86_64.xctestrun";
const PLIST = `<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>__xctestrun_metadata__</key><dict><key>FormatVersion</key><integer>2</integer></dict>
<key>TestConfigurations</key><array><dict><key>Name</key><string>Test Scheme Action</string>
<key>TestTargets</key><array><dict><key>BlueprintName</key><string>ParentodoTests</string>
<key>EnvironmentVariables</key><dict><key>A</key><string>1</string></dict>
<key>TestingEnvironmentVariables</key><dict><key>B</key><string>2</string></dict>
</dict></array></dict></array></dict></plist>
`;

function gitFixture() {
  const root = fixture({ "A.swift": "struct ATests {}\n" });
  fs.writeFileSync(path.join(root, "scripts", "build", "sim-guard.sh"), "#!/bin/bash\nexit 0\n");
  const git = (...args) => execFileSync("git", ["-C", root, "-c", "user.email=t@t", "-c", "user.name=t", ...args], { encoding: "utf8" });
  git("init", "-q");
  git("add", "-A");
  git("commit", "-q", "-m", "init");
  return { root, git, dd: path.join(root, "dd") };
}

const FAKE = `#!/bin/bash
dd=""; xr=""; prev=""; scheme=Parentodo
for a in "$@"; do
  [ "$prev" = "-derivedDataPath" ] && dd="$a"
  [ "$prev" = "-scheme" ] && scheme="$a"
  [ "$prev" = "-xctestrun" ] && xr="$a"
  [ "$prev" = "-resultBundlePath" ] && mkdir -p "$a"
  prev="$a"
done
case "$1" in
  build-for-testing)
    echo "CALL build-for-testing" >> "$FAKE_CALLS"
    mkdir -p "$dd/Build/Products"
    out="$dd/Build/Products/${XCTESTRUN}"
    [ "$scheme" = ParentodoUITests ] && out="$dd/Build/Products/ParentodoUITests_iphonesimulator26.5-x86_64.xctestrun"
    cat > "$out" <<'PL'
${PLIST}PL
    ;;
  test-without-building)
    echo "CALL test-without-building" >> "$FAKE_CALLS"
    printf 'ARG %s\\n' "$@"
    /usr/libexec/PlistBuddy -c "Print :TestConfigurations:0:TestTargets:0:EnvironmentVariables:PARENTODO_EMULATOR_PORT_OFFSET" "$xr" | sed 's/^/ENV_ENV /'
    /usr/libexec/PlistBuddy -c "Print :TestConfigurations:0:TestTargets:0:TestingEnvironmentVariables:PARENTODO_EMULATOR_PORT_OFFSET" "$xr" | sed 's/^/ENV_TEST /'
    echo 'Test run with 1 test'
    ;;
  *)
    echo "CALL legacy" >> "$FAKE_CALLS"
    echo 'Test run with 1 test'
    ;;
esac
`;

function invoke(g, mode, extra = [], env = {}) {
  const calls = path.join(g.root, "calls.log");
  const args = [mode, "-derivedDataPath", g.dd, "-destination", SIM, ...extra];
  const result = run(g.root, args, FAKE, { FAKE_CALLS: calls, ...env });
  result.calls = fs.existsSync(calls) ? fs.readFileSync(calls, "utf8") : "";
  return result;
}
const build = (g, extra, env) => invoke(g, "build", extra, env);
const testRun = (g, extra = [], env) => invoke(g, "test", ["-only-testing:ParentodoTests/ATests", ...extra], env);
const record = (g) => path.join(g.dd, "build-once", "Parentodo.record");

test("build records the built commit and the xctestrun", () => {
  const g = gitFixture();
  const result = build(g);
  assert.strictEqual(result.status, 0, result.stdout + result.stderr);
  assert.match(result.stdout, /BUILD=built/);
  assert.ok(fs.existsSync(path.join(g.dd, "Build", "Products", XCTESTRUN)));
  const head = g.git("rev-parse", "HEAD").trim();
  assert.match(fs.readFileSync(record(g), "utf8"), new RegExp(`^head=${head}$`, "m"));
});

test("build reuses a matching record without invoking xcodebuild", () => {
  const g = gitFixture();
  assert.strictEqual(build(g).status, 0);
  const again = build(g);
  assert.strictEqual(again.status, 0, again.stderr);
  assert.match(again.stdout, /BUILD=reused/);
  assert.strictEqual(again.calls.match(/build-for-testing/g).length, 1);
});

test("test runs against the recorded build and reports the count", () => {
  const g = gitFixture();
  build(g);
  const result = testRun(g);
  assert.strictEqual(result.status, 0, result.stdout + result.stderr);
  assert.match(result.stdout, /EXECUTED=1 RESULT=pass/);
  assert.match(result.stdout, /ARG test-without-building/);
});

test("test refuses with exit 6 after a new commit and names HEAD", () => {
  const g = gitFixture();
  build(g);
  fs.writeFileSync(path.join(g.root, "parentodo-ios", "ParentodoTests", "B.swift"), "struct BTests {}\n");
  g.git("add", "-A");
  g.git("commit", "-q", "-m", "next");
  const result = testRun(g);
  assert.strictEqual(result.status, 6, result.stdout + result.stderr);
  assert.match(result.stderr, new RegExp(g.git("rev-parse", "HEAD").trim()));
  assert.doesNotMatch(result.calls, /test-without-building/);
});

test("test refuses with exit 6 after a tracked file is edited", () => {
  const g = gitFixture();
  build(g);
  fs.appendFileSync(path.join(g.root, "parentodo-ios", "ParentodoTests", "A.swift"), "// edit\n");
  const result = testRun(g);
  assert.strictEqual(result.status, 6, result.stdout + result.stderr);
  assert.match(result.stderr, /STALE=tree/);
});

test("test refuses after an untracked source file appears under parentodo-ios", () => {
  const g = gitFixture();
  build(g);
  fs.writeFileSync(path.join(g.root, "parentodo-ios", "New.swift"), "let x = 1\n");
  assert.strictEqual(testRun(g).status, 6);
});

test("a build made dirty is refused once the tree is clean again", () => {
  const g = gitFixture();
  const file = path.join(g.root, "parentodo-ios", "ParentodoTests", "A.swift");
  const clean = fs.readFileSync(file, "utf8");
  fs.appendFileSync(file, "// dirty\n");
  assert.strictEqual(build(g).status, 0);
  assert.strictEqual(testRun(g).status, 0, "dirty build must match the same dirty tree");
  fs.writeFileSync(file, clean);
  assert.strictEqual(testRun(g).status, 6);
});

test("test without a recorded build exits 6", () => {
  const g = gitFixture();
  const result = testRun(g);
  assert.strictEqual(result.status, 6, result.stdout + result.stderr);
  assert.match(result.stderr, /run: xcodebuild-test\.sh build/);
});

test("two test runs get distinct result bundles and run dirs", () => {
  const g = gitFixture();
  build(g);
  const runs = [testRun(g), testRun(g)];
  const bundles = runs.map((r) => r.stdout.match(/ARG (.*Result\.xcresult)/)[1]);
  const dirs = runs.map((r) => r.stdout.match(/RUN_DIR=(\S+)/)[1]);
  assert.notStrictEqual(bundles[0], bundles[1]);
  assert.notStrictEqual(dirs[0], dirs[1]);
  for (const d of [...bundles, ...dirs]) assert.ok(fs.existsSync(d), d);
});

test("selector validation still exits 4 in test mode before xcodebuild", () => {
  const g = gitFixture();
  build(g);
  const result = invoke(g, "test", ["-only-testing:ParentodoTests/NoSuchTests"]);
  assert.strictEqual(result.status, 4);
  assert.doesNotMatch(result.calls, /test-without-building/);
});

test("the emulator port offset lands in the per-run xctestrun copy only", () => {
  const g = gitFixture();
  build(g);
  const result = testRun(g, [], { PARENTODO_EMULATOR_PORT_OFFSET: "30" });
  assert.strictEqual(result.status, 0, result.stdout + result.stderr);
  assert.match(result.stdout, /ENV_ENV 30/);
  assert.match(result.stdout, /ENV_TEST 30/);
  const copy = result.stdout.match(/ARG (.*run-.*\.xctestrun)/)[1];
  assert.ok(!fs.existsSync(copy), "per-run copy must be deleted");
  assert.doesNotMatch(fs.readFileSync(path.join(g.dd, "Build", "Products", XCTESTRUN), "utf8"), /PORT_OFFSET/);
});

test("test refuses KEY=VALUE build settings with exit 2", () => {
  const g = gitFixture();
  build(g);
  const result = testRun(g, ["--", "SWIFT_VERSION=6"]);
  assert.strictEqual(result.status, 2, result.stdout + result.stderr);
  assert.doesNotMatch(result.calls, /test-without-building/);
});

test("legacy mode deletes build-once records before building", () => {
  const g = gitFixture();
  build(g);
  assert.ok(fs.existsSync(record(g)));
  const result = run(g.root, ["-destination", "x", "-derivedDataPath", g.dd, "-only-testing:ParentodoTests/ATests"], FAKE, { FAKE_CALLS: path.join(g.root, "calls.log") });
  assert.strictEqual(result.status, 0, result.stdout + result.stderr);
  assert.ok(!fs.existsSync(record(g)));
});

// Both schemes write the same Debug-iphonesimulator/Parentodo.app, so a build of either scheme replaces the app
// the other scheme's record describes (review M1: a UI build from another branch turned a unit test green).
test("building another scheme in the same DerivedData invalidates this scheme's record", () => {
  const g = gitFixture();
  assert.strictEqual(build(g).status, 0);
  const ui = build(g, ["-scheme", "ParentodoUITests"]);
  assert.strictEqual(ui.status, 0, ui.stdout + ui.stderr);
  assert.ok(!fs.existsSync(record(g)), "the Parentodo record must not survive a ParentodoUITests build");
  const result = testRun(g);
  assert.strictEqual(result.status, 6, result.stdout + result.stderr);
  assert.doesNotMatch(result.calls, /test-without-building/);
});

// Review M2: the documented way to pass build settings was silently skipped as BUILD=reused.
test("build with different build settings rebuilds instead of reusing", () => {
  const g = gitFixture();
  assert.strictEqual(build(g).status, 0);
  const again = build(g, ["--", "SWIFT_ACTIVE_COMPILATION_CONDITIONS=DEBUG UITEST_STUBS"]);
  assert.strictEqual(again.status, 0, again.stdout + again.stderr);
  assert.match(again.stdout, /BUILD=built/);
  assert.strictEqual(again.calls.match(/build-for-testing/g).length, 2);
  const same = build(g, ["--", "SWIFT_ACTIVE_COMPILATION_CONDITIONS=DEBUG UITEST_STUBS"]);
  assert.match(same.stdout, /BUILD=reused/);
});

test("build for another simulator of the same platform reuses the products", () => {
  const g = gitFixture();
  assert.strictEqual(build(g).status, 0);
  const calls = path.join(g.root, "calls.log");
  const other = run(g.root, ["build", "-derivedDataPath", g.dd, "-destination", "platform=iOS Simulator,id=BBBBBBBB-1111-2222-3333-444444444444"], FAKE, { FAKE_CALLS: calls });
  assert.strictEqual(other.status, 0, other.stdout + other.stderr);
  assert.match(other.stdout, /BUILD=reused/);
});

// Three lanes passed a zsh suite list as one word; the run waited for a simulator, then failed late.
for (const word of [
  "-only-testing:ParentodoTests/ATests ParentodoTests/ATests",
  "-only-testing:ParentodoTests/ATests -only-testing:ParentodoTests/ATests",
  "ParentodoTests/ATests ParentodoTests/ATests",
]) {
  test(`refuses a suite list passed as one word, with an array example: ${word}`, () => {
    const g = gitFixture();
    build(g);
    const result = invoke(g, "test", [word]);
    assert.strictEqual(result.status, 4, result.stdout + result.stderr);
    assert.match(result.stderr, /one word/);
    assert.match(result.stderr, /"\$\{sel\[@\]\}"/);
    assert.doesNotMatch(result.calls, /test-without-building/);
  });
}

test("check validates selectors without a build, a destination or a simulator", () => {
  const g = gitFixture();
  const ok = run(g.root, ["check", "-only-testing:ParentodoTests/ATests"], FAKE, { FAKE_CALLS: path.join(g.root, "calls.log") });
  assert.strictEqual(ok.status, 0, ok.stdout + ok.stderr);
  assert.match(ok.stdout, /SELECTORS=ok/);
  const bad = run(g.root, ["check", "-only-testing:ParentodoTests/NoSuchTests"], FAKE);
  assert.strictEqual(bad.status, 4);
  const word = run(g.root, ["check", "-only-testing:ParentodoTests/ATests ParentodoTests/ATests"], FAKE);
  assert.strictEqual(word.status, 4);
  assert.ok(!fs.existsSync(path.join(g.root, "calls.log")), "check never calls xcodebuild");
});

// Review should-fix 2: on the M4, a unit run straight through xcodebuild-test.sh (as scripts/AGENTS.md recommends) reached
// any device. The guard now refuses before sim-guard prepare and before xcodebuild.
test("on the M4, a unit run on another simulator, or on one named by name, is refused before anything starts", () => {
  const root = fixture({ "A.swift": "struct ATests {}\n" });
  const duo = "DDDDDDDD-0000-4000-8000-00000000D0D0";
  const twelve = "AAAAAAAA-1111-2222-3333-444444444444";
  fs.writeFileSync(path.join(root, "devices.json"), JSON.stringify({ devices: { runtime: [
    { udid: twelve, name: "iPhone 12", isAvailable: true, deviceTypeIdentifier: "com.apple.CoreSimulator.SimDeviceType.iPhone-12" },
    { udid: duo, name: "iPhone Duo", isAvailable: true, deviceTypeIdentifier: "com.apple.CoreSimulator.SimDeviceType.iPhone-Duo" },
  ] } }));
  fs.writeFileSync(path.join(root, "scripts", "build", "sim-guard.sh"), "#!/bin/bash\necho PREPARED\n");
  const binDir = path.join(root, "fake-bin");
  fs.mkdirSync(binDir, { recursive: true });
  fs.writeFileSync(path.join(binDir, "xcrun"), `#!/bin/bash\n[ "$1" = simctl ] && exec /bin/cat ${JSON.stringify(path.join(root, "devices.json"))}\nexit 99\n`, { mode: 0o755 });
  const xcodebuild = "#!/bin/bash\necho BUILD_STARTED\necho 'Test run with 1 test'\n";
  const m4 = { FAKE_LOCAL_HOSTNAME: "Jasons-MacBook-Air" };
  const fix = `Fix: pass -destination 'platform=iOS Simulator,id=${duo}' (the iPhone Duo), then run the same command again`;
  for (const [destination, why] of [
    [`platform=iOS Simulator,id=${twelve}`, `${twelve} is iPhone 12`],
    ["platform=iOS Simulator,name=iPhone 12", "the destination 'platform=iOS Simulator,name=iPhone 12' names a simulator by name, not by id"],
  ]) {
    const refused = run(root, ["-destination", destination, "-only-testing:ParentodoTests/ATests"], xcodebuild, m4);
    assert.equal(refused.status, 2, refused.stdout + refused.stderr);
    assert.equal(refused.stderr.trim(), `xcodebuild-test: this Mac is the M4, which builds and tests only on the iPhone Duo simulator, but ${why}. ${fix}`);
    assert.doesNotMatch(refused.stdout, /PREPARED|BUILD_STARTED/);
  }
  const allowed = run(root, ["-destination", `platform=iOS Simulator,id=${duo}`, "-only-testing:ParentodoTests/ATests"], xcodebuild, m4);
  assert.equal(allowed.status, 0, allowed.stderr);
  assert.match(allowed.stdout, /BUILD_STARTED/);
  const elsewhere = run(root, ["-destination", `platform=iOS Simulator,id=${twelve}`, "-only-testing:ParentodoTests/ATests"], xcodebuild, { FAKE_LOCAL_HOSTNAME: "Jasons-MacBook-Pro" });
  assert.equal(elsewhere.status, 0, elsewhere.stderr);
});
