const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const test = require("node:test");

const sourcePath = path.join(__dirname, "local-build.sh");
const testPassesPath = path.join(__dirname, "lib", "test-passes.sh");
const source = fs.readFileSync(sourcePath, "utf8");
const testPasses = fs.existsSync(testPassesPath) ? fs.readFileSync(testPassesPath, "utf8") : "";
const fullSource = `${source}\n${testPasses}`;

function writeExecutable(filePath, contents) {
  fs.writeFileSync(filePath, contents, { mode: 0o755 });
}

function makeFixture(t, { preflightContents, withPlist = true, withAudit = false } = {}) {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), "parentodo-local-build-"));
  t.after(() => fs.rmSync(root, { recursive: true, force: true }));

  const scriptsDir = path.join(root, "scripts");
  const iosDir = path.join(root, "parentodo-ios");
  const binDir = path.join(root, "bin");
  fs.mkdirSync(path.join(iosDir, "ParentodoTests", "Integration"), { recursive: true });
  fs.mkdirSync(path.join(iosDir, "Parentodo", "Resources"), { recursive: true });
  if (withPlist) {
    fs.writeFileSync(path.join(iosDir, "Parentodo", "Resources", "GoogleService-Info.plist"), "{}\n");
  }
  fs.mkdirSync(binDir, { recursive: true });
  fs.mkdirSync(path.join(root, "functions"), { recursive: true });
  fs.writeFileSync(path.join(root, "functions", "package.json"), '{"scripts":{"test":"true"}}\n');
  fs.mkdirSync(scriptsDir, { recursive: true });
  fs.copyFileSync(sourcePath, path.join(scriptsDir, "local-build.sh"));
  fs.copyFileSync(path.join(__dirname, "build-paths.sh"), path.join(scriptsDir, "build-paths.sh"));
  fs.writeFileSync(path.join(scriptsDir, "validate-siri-artifact.js"),
    'if (process.env.ARTIFACT_GATE_STUB_RC === "1") { console.error("artifact rejected"); process.exit(1); }\n');
  if (fs.existsSync(testPassesPath)) {
    fs.mkdirSync(path.join(scriptsDir, "lib"), { recursive: true });
    fs.copyFileSync(testPassesPath, path.join(scriptsDir, "lib", "test-passes.sh"));
  }
  writeExecutable(
    path.join(scriptsDir, "xcodebuild-isolated.sh"),
    fs.readFileSync(path.join(__dirname, "xcodebuild-isolated.sh"), "utf8"),
  );
  fs.writeFileSync(
    path.join(scriptsDir, "emulator-lib.sh"),
    [
      "start_or_reuse_emulators() { return 0; }",
      "cleanup_emulators() { return 0; }",
      "emulators_running() { return 0; }",
      "",
    ].join("\n"),
  );
  writeExecutable(
    path.join(binDir, "npm"),
    "#!/bin/bash\nexit \"${PARENTODO_FUNCTIONS_TEST_STUB_RC:-0}\"\n",
  );
  writeExecutable(
    path.join(scriptsDir, "run-rules-suite.sh"),
    "#!/bin/bash\nexit \"${PARENTODO_RULES_SUITE_STUB_RC:-0}\"\n",
  );
  writeExecutable(
    path.join(scriptsDir, "preflight-doctor.sh"),
    preflightContents ?? "#!/bin/bash\nexit 0\n",
  );

  if (withAudit) {
    fs.mkdirSync(path.join(iosDir, "scripts"), { recursive: true });
    writeExecutable(
      path.join(iosDir, "scripts", "accessibility-audit.sh"),
      `#!/bin/bash
set -eu
n=0
[ -f "$AUDIT_STUB_COUNTER" ] && n=$(cat "$AUDIT_STUB_COUNTER")
n=$((n + 1))
printf '%s\\n' "$n" > "$AUDIT_STUB_COUNTER"
printf '%s %s\\n' "$SRCROOT" "$*" >> "$AUDIT_STUB_LOG"
case "\${AUDIT_STUB_MODE:-empty}" in
  ok)
    echo "✅ [A11y Audit] 5/5 interactive elements have identifiers (100.0% coverage)"
    exit 0
    ;;
  recover)
    if [ "$n" -ge 2 ]; then
      echo "✅ [A11y Audit] 5/5 interactive elements have identifiers (100.0% coverage)"
      exit 0
    fi
    ;;
  unavailable)
    echo "⚠️  [A11y Audit] audit unavailable: axe describe-ui failed (exit 3)"
    exit 3
    ;;
esac
echo "⚠️  [A11y Audit] Only 0 interactive elements found (min 3). App may not be loaded. Skipping."
`,
    );
  }

  writeExecutable(
    path.join(binDir, "sleep"),
    "#!/bin/bash\nexit 0\n",
  );

  writeExecutable(
    path.join(binDir, "xcodebuild"),
    `#!/bin/bash
set -eu
printf '%s\\n' "$*" >> "$XCODEBUILD_LOG"
mode="$1"
derived_data=""
result_bundle=""
while [ "$#" -gt 0 ]; do
  case "$1" in
    -derivedDataPath) derived_data="$2"; shift 2 ;;
    -resultBundlePath) result_bundle="$2"; shift 2 ;;
    *) shift ;;
  esac
done
if [ "$mode" = test ]; then
  case "\${SKIP_XCRESULT_LABEL:-}" in
    unit) if [[ "$result_bundle" == *Parentodo-unit.xcresult ]]; then exit 0; fi ;;
    integration) if [[ "$result_bundle" == *Parentodo-integration.xcresult ]]; then exit 0; fi ;;
  esac
  mkdir -p "$result_bundle"
  printf 'test-pass:%s\\n' "$result_bundle"
  mkdir -p "$derived_data/Build/Products/Debug-iphonesimulator/Parentodo.app/PlugIns/Injected.xctest"
else
  printf 'final-app-build\\n'
  mkdir -p "$derived_data/Build/Products/Debug-iphonesimulator/Parentodo.app"
  mkdir -p "$derived_data/Build/Products/Debug-iphoneos/Parentodo.app"
fi
`,
  );
  writeExecutable(
    path.join(binDir, "xcodegen"),
    `#!/bin/bash
set -eu
if [ "\${1:-}" = "--version" ]; then
  echo "Version: 2.44.2"
  exit 0
fi
printf '%s\\n' "$*" >> "$XCODEGEN_LOG"
mkdir -p Parentodo.xcodeproj
printf '%s\n' 'GoogleService-Info.plist' > Parentodo.xcodeproj/project.pbxproj
`,
  );
  writeExecutable(
    path.join(binDir, "curl"),
    "#!/bin/bash\nexit 0\n",
  );
  writeExecutable(
    path.join(binDir, "open"),
    '#!/bin/bash\nexit "${FAIL_SIMULATOR_GUI:-0}"\n',
  );
  writeExecutable(
    path.join(binDir, "xcrun"),
    `#!/bin/bash
printf '%s\n' "$*" >> "$XCRUN_LOG"
if [ "\${1:-}" = xctrace ]; then
  echo 'iPhone (3) (27.3) (00008140-001E6C6C1AEB001C)'
fi
if [ "\${1:-}" = xccov ]; then
  case "\${FAKE_COVERAGE_MODE:-passed}" in
    below) printf '%s\\n' '{"targets":[{"name":"Parentodo.app","files":[{"path":"/Sources/File.swift","coveredLines":79,"executableLines":100}]}]}' ;;
    nonfinite) printf '%s\\n' '{"targets":[{"name":"Parentodo.app","files":[{"path":"/Sources/File.swift","coveredLines":NaN,"executableLines":100}]}]}' ;;
    *) printf '%s\\n' '{"targets":[{"name":"Parentodo.app","files":[{"path":"/Sources/File.swift","coveredLines":85,"executableLines":100}]}]}' ;;
  esac
fi
exit 0
`,
  );

  fs.writeFileSync(
    path.join(iosDir, "ParentodoTests", "Integration", "SampleIntegrationTests.swift"),
    "final class SampleIntegrationTests {}\n",
  );

  return {
    root,
    iosDir,
    binDir,
    localBuild: path.join(scriptsDir, "local-build.sh"),
    xcodebuildLog: path.join(root, "xcodebuild.log"),
    xcrunLog: path.join(root, "xcrun.log"),
    xcodegenLog: path.join(root, "xcodegen.log"),
    buildLog: path.join(root, "build.log"),
  };
}

function runLocalBuild(fixture, options = {}) {
  const environment = {
    ...process.env,
    PATH: `${fixture.binDir}${path.delimiter}${process.env.PATH}`,
    PARENTODO_BUILD_NO_SLOT: "1",
    PARENTODO_BUILD_LOG: fixture.buildLog,
    XCODEBUILD_LOG: fixture.xcodebuildLog,
    XCRUN_LOG: fixture.xcrunLog,
    XCODEGEN_LOG: fixture.xcodegenLog,
    TEST_TIMEOUT: "1",
    DEVELOPMENT_TEAM: "TESTTEAM",
    PARENTODO_SIMULATOR_ID: "00000000-0000-0000-0000-000000000001",
    ...options.environment,
  };
  if (options.callerPath === undefined) {
    delete environment.XCODEBUILD_DERIVED_DATA_PATH;
  } else {
    environment.XCODEBUILD_DERIVED_DATA_PATH = options.callerPath;
  }
  return spawnSync(
    "bash",
    [fixture.localBuild, ...(options.args ?? ["--skip-preflight", "--skip-tests"])],
    { cwd: fixture.root, env: environment, encoding: "utf8" },
  );
}

function xcodebuildCalls(fixture) {
  if (!fs.existsSync(fixture.xcodebuildLog)) return [];
  return fs.readFileSync(fixture.xcodebuildLog, "utf8").trim().split("\n").filter(Boolean);
}

function xcodegenCalls(fixture) {
  if (!fs.existsSync(fixture.xcodegenLog)) return [];
  return fs.readFileSync(fixture.xcodegenLog, "utf8").trim().split("\n").filter(Boolean);
}

function stubBuildSlot(fixture) {
  const argvLog = path.join(fixture.root, "build-slot-argv.log");
  writeExecutable(
    path.join(fixture.root, "scripts", "build-slot.sh"),
    '#!/bin/bash\nprintf "%s\\n" "$*" >> "$BUILD_SLOT_ARGV_LOG"\nexit 0\n',
  );
  return argvLog;
}

test("local-build re-execs into a kept build slot by default", (t) => {
  const fixture = makeFixture(t);
  const argvLog = stubBuildSlot(fixture);
  const result = runLocalBuild(fixture, {
    args: ["--skip-preflight", "--skip-tests"],
    environment: { PARENTODO_BUILD_NO_SLOT: "", BUILD_SLOT: "", BUILD_SLOT_ARGV_LOG: argvLog },
  });
  assert.equal(result.status, 0, result.stdout + result.stderr);
  assert.deepEqual(fs.readFileSync(argvLog, "utf8").trim().split("\n"), [
    `run --keep-derived-data -- ${fixture.localBuild} --skip-preflight --skip-tests`,
  ]);
  assert.deepEqual(xcodebuildCalls(fixture), []);
});

test("local-build does not re-exec when BUILD_SLOT is already set", (t) => {
  const fixture = makeFixture(t);
  const argvLog = stubBuildSlot(fixture);
  const result = runLocalBuild(fixture, {
    args: ["--skip-preflight", "--skip-tests"],
    environment: { PARENTODO_BUILD_NO_SLOT: "", BUILD_SLOT: "3", BUILD_SLOT_ARGV_LOG: argvLog },
  });
  assert.equal(result.status, 0, result.stdout + result.stderr);
  assert.equal(fs.existsSync(argvLog), false, "local-build re-executed build-slot.sh");
  assert.equal(xcodebuildCalls(fixture).length, 1);
});

test("local-build refuses to generate a project before the Firebase plist exists", (t) => {
  const fixture = makeFixture(t, { withPlist: false });
  const result = runLocalBuild(fixture, { args: ["--skip-preflight"] });
  assert.notEqual(result.status, 0);
  assert.match(result.stdout + result.stderr, /missing .*GoogleService-Info\.plist/);
  assert.deepEqual(xcodegenCalls(fixture), []);
  assert.deepEqual(xcodebuildCalls(fixture), []);
});

test("local-build refuses to build when the Firestore rules suite fails", (t) => {  const fixture = makeFixture(t);
  const result = runLocalBuild(fixture, {
    args: ["--skip-preflight"],
    environment: { PARENTODO_RULES_SUITE_STUB_RC: "1" },
  });
  assert.notEqual(result.status, 0);
  assert.match(result.stdout + result.stderr, /Firestore rules suite FAILED/);
  assert.deepEqual(xcodebuildCalls(fixture), []);
});

test("local-build requires an explicit simulator and targets only that UDID", (t) => {
  const fixture = makeFixture(t);
  const missing = runLocalBuild(fixture, { environment: { PARENTODO_SIMULATOR_ID: "" } });
  assert.notEqual(missing.status, 0);
  assert.match(missing.stdout + missing.stderr, /caller-owned simulator UDID/);
  assert.deepEqual(xcodebuildCalls(fixture), []);
  const id = "00000000-0000-0000-0000-000000000001";
  const result = runLocalBuild(fixture, { args: ["--skip-preflight"] });
  assert.equal(result.status, 0, result.stdout + result.stderr);
  const calls = xcodebuildCalls(fixture);
  assert.equal(calls.length, 4);
  const retainedLog = fs.readFileSync(fixture.buildLog, "utf8");
  for (const pass of ["unit", "integration", "ui"]) {
    assert.match(retainedLog, new RegExp(`test-pass:.*Parentodo-${pass}\\.xcresult`));
  }
  assert.match(retainedLog, /final-app-build/);
  assert.ok(calls.every((call) => call.includes(`platform=iOS Simulator,id=${id}`)));
  assert.ok(calls[0].includes("-parallel-testing-enabled NO"));
  assert.ok(calls[1].includes("-parallel-testing-enabled NO"));
  const commands = fs.readFileSync(fixture.xcrunLog, "utf8");
  assert.match(commands, new RegExp(`simctl keychain ${id} reset`));
  assert.doesNotMatch(commands, /simctl (?:keychain|install|launch) booted/);
});

test("all simulator test passes use ad-hoc signing without a developer team or env file", (t) => {
  const fixture = makeFixture(t);
  const result = runLocalBuild(fixture, {
    args: ["--skip-preflight"],
    environment: { DEVELOPMENT_TEAM: "", PARENTODO_SKIP_KEYCHAIN_RESET: "1" },
  });
  assert.equal(result.status, 0, result.stdout + result.stderr);
  const calls = xcodebuildCalls(fixture);
  assert.equal(calls.length, 4);
  for (const call of calls) {
    assert.match(call, /CODE_SIGN_IDENTITY=-/);
    assert.doesNotMatch(call, /CODE_SIGNING_ALLOWED=NO|Apple Development|DEVELOPMENT_TEAM=/);
  }
  assert.match(calls[2], /-parallel-testing-enabled NO/);
});

function auditStubPaths(fixture) {
  return {
    counter: path.join(fixture.root, "audit-count"),
    log: path.join(fixture.root, "audit.log"),
  };
}

function auditInvocations(fixture) {
  const { counter } = auditStubPaths(fixture);
  return fs.existsSync(counter) ? Number(fs.readFileSync(counter, "utf8").trim()) : 0;
}

test("local-build keeps the fast path when the first accessibility scan finds elements", (t) => {
  const fixture = makeFixture(t, { withAudit: true });
  const stub = auditStubPaths(fixture);
  const result = runLocalBuild(fixture, {
    environment: { AUDIT_STUB_COUNTER: stub.counter, AUDIT_STUB_LOG: stub.log, AUDIT_STUB_MODE: "ok" },
  });
  assert.equal(result.status, 0, result.stdout + result.stderr);
  assert.equal(auditInvocations(fixture), 1);
  const commands = fs.readFileSync(fixture.xcrunLog, "utf8");
  assert.equal((commands.match(/simctl launch /g) ?? []).length, 1);
  assert.doesNotMatch(commands, /simctl terminate/);
});

test("local-build rescans after an empty accessibility tree and passes once the app renders", (t) => {
  const fixture = makeFixture(t, { withAudit: true });
  const stub = auditStubPaths(fixture);
  const result = runLocalBuild(fixture, {
    environment: { AUDIT_STUB_COUNTER: stub.counter, AUDIT_STUB_LOG: stub.log, AUDIT_STUB_MODE: "recover" },
  });
  assert.equal(result.status, 0, result.stdout + result.stderr);
  assert.equal(auditInvocations(fixture), 2);
  assert.match(result.stdout, /interactive elements have identifiers/);
  const commands = fs.readFileSync(fixture.xcrunLog, "utf8");
  assert.match(commands, /simctl terminate 00000000-0000-0000-0000-000000000001 com\.2pac\.parentodo\.dev/);
  assert.equal((commands.match(/simctl launch /g) ?? []).length, 2);
});

test("local-build fails the gate when the accessibility audit tool is unavailable", (t) => {
  const fixture = makeFixture(t, { withAudit: true });
  const stub = auditStubPaths(fixture);
  const result = runLocalBuild(fixture, {
    environment: { AUDIT_STUB_COUNTER: stub.counter, AUDIT_STUB_LOG: stub.log, AUDIT_STUB_MODE: "unavailable" },
  });
  assert.notEqual(result.status, 0);
  assert.match(result.stdout + result.stderr, /audit unavailable: axe describe-ui failed/);
  assert.match(result.stdout + result.stderr, /accessibility audit unavailable/);
  assert.doesNotMatch(result.stdout, /waiting for the first frame and relaunching/);
  assert.equal(auditInvocations(fixture), 1);
  const commands = fs.readFileSync(fixture.xcrunLog, "utf8");
  assert.equal((commands.match(/simctl launch /g) ?? []).length, 1);
});

test("local-build fails the gate when the accessibility tree is still empty after relaunch", (t) => {
  const fixture = makeFixture(t, { withAudit: true });
  const stub = auditStubPaths(fixture);
  const result = runLocalBuild(fixture, {
    environment: { AUDIT_STUB_COUNTER: stub.counter, AUDIT_STUB_LOG: stub.log, AUDIT_STUB_MODE: "empty" },
  });
  assert.notEqual(result.status, 0);
  assert.match(result.stdout + result.stderr, /fewer than 3 interactive elements/);
  assert.match(result.stdout + result.stderr, /\.accessibility-audit-report\.json/);
  assert.equal(auditInvocations(fixture), 2);
  const commands = fs.readFileSync(fixture.xcrunLog, "utf8");
  assert.equal((commands.match(/simctl launch /g) ?? []).length, 2);
});

test("missing Simulator GUI does not bypass required simctl install and launch", (t) => {
  const fixture = makeFixture(t);
  const result = runLocalBuild(fixture, { environment: { FAIL_SIMULATOR_GUI: "1" } });
  assert.equal(result.status, 0, result.stdout + result.stderr);
  assert.match(result.stdout, /Simulator GUI is unavailable/);
  const commands = fs.readFileSync(fixture.xcrunLog, "utf8");
  assert.match(commands, /simctl install 00000000-0000-0000-0000-000000000001/);
  assert.match(commands, /simctl launch 00000000-0000-0000-0000-000000000001 com.2pac.parentodo.dev/);
});

test("local-build captures and validates canonical DerivedData precedence", () => {
  assert.match(source, /CALLER_DERIVED_DATA_PATH="\$\{XCODEBUILD_DERIVED_DATA_PATH:-\}"/);
  assert.match(source, /PREFLIGHT_DD_HANDOFF="\/tmp\/parentodo-preflight-dd-path\.\$\$"/);
  assert.match(source, /if \[ -n "\$CALLER_DERIVED_DATA_PATH" \]/);
  assert.match(source, /elif \[ -n "\$PREFLIGHT_DD_PATH" \]/);
  assert.match(source, /candidate="\$\("\$SCRIPT_DIR\/xcodebuild-isolated\.sh" --print-derived-data-path\)"/);
  assert.match(source, /DerivedData path must be absolute/);
  assert.match(source, /DerivedData path must not be a symlink/);
  assert.match(source, /could not create \$source DerivedData path/);
});

test("local-build passes the canonical path to every xcodebuild command", () => {
  assert.equal((fullSource.match(/\bxcodebuild (?:test|build) \\/g) ?? []).length, 3);
  assert.equal((fullSource.match(/-derivedDataPath "\$DERIVED_DATA_PATH"/g) ?? []).length, 3);
});

test("local-build regenerates the Xcode project only when its signature changes", (t) => {
  const fixture = makeFixture(t);
  fs.writeFileSync(path.join(fixture.iosDir, "project.yml"), "name: Parentodo\n");
  fs.mkdirSync(path.join(fixture.iosDir, "Parentodo", "Sources"), { recursive: true });
  fs.writeFileSync(path.join(fixture.iosDir, "Parentodo", "Sources", "App.swift"), "struct App {}\n");
  const args = ["--skip-preflight", "--skip-tests"];

  let result = runLocalBuild(fixture, { args });
  assert.equal(result.status, 0, result.stdout + result.stderr);
  assert.equal(xcodegenCalls(fixture).length, 1, "first run must generate");

  result = runLocalBuild(fixture, { args });
  assert.equal(result.status, 0, result.stdout + result.stderr);
  assert.equal(xcodegenCalls(fixture).length, 1, "an unchanged project must skip xcodegen");
  assert.match(result.stdout, /skipping xcodegen/);

  fs.writeFileSync(path.join(fixture.iosDir, "Parentodo", "Sources", "Added.swift"), "struct Added {}\n");
  result = runLocalBuild(fixture, { args });
  assert.equal(result.status, 0, result.stdout + result.stderr);
  assert.equal(xcodegenCalls(fixture).length, 2, "an added source file must regenerate");

  fs.writeFileSync(path.join(fixture.iosDir, "project.yml"), "name: Parentodo\n# edited\n");
  result = runLocalBuild(fixture, { args });
  assert.equal(result.status, 0, result.stdout + result.stderr);
  assert.equal(xcodegenCalls(fixture).length, 3, "an edited project.yml must regenerate");

  fs.rmSync(path.join(fixture.iosDir, "Parentodo", "Sources", "Added.swift"));
  result = runLocalBuild(fixture, { args });
  assert.equal(result.status, 0, result.stdout + result.stderr);
  assert.equal(xcodegenCalls(fixture).length, 4, "a removed source file must regenerate");
});

test("local-build has no global DerivedData lookup and uses only canonical cleanup and app paths", () => {
  assert.doesNotMatch(fullSource, /Library\/Developer\/Xcode\/DerivedData\/Parentodo-/);
  assert.match(fullSource, /find "\$DERIVED_DATA_PATH\/Build\/Products"/);
  assert.match(fullSource, /APP_PATH="\$DERIVED_DATA_PATH\/Build\/Products\/Debug-iphoneos\/Parentodo\.app"/);
  assert.match(fullSource, /APP_PATH="\$DERIVED_DATA_PATH\/Build\/Products\/Debug-iphonesimulator\/Parentodo\.app"/);
});

test("caller, current handoff, and default DerivedData paths take precedence in order", (t) => {
  const callerFixture = makeFixture(t);
  const callerPath = path.join(callerFixture.root, "caller-dd");
  let result = runLocalBuild(callerFixture, { callerPath });
  assert.equal(result.status, 0, result.stderr);
  assert.ok(xcodebuildCalls(callerFixture)[0].includes(`-derivedDataPath ${fs.realpathSync(callerPath)}`));

  const handoffPath = path.join(os.tmpdir(), `parentodo-preflight-dd-path.foreign-${process.pid}-${Date.now()}`);
  const foreignContents = path.join(callerFixture.root, "foreign-dd");
  fs.writeFileSync(handoffPath, `${foreignContents}\n`, { mode: 0o600 });
  t.after(() => fs.rmSync(handoffPath, { force: true }));

  const handoffFixture = makeFixture(t, {
    preflightContents: `#!/bin/bash
set -eu
printf '%s\\n' "$PREFLIGHT_DD_HANDOFF_PATH" > "$PREFLIGHT_STUB_LOG"
printf '%s\\n' "$PREFLIGHT_STUB_DD" > "$PREFLIGHT_DD_HANDOFF_PATH"
`,
  });
  const handoffDerivedData = path.join(handoffFixture.root, "handoff-dd");
  const handoffLog = path.join(handoffFixture.root, "handoff.log");
  result = runLocalBuild(handoffFixture, {
    args: ["--skip-tests"],
    environment: {
      PREFLIGHT_STUB_DD: handoffDerivedData,
      PREFLIGHT_STUB_LOG: handoffLog,
    },
  });
  assert.equal(result.status, 0, result.stderr);
  assert.ok(xcodebuildCalls(handoffFixture)[0].includes(`-derivedDataPath ${fs.realpathSync(handoffDerivedData)}`));
  const ownedHandoff = fs.readFileSync(handoffLog, "utf8").trim();
  assert.equal(fs.existsSync(ownedHandoff), false);
  assert.equal(fs.readFileSync(handoffPath, "utf8"), `${foreignContents}\n`);

  const defaultFixture = makeFixture(t);
  result = runLocalBuild(defaultFixture);
  assert.equal(result.status, 0, result.stderr);
  const defaultPath = fs.realpathSync(path.join(defaultFixture.iosDir, ".derivedData"));
  assert.ok(xcodebuildCalls(defaultFixture)[0].includes(`-derivedDataPath ${defaultPath}`));
});

test("local-build rejects relative, symlink, uncreatable, and invalid handoff paths", (t) => {
  const fixture = makeFixture(t);
  let result = runLocalBuild(fixture, { callerPath: "relative-derived-data" });
  assert.notEqual(result.status, 0);
  assert.match(result.stdout, /must be absolute/);

  const symlinkTarget = path.join(fixture.root, "symlink-target");
  const symlinkPath = path.join(fixture.root, "symlink-dd");
  fs.mkdirSync(symlinkTarget);
  fs.symlinkSync(symlinkTarget, symlinkPath);
  result = runLocalBuild(fixture, { callerPath: symlinkPath });
  assert.notEqual(result.status, 0);
  assert.match(result.stdout, /must not be a symlink/);

  const filePath = path.join(fixture.root, "not-a-directory");
  fs.writeFileSync(filePath, "not a directory");
  result = runLocalBuild(fixture, { callerPath: path.join(filePath, "child") });
  assert.notEqual(result.status, 0);
  assert.match(result.stdout, /could not create/);

  const handoffFixture = makeFixture(t, {
    preflightContents: "#!/bin/bash\nprintf '%s\\n' relative-derived-data > \"$PREFLIGHT_DD_HANDOFF_PATH\"\n",
  });
  result = runLocalBuild(handoffFixture, { args: ["--skip-tests"] });
  assert.notEqual(result.status, 0);
  assert.match(result.stdout, /preflight handoff DerivedData path must be absolute/);
});

test("local-build writes an exact mode-0600 coverage summary only after a passing threshold", (t) => {
  const fixture = makeFixture(t);
  const result = runLocalBuild(fixture, { args: [] });
  assert.equal(result.status, 0, result.stderr);

  const outputDir = fs.realpathSync(path.join(fixture.iosDir, "build", "test_output"));
  const summaryPath = path.join(outputDir, "coverage-summary.json");
  assert.equal(fs.statSync(summaryPath).mode & 0o777, 0o600);
  assert.deepEqual(JSON.parse(fs.readFileSync(summaryPath, "utf8")), {
    schema_version: 1,
    coverage_percent: 85.0,
    minimum_percent: 80.0,
    unit_xcresult: path.join(outputDir, "Parentodo-unit.xcresult"),
    integration_xcresult: path.join(outputDir, "Parentodo-integration.xcresult"),
    status: "passed",
  });
  assert.equal(
    fs.existsSync(path.join(fixture.iosDir, ".derivedData", "Build", "Products", "Debug-iphonesimulator", "Parentodo.app", "PlugIns", "Injected.xctest")),
    false,
  );
  for (const call of xcodebuildCalls(fixture)) {
    assert.ok(call.includes(`-derivedDataPath ${fs.realpathSync(path.join(fixture.iosDir, ".derivedData"))}`));
  }
});

test("local-build leaves no coverage summary for missing, nonfinite, or below-threshold coverage", (t) => {
  for (const [name, environment] of [
    ["missing", { SKIP_XCRESULT_LABEL: "integration" }],
    ["nonfinite", { FAKE_COVERAGE_MODE: "nonfinite" }],
    ["below", { FAKE_COVERAGE_MODE: "below" }],
  ]) {
    const fixture = makeFixture(t);
    const result = runLocalBuild(fixture, { args: [], environment });
    assert.notEqual(result.status, 0, `${name}: ${result.stderr}`);
    assert.equal(
      fs.existsSync(path.join(fixture.iosDir, "build", "test_output", "coverage-summary.json")),
      false,
      name,
    );
  }
});

test("the UI pass runs on its own scheme at a non-zero emulator offset", (t) => {
  const fixture = makeFixture(t);
  const result = runLocalBuild(fixture, { args: ["--skip-preflight"], environment: { EMU_PORT_OFFSET: "80" } });
  assert.equal(result.status, 0, result.stdout + result.stderr);
  const calls = xcodebuildCalls(fixture);
  assert.equal(calls.length, 4);
  assert.match(calls[2], /-scheme ParentodoUITests/);
  assert.doesNotMatch(calls[2], /-testPlan Parentodo/);
  assert.match(calls[2], /PARENTODO_EMULATOR_PORT_OFFSET=80/);
  assert.match(calls[0], /-scheme Parentodo -testPlan Parentodo/);
  assert.match(calls[1], /-scheme Parentodo -testPlan Parentodo/);
});

function runEmulatorLib(t, { mode = "reuse", runningOffset = 0, desiredOffset = 0, environment = {} } = {}) {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), "parentodo-emulator-reuse-"));
  t.after(() => fs.rmSync(root, { recursive: true, force: true }));
  const repo = path.join(root, "repo");
  const binDir = path.join(root, "bin");
  fs.mkdirSync(repo);
  fs.mkdirSync(binDir);
  writeExecutable(path.join(binDir, "lsof"), "#!/bin/bash\nexit 1\n");
  const harness = path.join(root, "harness.sh");
  fs.writeFileSync(harness, `#!/bin/bash
set -euo pipefail
LIB="$1"; REPO="$2"; MODE="$3"; RUNNING_OFFSET="$4"; DESIRED_OFFSET="$5"
LOG_PREFIX="[emu-test]"
# shellcheck disable=SC1090
source "$LIB"
REPO="$(cd "$REPO" && pwd -P)"
_emu_init_scope "$REPO"
if [ "$MODE" = "init" ]; then
  printf 'OFFSET=%s\\n' "$EMU_PORT_OFFSET"
  exit 0
fi
EMU_PORT_OFFSET="$DESIRED_OFFSET"
_emu_apply_ports
mkdir -p "$EMU_STATE_DIR"
emulators_running() { return 0; }
emulator_pid_is_owned() { return 0; }
_emu_config_identity() { printf 'test-config'; }
acquire_emulator_lock() { return 0; }
release_emulator_lock() { :; }
printf '%s\\n' "$$" > "$EMU_PID_FILE"
printf '%s\\n' "$RUNNING_OFFSET" > "$EMU_STATE_DIR/offset"
printf '%s\\n' "$REPO" > "$EMU_REPO_FILE"
_emu_config_identity > "$EMU_CONFIG_FILE"
start_or_reuse_emulators "$REPO"
`, { mode: 0o755 });
  const env = { ...process.env, PATH: `${binDir}${path.delimiter}${process.env.PATH}`, ...environment };
  delete env.PARENTODO_EMULATOR_PORT_OFFSET;
  Object.assign(env, environment);
  return spawnSync(
    "bash",
    [harness, path.join(__dirname, "emulator-lib.sh"), repo, mode, String(runningOffset), String(desiredOffset)],
    { encoding: "utf8", env },
  );
}

test("emulator reuse accepts a running suite at the run's port offset", (t) => {
  const result = runEmulatorLib(t, { runningOffset: 10, desiredOffset: 10 });
  assert.equal(result.status, 0, result.stdout + result.stderr);
  assert.match(result.stdout, /reusing verified suite/);
});

test("emulator reuse refuses a running suite at a lower port offset", (t) => {
  const result = runEmulatorLib(t, { runningOffset: 0, desiredOffset: 10 });
  assert.notEqual(result.status, 0, result.stdout + result.stderr);
  assert.match(result.stdout, /Refusing to reuse/);
  assert.doesNotMatch(result.stdout, /reusing verified suite/);
});

test("emulator reuse refuses a running suite at a higher port offset", (t) => {
  const result = runEmulatorLib(t, { runningOffset: 10, desiredOffset: 0 });
  assert.notEqual(result.status, 0, result.stdout + result.stderr);
  assert.match(result.stdout, /Refusing to reuse/);
  assert.doesNotMatch(result.stdout, /reusing verified suite/);
});

test("the build slot's port offset is the emulator offset for the run", (t) => {
  const result = runEmulatorLib(t, {
    mode: "init",
    environment: { PARENTODO_EMULATOR_PORT_OFFSET: "10" },
  });
  assert.equal(result.status, 0, result.stdout + result.stderr);
  assert.match(result.stdout, /OFFSET=10/);
});

test("the UI pass keeps its own scheme and the default ports at offset zero", (t) => {
  const fixture = makeFixture(t);
  const result = runLocalBuild(fixture, { args: ["--skip-preflight"] });
  assert.equal(result.status, 0, result.stdout + result.stderr);
  const calls = xcodebuildCalls(fixture);
  assert.equal(calls.length, 4);
  assert.match(calls[2], /-scheme ParentodoUITests/);
  assert.match(calls[2], /PARENTODO_EMULATOR_PORT_OFFSET=0/);
  assert.match(calls[0], /-scheme Parentodo -testPlan Parentodo/);
});

for (const device of [false, true]) {
  test(`invalid Siri artifact blocks ${device ? "device" : "simulator"} installation`, (t) => {
    const fixture = makeFixture(t);
    fs.writeFileSync(path.join(fixture.iosDir, ".env"), "DEVELOPMENT_TEAM=TESTTEAM\n");
    const result = runLocalBuild(fixture, {
      args: ["--skip-preflight", "--skip-tests", ...(device ? ["--device"] : [])],
      environment: { ARTIFACT_GATE_STUB_RC: "1" },
    });
    assert.notEqual(result.status, 0);
    assert.match(result.stdout + result.stderr, /artifact rejected/);
    const commands = fs.existsSync(fixture.xcrunLog) ? fs.readFileSync(fixture.xcrunLog, "utf8") : "";
    assert.doesNotMatch(commands, /(?:simctl|devicectl).*install/);
  });
}

