const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { execFileSync, spawn } = require("node:child_process");
const crypto = require("node:crypto");
const { once } = require("node:events");
const nodeTest = require("node:test");
const { parallelCases } = require("./lib/parallel-cases");

const sourcePath = path.join(__dirname, "local-build.sh");
const testPassesPath = path.join(__dirname, "lib", "test-passes.sh");
const source = fs.readFileSync(sourcePath, "utf8");
const testPasses = fs.existsSync(testPassesPath) ? fs.readFileSync(testPassesPath, "utf8") : "";
const fullSource = [source, testPasses, ...["test-pass.sh", "coverage-gate.sh", "replay-pass.sh", "background-jobs.sh"]
  .map((name) => fs.readFileSync(path.join(__dirname, "lib", name), "utf8"))].join("\n");

// macOS checks a new executable file the first time it runs: about 35 ms on the M4 and more on an Intel Mac.
// Every fixture ran about 8 fresh stubs, so that check took most of each run. A fixture now hard-links each
// stub to one read-only file per content, and the check runs once per stub for the whole file. Read-only
// makes a write through a link throw instead of changing the stub for every later fixture.
const stubStore = fs.mkdtempSync(path.join(os.tmpdir(), "parentodo-local-build-stubs-"));
nodeTest.after(() => fs.rmSync(stubStore, { recursive: true, force: true }));

// Each case runs the real local-build.sh, often several times: 125 runs of 0.4 s (M4) to 0.9 s (opti) took
// 51 s and 111 s one after another, near the 120 s preflight limit per file. Every case has its own fixture,
// TMPDIR, logs and lock folder, so the cases run 4 at a time inside one describe at the end of this file.
const { test, run: runCases } = parallelCases(nodeTest, "local-build.sh", 4);

function writeExecutable(filePath, contents) {
  const shared = path.join(stubStore, crypto.createHash("sha256").update(contents).digest("hex"));
  if (!fs.existsSync(shared)) fs.writeFileSync(shared, contents, { mode: 0o555 });
  fs.rmSync(filePath, { force: true });
  fs.linkSync(shared, filePath);
}

function makeFixture(t, { preflightContents, withPlist = true, withAudit = true } = {}) {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), "parentodo-local-build-"));
  t.after(() => fs.rmSync(root, { recursive: true, force: true }));

  const scriptsDir = path.join(root, "scripts");
  const buildDir = path.join(scriptsDir, "build");
  const devDir = path.join(scriptsDir, "dev");
  const verifyDir = path.join(scriptsDir, "verify");
  const toolsDir = path.join(scriptsDir, "tools");
  const iosDir = path.join(root, "parentodo-ios");
  const binDir = path.join(root, "bin");
  fs.mkdirSync(path.join(iosDir, "ParentodoTests", "Integration"), { recursive: true });
  fs.mkdirSync(path.join(iosDir, "Parentodo", "Resources"), { recursive: true });
  if (withPlist) {
    fs.writeFileSync(path.join(iosDir, "Parentodo", "Resources", "GoogleService-Info.plist"), "{}\n");
  }
  fs.mkdirSync(binDir, { recursive: true });
  fs.mkdirSync(path.join(root, "tmp"), { recursive: true });
  fs.mkdirSync(path.join(root, "functions"), { recursive: true });
  fs.writeFileSync(path.join(root, "functions", "package.json"), '{"scripts":{"test":"true"}}\n');
  fs.mkdirSync(buildDir, { recursive: true });
  fs.mkdirSync(devDir, { recursive: true });
  fs.mkdirSync(verifyDir, { recursive: true });
  fs.mkdirSync(toolsDir, { recursive: true });
  fs.copyFileSync(sourcePath, path.join(buildDir, "local-build.sh"));
  writeExecutable(path.join(buildDir, "sim-guard.sh"),
    '#!/bin/bash\nexit "${SIM_PREPARE_STUB_RC:-0}"\n');
  writeExecutable(path.join(buildDir, "ui-test-simulator.js"), [
    "#!/usr/bin/env node",
    'const fs = require("node:fs");',
    'const [mode, arg] = process.argv.slice(2);',
    'const id = "00000000-0000-0000-0000-000000000001";',
    'if (mode === "select" && process.env.SELECT_ARG_LOG) fs.appendFileSync(process.env.SELECT_ARG_LOG, `select ${arg || "-"}\\n`);',
    'if (process.env.SIM_SELECT_STUB_RC === "1" || (arg && arg !== id)) process.exit(2);',
    'if (mode === "viewer" && process.env.UI_GATE_LOG) fs.appendFileSync(process.env.UI_GATE_LOG, `viewer ${arg}\\n`);',
    'if (mode === "viewer" && process.env.VIEWER_STUB_RC) { console.error("[ui-tests] no visible viewer for iPhone Duo"); process.exit(Number(process.env.VIEWER_STUB_RC)); }',
    'if (mode === "prepare" && process.env.UI_GATE_LOG) fs.appendFileSync(process.env.UI_GATE_LOG, `prepare ${arg}\\n`);',
    'if (mode === "prepare" && process.env.PREPARE_STUB_RC) process.exit(Number(process.env.PREPARE_STUB_RC));',
    "console.log(id);",
    "",
  ].join("\n"));
  fs.copyFileSync(path.join(__dirname, "build-paths.sh"), path.join(buildDir, "build-paths.sh"));
  fs.copyFileSync(path.join(__dirname, "replay-suites.txt"), path.join(buildDir, "replay-suites.txt"));
  fs.writeFileSync(path.join(toolsDir, "validate-siri-artifact.js"),
    'if (process.env.ARTIFACT_GATE_STUB_RC === "1") { console.error("artifact rejected"); process.exit(1); }\n');
  if (fs.existsSync(testPassesPath)) {
    fs.cpSync(path.join(__dirname, "lib"), path.join(buildDir, "lib"), { recursive: true });
  }
  writeExecutable(
    path.join(buildDir, "xcodebuild-isolated.sh"),
    fs.readFileSync(path.join(__dirname, "xcodebuild-isolated.sh"), "utf8"),
  );
  fs.writeFileSync(
    path.join(devDir, "emulator-lib.sh"),
    [
      "start_or_reuse_emulators() { return 0; }",
      "cleanup_emulators() { return 0; }",
      "emulators_running() { return 0; }",
      'emulator_probe() { [ "${EMULATOR_PROBE_STUB_RC:-0}" = 0 ] || { echo "[emu] port 9109 PID 4242 (stranger)"; return 1; }; }',
      "",
    ].join("\n"),
  );
  writeExecutable(
    path.join(binDir, "npm"),
    "#!/bin/bash\nexit \"${PARENTODO_FUNCTIONS_TEST_STUB_RC:-0}\"\n",
  );
  writeExecutable(
    path.join(verifyDir, "run-rules-suite.sh"),
    "#!/bin/bash\nexit \"${PARENTODO_RULES_SUITE_STUB_RC:-0}\"\n",
  );
  writeExecutable(
    path.join(verifyDir, "preflight-doctor.sh"),
    preflightContents ?? "#!/bin/bash\nexit 0\n",
  );

  if (withAudit) {
    fs.mkdirSync(path.join(iosDir, "scripts"), { recursive: true });
    writeExecutable(
      path.join(iosDir, "scripts", "accessibility-audit.sh"),
      `#!/bin/bash
set -eu
counter="\${AUDIT_STUB_COUNTER:-}"
n=0
if [ -n "$counter" ] && [ -f "$counter" ]; then n=$(cat "$counter"); fi
n=$((n + 1))
if [ -n "$counter" ]; then printf '%s\\n' "$n" > "$counter"; fi
if [ -n "\${AUDIT_STUB_LOG:-}" ]; then printf '%s %s\\n' "$SRCROOT" "$*" >> "$AUDIT_STUB_LOG"; fi
case "\${AUDIT_STUB_MODE:-ok}" in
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
  didnotrun)
    echo "⚠️  [A11y Audit] audit did not run: AXe not installed. Install: brew install cameroncooke/axe/axe"
    exit 2
    ;;
  nointeractive)
    if [ "$n" -ge 2 ]; then
      echo "✅ [A11y Audit] 5/5 interactive elements have identifiers (100.0% coverage)"
      exit 0
    fi
    echo "⚠️  [A11y Audit] audit saw no interactive element: the tree has no Button, TextField, SecureTextField, Toggle, Slider, Picker or DatePicker. Check the simulator screen and app log, then retry."
    exit 6
    ;;
esac
echo "⚠️  [A11y Audit] audit did not render: no element has a non-zero frame. Check the simulator screen and app log, then retry."
exit 5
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
if [ "$1" = -version ]; then
  printf 'Xcode %s\\nBuild version 17A100\\n' "\${XCODE_STUB_VERSION:-26.1}"
  exit 0
fi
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
if [ "$mode" = test ] || [ "$mode" = test-without-building ]; then
  printf 'Executed %s tests, with 0 failures\\n' "\${XCODEBUILD_STUB_EXECUTED:-3}"
  case "\${SKIP_XCRESULT_LABEL:-}" in
    unit) if [[ "$result_bundle" == *Parentodo-unit.xcresult ]]; then exit 0; fi ;;
    integration) if [[ "$result_bundle" == *Parentodo-integration.xcresult ]]; then exit 0; fi ;;
  esac
  mkdir -p "$result_bundle"
  printf 'test-pass:%s\\n' "$result_bundle"
  [ -z "$derived_data" ] || mkdir -p "$derived_data/Build/Products/Debug-iphonesimulator/Parentodo.app/PlugIns/Injected.xctest"
elif [ "$mode" = build-for-testing ]; then
  [ "\${BUILD_FOR_TESTING_STUB_RC:-0}" = 0 ] || { echo "build-for-testing stub failed"; exit "$BUILD_FOR_TESTING_STUB_RC"; }
  printf 'build-for-testing\\n'
  mkdir -p "$derived_data/Build/Products/Debug-iphonesimulator/Parentodo.app/PlugIns/Injected.xctest"
  : > "$derived_data/Build/Products/Parentodo_Parentodo_iphonesimulator26.1-arm64.xctestrun"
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
    '#!/bin/bash\nfor arg in "$@"; do [ "$arg" = "%{http_code}" ] && printf 200; done\nexit 0\n',
  );
  writeExecutable(
    path.join(binDir, "open"),
    '#!/bin/bash\nexit "${FAIL_SIMULATOR_GUI:-0}"\n',
  );
  // The M4 is recognised by its LocalHostName; every case runs as another Mac unless it sets FAKE_LOCAL_HOSTNAME.
  writeExecutable(path.join(binDir, "scutil"), '#!/bin/bash\n[ "$*" = "--get LocalHostName" ] && echo "${FAKE_LOCAL_HOSTNAME:-Test-Mac}"\n');
  writeExecutable(
    path.join(binDir, "xcrun"),
    `#!/bin/bash
printf '%s\n' "$*" >> "$XCRUN_LOG"
if [ -n "\${FAKE_SIMCTL_JSON:-}" ] && [[ " $* " == *" --json "* ]]; then cat "$FAKE_SIMCTL_JSON"; exit 0; fi
if [ "\${1:-} \${2:-} \${3:-}" = "simctl list devices" ]; then
  printf '== Devices ==\\n-- %s --\\n    %s (00000000-0000-0000-0000-000000000001) (Booted)\\n' \\
    "\${SIM_RUNTIME_STUB:-iOS 26.1}" "\${SIM_MODEL_STUB:-iPhone Duo}"
  exit 0
fi
if [ "\${1:-}" = xctrace ]; then
  echo 'iPhone (3) (27.3) (00008140-001E6C6C1AEB001C)'
fi
if [ "\${1:-}" = xccov ]; then
  case "\${FAKE_COVERAGE_MODE:-passed}" in
    below) printf '%s\\n' '{"targets":[{"name":"Parentodo.app","files":[{"path":"/Sources/File.swift","coveredLines":79,"executableLines":100}]}]}' ;;
    nonfinite) printf '%s\\n' '{"targets":[{"name":"Parentodo.app","files":[{"path":"/Sources/File.swift","coveredLines":NaN,"executableLines":100}]}]}' ;;
    split|split-unmatched)
      # The unit and replay passes each cover a different one of the file's two functions; integration covers neither.
      a=0; b=0; total_a=50
      case "\${5:-}" in *Parentodo-unit.xcresult) a=40 ;; *Parentodo-replay.xcresult) b=40 ;; esac
      # split-unmatched: the functions no longer add up to the file, so the gate falls back to per-file MAX.
      [ "$FAKE_COVERAGE_MODE" = split ] || total_a=49
      printf '{"targets":[{"name":"Parentodo.app","files":[{"path":"/Sources/File.swift","coveredLines":%s,"executableLines":100,"functions":[{"name":"a()","lineNumber":1,"coveredLines":%s,"executableLines":%s},{"name":"b()","lineNumber":9,"coveredLines":%s,"executableLines":50}]}]}]}\\n' "$((a + b))" "$a" "$total_a" "$b" ;;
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
    localBuild: path.join(buildDir, "local-build.sh"),
    xcodebuildLog: path.join(root, "xcodebuild.log"),
    xcrunLog: path.join(root, "xcrun.log"),
    xcodegenLog: path.join(root, "xcodegen.log"),
    buildLog: path.join(root, "build.log"),
    uiGateLog: path.join(root, "ui-gate.log"),
    tmpDir: path.join(root, "tmp"),
  };
}

// Processes of this fixture that still run: every one has the fixture's root in its command line, as a shell running
// one of its scripts or one of its stubs.
function leftovers(fixture) {
  const ps = execFileSync("ps", ["-axo", "pid=,ppid=,pgid=,stat=,command="], { encoding: "utf8" });
  return ps.split("\n").filter((line) => line.includes(fixture.root)).join("\n");
}

// After local-build.sh exits, a process it left behind can hold its stdout or stderr open, so 'close' never comes and
// the case would hang until node:test's timeout. Fail instead, with what is left.
const CLOSE_AFTER_EXIT_MS = 10000;

function runLocalBuild(fixture, options = {}) {
  const environment = {
    ...process.env,
    PATH: `${fixture.binDir}${path.delimiter}${process.env.PATH}`,
    PARENTODO_BUILD_NO_SLOT: "1",
    PARENTODO_BUILD_LOG: fixture.buildLog,
    XCODEBUILD_LOG: fixture.xcodebuildLog,
    XCRUN_LOG: fixture.xcrunLog,
    XCODEGEN_LOG: fixture.xcodegenLog,
    // Fake passes finish instantly; 1 s timed them out on a loaded build Mac.
    TEST_TIMEOUT: "30",
    TMPDIR: fixture.tmpDir,
    PARENTODO_UI_TEST_WAIT_SECONDS: "10",
    DEVELOPMENT_TEAM: "TESTTEAM",
    PARENTODO_SIMULATOR_ID: "00000000-0000-0000-0000-000000000001",
    UI_GATE_LOG: fixture.uiGateLog,
    FAKE_LOCAL_HOSTNAME: "",
    FAKE_SIMCTL_JSON: "",
    // No second simulator unless a case names one, so the machine's ~/.config/buildslot-sims never leaks in.
    PARENTODO_REPLAY_SIMULATOR_IDS: "",
    ...options.environment,
  };
  // The felt scroll test is off by default; a developer's shell must not turn it on.
  if (!("PARENTODO_FELT_SCROLL" in (options.environment ?? {}))) delete environment.PARENTODO_FELT_SCROLL;
  if (options.callerPath === undefined) {
    delete environment.XCODEBUILD_DERIVED_DATA_PATH;
  } else {
    environment.XCODEBUILD_DERIVED_DATA_PATH = options.callerPath;
  }
  const child = spawn(
    "bash",
    [fixture.localBuild, ...(options.args ?? ["--skip-preflight", "--skip-tests"])],
    { cwd: fixture.root, env: environment, detached: Boolean(options.detached) },
  );
  options.onSpawn?.(child);
  child.stdin.end();
  let stdout = "";
  let stderr = "";
  child.stdout.setEncoding("utf8").on("data", (chunk) => { stdout += chunk; });
  child.stderr.setEncoding("utf8").on("data", (chunk) => { stderr += chunk; });
  return new Promise((resolve, reject) => {
    child.on("error", reject);
    child.on("exit", () => {
      const timer = setTimeout(() => reject(new Error(
        `local-build.sh exited, but its output was still open ${CLOSE_AFTER_EXIT_MS / 1000}s later. Its processes still running:\n${leftovers(fixture)}`)), CLOSE_AFTER_EXIT_MS);
      child.on("close", () => clearTimeout(timer));
    });
    child.on("close", (status, signal) => resolve({ status, signal, stdout, stderr }));
  });
}

function xcodebuildCalls(fixture) {
  if (!fs.existsSync(fixture.xcodebuildLog)) return [];
  return fs.readFileSync(fixture.xcodebuildLog, "utf8").trim().split("\n").filter(Boolean);
}

// Each test pass and background suite writes its own log next to PARENTODO_BUILD_LOG.
const passLog = (fixture, label) => fixture.buildLog.replace(/\.log$/, `-${label}.log`);

function xcodegenCalls(fixture) {
  if (!fs.existsSync(fixture.xcodegenLog)) return [];
  return fs.readFileSync(fixture.xcodegenLog, "utf8").trim().split("\n").filter(Boolean);
}

function stubBuildSlot(fixture) {
  const argvLog = path.join(fixture.root, "build-slot-argv.log");
  writeExecutable(
    path.join(fixture.root, "scripts", "build", "build-slot.sh"),
    '#!/bin/bash\nprintf "%s\\n" "$*" >> "$BUILD_SLOT_ARGV_LOG"\nexit 0\n',
  );
  return argvLog;
}

test("local-build re-execs into a kept build slot by default", async (t) => {
  const fixture = makeFixture(t);
  const argvLog = stubBuildSlot(fixture);
  const result = await runLocalBuild(fixture, {
    args: ["--skip-preflight", "--skip-tests"],
    environment: { PARENTODO_BUILD_NO_SLOT: "", BUILD_SLOT: "", BUILD_SLOT_ARGV_LOG: argvLog },
  });
  assert.equal(result.status, 0, result.stdout + result.stderr);
  assert.deepEqual(fs.readFileSync(argvLog, "utf8").trim().split("\n"), [
    `run --keep-derived-data -- ${fixture.localBuild} --skip-preflight --skip-tests`,
  ]);
  assert.deepEqual(xcodebuildCalls(fixture), []);
});

test("local-build does not re-exec when BUILD_SLOT is already set", async (t) => {
  const fixture = makeFixture(t);
  const argvLog = stubBuildSlot(fixture);
  const result = await runLocalBuild(fixture, {
    args: ["--skip-preflight", "--skip-tests"],
    environment: { PARENTODO_BUILD_NO_SLOT: "", BUILD_SLOT: "3", BUILD_SLOT_ARGV_LOG: argvLog },
  });
  assert.equal(result.status, 0, result.stdout + result.stderr);
  assert.equal(fs.existsSync(argvLog), false, "local-build re-executed build-slot.sh");
  assert.equal(xcodebuildCalls(fixture).length, 1);
});

test("local-build refuses to build when simulator preparation fails", async (t) => {
  const fixture = makeFixture(t);
  const result = await runLocalBuild(fixture, {
    environment: { SIM_PREPARE_STUB_RC: "1" },
  });
  assert.notEqual(result.status, 0);
  assert.deepEqual(xcodebuildCalls(fixture), []);
});

test("local-build refuses to generate a project before the Firebase plist exists", async (t) => {
  const fixture = makeFixture(t, { withPlist: false });
  const result = await runLocalBuild(fixture, { args: ["--skip-preflight"] });
  assert.notEqual(result.status, 0);
  assert.match(result.stdout + result.stderr, /missing .*GoogleService-Info\.plist/);
  assert.deepEqual(xcodegenCalls(fixture), []);
  assert.deepEqual(xcodebuildCalls(fixture), []);
});

test("local-build selects the iPhone 18 Pro and targets only that UDID", async (t) => {
  const fixture = makeFixture(t);
  const refused = await runLocalBuild(fixture, { environment: { SIM_SELECT_STUB_RC: "1" } });
  assert.notEqual(refused.status, 0);
  assert.deepEqual(xcodebuildCalls(fixture), []);
  const missing = await runLocalBuild(fixture, {
    args: ["--skip-preflight"],
    environment: { PARENTODO_SIMULATOR_ID: "" },
  });
  assert.equal(missing.status, 0, missing.stdout + missing.stderr);
  const id = "00000000-0000-0000-0000-000000000001";
  const calls = xcodebuildCalls(fixture);
  assert.equal(calls.length, 6, calls.join("\n"));
  for (const [pass, bundle] of [["unit", "unit"], ["replay", "replay"], ["integration", "integration"], ["ui", "ui"]]) {
    assert.match(fs.readFileSync(passLog(fixture, pass), "utf8"), new RegExp(`test-pass:.*Parentodo-${bundle}\\.xcresult`));
  }
  assert.match(fs.readFileSync(fixture.buildLog, "utf8"), /final-app-build/);
  assert.deepEqual(fs.readFileSync(fixture.uiGateLog, "utf8").trim().split("\n"), [
    `viewer ${id}`,
    `prepare ${id}`,
  ], "the early probe reads the viewer and the UI pass still re-gates the prepared device");
  assert.ok(calls.every((call) => call.includes(`platform=iOS Simulator,id=${id}`)));
  assert.match(calls[0], /^build-for-testing /);
  assert.ok(calls[1].includes("-parallel-testing-enabled NO"));
  assert.ok(calls[2].includes("-parallel-testing-enabled NO"));
  const commands = fs.readFileSync(fixture.xcrunLog, "utf8");
  assert.match(commands, new RegExp(`simctl keychain ${id} reset`));
  assert.doesNotMatch(commands, /simctl (?:keychain|install|launch) booted/);
});

test("all simulator test passes use ad-hoc signing without a developer team or env file", async (t) => {
  const fixture = makeFixture(t);
  const result = await runLocalBuild(fixture, {
    args: ["--skip-preflight"],
    environment: { DEVELOPMENT_TEAM: "", PARENTODO_SKIP_KEYCHAIN_RESET: "1" },
  });
  assert.equal(result.status, 0, result.stdout + result.stderr);
  const calls = xcodebuildCalls(fixture);
  assert.equal(calls.length, 6);
  for (const call of calls) {
    // test-without-building takes no build settings: it runs the products build-for-testing signed.
    if (!call.startsWith("test-without-building ")) assert.match(call, /CODE_SIGN_IDENTITY=-/);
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

test("local-build keeps the fast path when the first accessibility scan finds elements", async (t) => {
  const fixture = makeFixture(t, { withAudit: true });
  const stub = auditStubPaths(fixture);
  const result = await runLocalBuild(fixture, {
    environment: { AUDIT_STUB_COUNTER: stub.counter, AUDIT_STUB_LOG: stub.log, AUDIT_STUB_MODE: "ok" },
  });
  assert.equal(result.status, 0, result.stdout + result.stderr);
  assert.equal(auditInvocations(fixture), 1);
  const commands = fs.readFileSync(fixture.xcrunLog, "utf8");
  assert.equal((commands.match(/simctl launch /g) ?? []).length, 1);
  assert.doesNotMatch(commands, /simctl terminate/);
});

test("local-build rescans after an empty accessibility tree and passes once the app renders", async (t) => {
  const fixture = makeFixture(t, { withAudit: true });
  const stub = auditStubPaths(fixture);
  const result = await runLocalBuild(fixture, {
    environment: { AUDIT_STUB_COUNTER: stub.counter, AUDIT_STUB_LOG: stub.log, AUDIT_STUB_MODE: "recover" },
  });
  assert.equal(result.status, 0, result.stdout + result.stderr);
  assert.equal(auditInvocations(fixture), 2);
  assert.match(result.stdout, /interactive elements have identifiers/);
  const commands = fs.readFileSync(fixture.xcrunLog, "utf8");
  assert.match(commands, /simctl terminate 00000000-0000-0000-0000-000000000001 com\.2pac\.parentodo\.dev/);
  assert.equal((commands.match(/simctl launch /g) ?? []).length, 2);
});

test("local-build rescans when the first scan finds no interactive element", async (t) => {
  const fixture = makeFixture(t, { withAudit: true });
  const stub = auditStubPaths(fixture);
  const result = await runLocalBuild(fixture, {
    environment: { AUDIT_STUB_COUNTER: stub.counter, AUDIT_STUB_LOG: stub.log, AUDIT_STUB_MODE: "nointeractive" },
  });
  assert.equal(result.status, 0, result.stdout + result.stderr);
  assert.equal(auditInvocations(fixture), 2);
  assert.match(result.stdout, /interactive elements have identifiers/);
  const commands = fs.readFileSync(fixture.xcrunLog, "utf8");
  assert.equal((commands.match(/simctl launch /g) ?? []).length, 2);
});

test("local-build fails the gate when the accessibility audit tool is unavailable", async (t) => {
  const fixture = makeFixture(t, { withAudit: true });
  const stub = auditStubPaths(fixture);
  const result = await runLocalBuild(fixture, {
    environment: { AUDIT_STUB_COUNTER: stub.counter, AUDIT_STUB_LOG: stub.log, AUDIT_STUB_MODE: "unavailable" },
  });
  assert.notEqual(result.status, 0);
  assert.match(result.stdout + result.stderr, /audit unavailable: axe describe-ui failed/);
  assert.match(result.stdout + result.stderr, /accessibility audit did not run/);
  assert.doesNotMatch(result.stdout, /waiting for the first frame and relaunching/);
  assert.equal(auditInvocations(fixture), 1);
  const commands = fs.readFileSync(fixture.xcrunLog, "utf8");
  assert.equal((commands.match(/simctl launch /g) ?? []).length, 1);
});

test("local-build fails the gate when the audit skips instead of inspecting", async (t) => {
  const fixture = makeFixture(t, { withAudit: true });
  const stub = auditStubPaths(fixture);
  const env = { AUDIT_STUB_COUNTER: stub.counter, AUDIT_STUB_LOG: stub.log, AUDIT_STUB_MODE: "didnotrun" };
  const result = await runLocalBuild(fixture, { environment: env });
  assert.notEqual(result.status, 0);
  assert.match(result.stdout + result.stderr, /audit did not run: AXe not installed/);
  assert.match(result.stdout + result.stderr, /accessibility audit did not run \(exit 2\)/);
  assert.doesNotMatch(result.stdout, /waiting for the first frame and relaunching/);
  assert.equal(auditInvocations(fixture), 1);
  const commands = fs.readFileSync(fixture.xcrunLog, "utf8");
  assert.equal((commands.match(/simctl launch /g) ?? []).length, 1);
  assert.doesNotMatch(commands, /simctl terminate/);
});

test("local-build fails the gate when the accessibility audit script is missing or not executable", async (t) => {
  for (const mode of ["missing", "not-executable"]) {
    const fixture = makeFixture(t, { withAudit: true });
    const audit = path.join(fixture.iosDir, "scripts", "accessibility-audit.sh");
    if (mode === "missing") fs.rmSync(audit);
    else {
      const body = fs.readFileSync(audit);
      fs.rmSync(audit);
      fs.writeFileSync(audit, body, { mode: 0o644 });
    }
    const result = await runLocalBuild(fixture);
    assert.notEqual(result.status, 0, `${mode}: ${result.stdout}`);
    assert.match(result.stdout + result.stderr, /accessibility audit did not run/);
    assert.match(result.stdout + result.stderr, /missing or not executable/);
  }
});

test("local-build fails the gate when the accessibility tree is still empty after relaunch", async (t) => {
  const fixture = makeFixture(t, { withAudit: true });
  const stub = auditStubPaths(fixture);
  const result = await runLocalBuild(fixture, {
    environment: { AUDIT_STUB_COUNTER: stub.counter, AUDIT_STUB_LOG: stub.log, AUDIT_STUB_MODE: "empty" },
  });
  assert.notEqual(result.status, 0);
  assert.match(result.stdout + result.stderr, /found no rendered interactive element in both scans/);
  assert.match(result.stdout + result.stderr, /the app did not draw its UI/);
  assert.equal(auditInvocations(fixture), 2);
  const commands = fs.readFileSync(fixture.xcrunLog, "utf8");
  assert.equal((commands.match(/simctl launch /g) ?? []).length, 2);
});

test("missing Simulator GUI does not bypass required simctl install and launch", async (t) => {
  const fixture = makeFixture(t);
  const result = await runLocalBuild(fixture, { environment: { FAIL_SIMULATOR_GUI: "1" } });
  assert.equal(result.status, 0, result.stdout + result.stderr);
  assert.match(result.stdout, /Simulator GUI is unavailable/);
  const commands = fs.readFileSync(fixture.xcrunLog, "utf8");
  assert.match(commands, /simctl install 00000000-0000-0000-0000-000000000001/);
  assert.match(commands, /simctl launch 00000000-0000-0000-0000-000000000001 com.2pac.parentodo.dev/);
});

test("local-build captures and validates canonical DerivedData precedence", async () => {
  assert.match(source, /CALLER_DERIVED_DATA_PATH="\$\{XCODEBUILD_DERIVED_DATA_PATH:-\}"/);
  assert.match(source, /PREFLIGHT_DD_HANDOFF="\/tmp\/parentodo-preflight-dd-path\.\$\$"/);
  assert.match(source, /if \[ -n "\$CALLER_DERIVED_DATA_PATH" \]/);
  assert.match(source, /elif \[ -n "\$PREFLIGHT_DD_PATH" \]/);
  assert.match(source, /candidate="\$\("\$SCRIPT_DIR\/xcodebuild-isolated\.sh" --print-derived-data-path\)"/);
  assert.match(source, /DerivedData path must be absolute/);
  assert.match(source, /DerivedData path must not be a symlink/);
  assert.match(source, /could not create \$source DerivedData path/);
});

test("local-build passes the canonical path to every xcodebuild command", async (t) => {
  const fixture = makeFixture(t);
  const result = await runLocalBuild(fixture, { args: ["--skip-preflight"] });
  assert.equal(result.status, 0, result.stdout + result.stderr);
  const derived = fs.realpathSync(path.join(fixture.iosDir, ".derivedData"));
  const calls = xcodebuildCalls(fixture);
  assert.deepEqual(calls.map((call) => call.split(" ")[0]),
    ["build-for-testing", "test-without-building", "test-without-building", "test-without-building", "test", "build"]);
  for (const call of calls) {
    if (call.startsWith("test-without-building ")) {
      assert.ok(call.includes(`-xctestrun ${derived}/Build/Products/Parentodo_Parentodo_`), call);
      // Each pass has its own DerivedData for logs and profile data; without one xcodebuild writes to the root disk.
      const label = call.match(/-resultBundlePath \S*Parentodo-([\w-]+)\.xcresult/)[1];
      assert.equal((call.match(/-derivedDataPath /g) ?? []).length, 1, call);
      assert.ok(call.includes(`-derivedDataPath ${derived}/TestRuns/${label} `), call);
    } else {
      assert.ok(call.includes(`-derivedDataPath ${derived}`), call);
    }
  }
});

test("local-build refuses the UI pass while another UI run owns the device", async (t) => {
  const fixture = makeFixture(t);
  const udid = "00000000-0000-0000-0000-000000000001";
  const lock = path.join(fixture.tmpDir, `parentodo-ui-test-${udid}`);
  const fifo = path.join(fixture.root, "hold.fifo");
  execFileSync("mkfifo", [fifo]);
  const lib = path.join(fixture.root, "scripts", "build", "lib", "ui-test-lock.sh");
  const holder = spawn("bash", ["-c",
    `source '${lib}'; ui_test_lock_acquire '${udid}' holder; echo READY; read -r _ < '${fifo}'; ui_test_lock_release '${udid}'`,
  ], { env: { ...process.env, TMPDIR: fixture.tmpDir }, stdio: ["ignore", "pipe", "pipe"] });
  t.after(() => holder.kill("SIGKILL"));
  let stderr = "";
  holder.stderr.on("data", (chunk) => { stderr += chunk; });
  const ready = new Promise((resolve, reject) => {
    let stdout = "";
    holder.stdout.on("data", (chunk) => { stdout += chunk; if (stdout.includes("READY\n")) resolve(); });
    holder.on("exit", (code) => reject(new Error(`holder exited ${code} before READY: ${stderr}`)));
  });
  await ready;

  const denied = await runLocalBuild(fixture, { args: ["--skip-preflight"] });
  assert.notEqual(denied.status, 0);
  const before = xcodebuildCalls(fixture);
  assert.ok(before.length >= 2, "the unit and integration passes must still run");
  assert.ok(before.every((call) => !call.includes("-scheme ParentodoUITests")), "the UI pass started while the device was locked");
  assert.ok(fs.existsSync(lock), "the foreign lock was removed");

  fs.writeFileSync(fifo, "go\n");
  await once(holder, "exit");

  const allowed = await runLocalBuild(fixture, { args: ["--skip-preflight"] });
  assert.equal(allowed.status, 0, allowed.stdout + allowed.stderr);
  assert.ok(xcodebuildCalls(fixture).some((call) => call.includes("-scheme ParentodoUITests")), "the UI pass never ran after release");
  assert.equal(fs.existsSync(lock), false, "the UI pass did not release the lock");
});

test("local-build regenerates the Xcode project only when its signature changes", async (t) => {
  const fixture = makeFixture(t);
  fs.writeFileSync(path.join(fixture.iosDir, "project.yml"), "name: Parentodo\n");
  fs.mkdirSync(path.join(fixture.iosDir, "Parentodo", "Sources"), { recursive: true });
  fs.writeFileSync(path.join(fixture.iosDir, "Parentodo", "Sources", "App.swift"), "struct App {}\n");
  const args = ["--skip-preflight", "--skip-tests"];

  let result = await runLocalBuild(fixture, { args });
  assert.equal(result.status, 0, result.stdout + result.stderr);
  assert.equal(xcodegenCalls(fixture).length, 1, "first run must generate");

  result = await runLocalBuild(fixture, { args });
  assert.equal(result.status, 0, result.stdout + result.stderr);
  assert.equal(xcodegenCalls(fixture).length, 1, "an unchanged project must skip xcodegen");
  assert.match(result.stdout, /skipping xcodegen/);

  fs.writeFileSync(path.join(fixture.iosDir, "Parentodo", "Sources", "Added.swift"), "struct Added {}\n");
  result = await runLocalBuild(fixture, { args });
  assert.equal(result.status, 0, result.stdout + result.stderr);
  assert.equal(xcodegenCalls(fixture).length, 2, "an added source file must regenerate");

  fs.writeFileSync(path.join(fixture.iosDir, "project.yml"), "name: Parentodo\n# edited\n");
  result = await runLocalBuild(fixture, { args });
  assert.equal(result.status, 0, result.stdout + result.stderr);
  assert.equal(xcodegenCalls(fixture).length, 3, "an edited project.yml must regenerate");

  fs.rmSync(path.join(fixture.iosDir, "Parentodo", "Sources", "Added.swift"));
  result = await runLocalBuild(fixture, { args });
  assert.equal(result.status, 0, result.stdout + result.stderr);
  assert.equal(xcodegenCalls(fixture).length, 4, "a removed source file must regenerate");
});

test("local-build has no global DerivedData lookup and uses only canonical cleanup and app paths", async () => {
  assert.doesNotMatch(fullSource, /Library\/Developer\/Xcode\/DerivedData\/Parentodo-/);
  assert.match(fullSource, /find "\$DERIVED_DATA_PATH\/Build\/Products"/);
  assert.match(fullSource, /APP_PATH="\$DERIVED_DATA_PATH\/Build\/Products\/Debug-iphoneos\/Parentodo\.app"/);
  assert.match(fullSource, /APP_PATH="\$DERIVED_DATA_PATH\/Build\/Products\/Debug-iphonesimulator\/Parentodo\.app"/);
});

test("caller, current handoff, and default DerivedData paths take precedence in order", async (t) => {
  const callerFixture = makeFixture(t);
  const callerPath = path.join(callerFixture.root, "caller-dd");
  let result = await runLocalBuild(callerFixture, { callerPath });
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
  result = await runLocalBuild(handoffFixture, {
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
  result = await runLocalBuild(defaultFixture);
  assert.equal(result.status, 0, result.stderr);
  const defaultPath = fs.realpathSync(path.join(defaultFixture.iosDir, ".derivedData"));
  assert.ok(xcodebuildCalls(defaultFixture)[0].includes(`-derivedDataPath ${defaultPath}`));
});

test("local-build rejects relative, symlink, uncreatable, and invalid handoff paths", async (t) => {
  const fixture = makeFixture(t);
  let result = await runLocalBuild(fixture, { callerPath: "relative-derived-data" });
  assert.notEqual(result.status, 0);
  assert.match(result.stdout, /must be absolute/);

  const symlinkTarget = path.join(fixture.root, "symlink-target");
  const symlinkPath = path.join(fixture.root, "symlink-dd");
  fs.mkdirSync(symlinkTarget);
  fs.symlinkSync(symlinkTarget, symlinkPath);
  result = await runLocalBuild(fixture, { callerPath: symlinkPath });
  assert.notEqual(result.status, 0);
  assert.match(result.stdout, /must not be a symlink/);

  const filePath = path.join(fixture.root, "not-a-directory");
  fs.writeFileSync(filePath, "not a directory");
  result = await runLocalBuild(fixture, { callerPath: path.join(filePath, "child") });
  assert.notEqual(result.status, 0);
  assert.match(result.stdout, /could not create/);

  const handoffFixture = makeFixture(t, {
    preflightContents: "#!/bin/bash\nprintf '%s\\n' relative-derived-data > \"$PREFLIGHT_DD_HANDOFF_PATH\"\n",
  });
  result = await runLocalBuild(handoffFixture, { args: ["--skip-tests"] });
  assert.notEqual(result.status, 0);
  assert.match(result.stdout, /preflight handoff DerivedData path must be absolute/);
});

test("local-build writes an exact mode-0600 coverage summary only after a passing threshold", async (t) => {
  const fixture = makeFixture(t);
  const result = await runLocalBuild(fixture, { args: [] });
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
    assert.ok(call.includes(fs.realpathSync(path.join(fixture.iosDir, ".derivedData"))), call);
  }
});

test("local-build fails a pass that executed zero tests", async (t) => {
  const fixture = makeFixture(t);
  const result = await runLocalBuild(fixture, {
    args: ["--skip-preflight"],
    environment: { XCODEBUILD_STUB_EXECUTED: "0" },
  });
  assert.notEqual(result.status, 0);
  const output = result.stdout + result.stderr;
  assert.match(output, /unit tests executed 0 tests/);
  assert.ok(output.includes(passLog(fixture, "unit")), "the failure must name the unit pass's own log");
  assert.deepEqual(xcodebuildCalls(fixture).map((call) => call.split(" ")[0]), ["build-for-testing", "test-without-building"]);
});

test("local-build leaves no coverage summary for missing, nonfinite, or below-threshold coverage", async (t) => {
  for (const [name, environment] of [
    ["missing", { SKIP_XCRESULT_LABEL: "integration" }],
    ["nonfinite", { FAKE_COVERAGE_MODE: "nonfinite" }],
    ["below", { FAKE_COVERAGE_MODE: "below" }],
  ]) {
    const fixture = makeFixture(t);
    const result = await runLocalBuild(fixture, { args: [], environment });
    assert.notEqual(result.status, 0, `${name}: ${result.stderr}`);
    assert.equal(
      fs.existsSync(path.join(fixture.iosDir, "build", "test_output", "coverage-summary.json")),
      false,
      name,
    );
  }
});

function gateLog(fixture) {
  return fs.existsSync(fixture.uiGateLog) ? fs.readFileSync(fixture.uiGateLog, "utf8").trim().split("\n").filter(Boolean) : [];
}

function preflightLogging(fixture) {
  return `#!/bin/bash\necho ran >> '${path.join(fixture, "preflight.log")}'\n[ -n "\${PREFLIGHT_DD_HANDOFF_PATH:-}" ] && : > "$PREFLIGHT_DD_HANDOFF_PATH"\nexit 0\n`;
}

const xcresultPasses = (fixture) => xcodebuildCalls(fixture).flatMap((call) => [...call.matchAll(/-resultBundlePath \S*Parentodo-([\w-]+)\.xcresult/g)].map((m) => m[1]));

test("--phase rejects an unknown name before taking a build slot", async (t) => {
  const fixture = makeFixture(t);
  const argvLog = stubBuildSlot(fixture);
  const result = await runLocalBuild(fixture, {
    args: ["--phase", "ui,bogus"],
    environment: { PARENTODO_BUILD_NO_SLOT: "", BUILD_SLOT: "", BUILD_SLOT_ARGV_LOG: argvLog },
  });
  assert.equal(result.status, 1, result.stdout + result.stderr);
  assert.match(result.stderr, /unknown phase 'bogus'.*rules,functions,unit,integration,ui,app/);
  assert.equal(fs.existsSync(argvLog), false, "a build slot was taken for a bad --phase");
});

test("--phase and --skip-tests together are refused", async (t) => {
  const fixture = makeFixture(t);
  const result = await runLocalBuild(fixture, { args: ["--skip-preflight", "--skip-tests", "--phase", "ui"] });
  assert.equal(result.status, 1);
  assert.match(result.stderr, /--phase app/);
  assert.deepEqual(xcodebuildCalls(fixture), []);
});

test("--phase ui runs only the UI pass and says the coverage gate was skipped", async (t) => {
  const fixture = makeFixture(t);
  const result = await runLocalBuild(fixture, {
    args: ["--skip-preflight", "--phase", "ui"],
    environment: { PARENTODO_RULES_SUITE_STUB_RC: "1", PARENTODO_FUNCTIONS_TEST_STUB_RC: "1" },
  });
  assert.equal(result.status, 0, result.stdout + result.stderr);
  const calls = xcodebuildCalls(fixture);
  assert.equal(calls.length, 1, calls.join("\n"));
  assert.match(calls[0], /-scheme ParentodoUITests/);
  assert.match(result.stdout, /Coverage gate skipped: --phase did not select both unit and integration/);
  assert.match(fs.readFileSync(fixture.xcrunLog, "utf8"), /simctl keychain .* reset/);
});

test("--phase unit,integration runs both coverage passes and the gate, and no UI pass or app build", async (t) => {
  const fixture = makeFixture(t);
  const result = await runLocalBuild(fixture, { args: ["--skip-preflight", "--phase", "unit,integration"], environment: { VIEWER_STUB_RC: "2" } });
  assert.equal(result.status, 0, result.stdout + result.stderr);
  assert.deepEqual(xcresultPasses(fixture), ["unit", "integration", "replay"]);
  assert.match(result.stdout, /Coverage check passed/);
  assert.doesNotMatch(fs.readFileSync(fixture.buildLog, "utf8"), /final-app-build/);
  assert.deepEqual(gateLog(fixture), [], "the viewer was probed although UI was not in scope");
});

test("--phase rules,functions touches no simulator and no xcodebuild", async (t) => {
  const fixture = makeFixture(t);
  const result = await runLocalBuild(fixture, { args: ["--skip-preflight", "--phase", "rules,functions"] });
  assert.equal(result.status, 0, result.stdout + result.stderr);
  assert.deepEqual(xcodebuildCalls(fixture), []);
  assert.deepEqual(xcodegenCalls(fixture), []);
  assert.deepEqual(gateLog(fixture), []);
});

test("--phase app builds and launches like --skip-tests", async (t) => {
  const fixture = makeFixture(t);
  const result = await runLocalBuild(fixture, {
    args: ["--skip-preflight", "--phase", "app"],
    environment: { PARENTODO_RULES_SUITE_STUB_RC: "1" },
  });
  assert.equal(result.status, 0, result.stdout + result.stderr);
  assert.equal(xcodebuildCalls(fixture).length, 1);
  assert.match(fs.readFileSync(fixture.buildLog, "utf8"), /final-app-build/);
});

// The speed of the refusal is proven by what did not run (preflight, every suite, xcodebuild), not by a wall clock: a
// 2 s bound failed at 2193 ms with load average ~100 although nothing slow ran.
test("a hidden UI viewer refuses before preflight and every suite, and never runs prepare", async (t) => {
  const fixture = makeFixture(t);
  writeExecutable(path.join(fixture.root, "scripts", "verify", "preflight-doctor.sh"), preflightLogging(fixture.root));
  const id = "00000000-0000-0000-0000-000000000001";
  const result = await runLocalBuild(fixture, { args: [], environment: { VIEWER_STUB_RC: "2", PARENTODO_RULES_SUITE_STUB_RC: "1" } });
  assert.equal(result.status, 2, result.stdout + result.stderr);
  assert.match(result.stdout + result.stderr, new RegExp(`refused before any suite ran \\(\\d+s\\).*no visible viewer for ${id}\\. Open the iPhone Duo window in DeviceHub or Simulator on the current desktop.*then rerun`));
  assert.deepEqual(gateLog(fixture), [`viewer ${id}`], "the probe ran prepare, which can reboot the Duo");
  assert.equal(fs.existsSync(path.join(fixture.root, "preflight.log")), false, "preflight ran before the refusal");
  assert.deepEqual(xcodebuildCalls(fixture), []);
});

test("an emulator probe refusal stops the build before preflight and every suite", async (t) => {
  const fixture = makeFixture(t);
  writeExecutable(path.join(fixture.root, "scripts", "verify", "preflight-doctor.sh"), preflightLogging(fixture.root));
  const result = await runLocalBuild(fixture, { args: [], environment: { EMULATOR_PROBE_STUB_RC: "1", PARENTODO_RULES_SUITE_STUB_RC: "1" } });
  assert.equal(result.status, 2, result.stdout + result.stderr);
  assert.match(result.stdout + result.stderr, /port 9109 PID 4242/);
  assert.match(result.stdout + result.stderr, /refused before any suite ran \(\d+s\).*emulator/);
  assert.equal(fs.existsSync(path.join(fixture.root, "preflight.log")), false);
  assert.deepEqual(xcodebuildCalls(fixture), []);
});

test("the emulator probe is skipped when no phase starts emulators", async (t) => {
  const fixture = makeFixture(t);
  const result = await runLocalBuild(fixture, { args: ["--skip-preflight", "--phase", "rules,app"], environment: { EMULATOR_PROBE_STUB_RC: "1" } });
  assert.equal(result.status, 0, result.stdout + result.stderr);
});

for (const [arch, unitLimit] of [["arm64", 1800], ["x86_64", 3600]]) {
  test(`on ${arch} the unit pass gets ${unitLimit} s and the other passes 900 s unless TEST_TIMEOUT is set`, async (t) => {
    const fixture = makeFixture(t);
    const result = await runLocalBuild(fixture, {
      args: ["--skip-preflight", "--phase", "unit,integration"],
      environment: { TEST_TIMEOUT: undefined, PARENTODO_CPU_ARCH: arch },
    });
    assert.equal(result.status, 0, result.stdout + result.stderr);
    assert.match(result.stdout, new RegExp(`Running unit tests on \\S+ \\(timeout: ${unitLimit}s,`));
    assert.match(result.stdout, new RegExp(`Running replay tests on \\S+ \\(timeout: ${unitLimit}s,`));
    assert.match(result.stdout, /Running integration tests on \S+ \(timeout: 900s,/);
  });
}

// run-release-verification.rb accepts any passed summary as a local_build receipt, so a subset run must not leave one.
test("a --phase subset leaves no coverage summary, even after a full run wrote one", async (t) => {
  const fixture = makeFixture(t);
  const full = await runLocalBuild(fixture, { args: ["--skip-preflight"] });
  assert.equal(full.status, 0, full.stdout + full.stderr);
  const summaryPath = path.join(fixture.iosDir, "build", "test_output", "coverage-summary.json");
  assert.ok(fs.existsSync(summaryPath), "the full run wrote no summary");

  const subset = await runLocalBuild(fixture, { args: ["--skip-preflight", "--phase", "unit,integration"] });
  assert.equal(subset.status, 0, subset.stdout + subset.stderr);
  assert.match(subset.stdout, /Coverage check passed/);
  assert.match(subset.stdout, /not release evidence/);
  assert.equal(fs.existsSync(summaryPath), false, "a subset run left a release-grade coverage summary");
});

for (const args of [["--phase", "app"], ["--phase", "rules,functions"], ["--skip-tests"]]) {
  test(`${args.join(" ")} deletes a coverage summary a full run left, although it runs no test pass`, async (t) => {
    const fixture = makeFixture(t);
    const full = await runLocalBuild(fixture, { args: ["--skip-preflight"] });
    assert.equal(full.status, 0, full.stdout + full.stderr);
    const summaryPath = path.join(fixture.iosDir, "build", "test_output", "coverage-summary.json");
    assert.ok(fs.existsSync(summaryPath), "the full run wrote no summary");

    const subset = await runLocalBuild(fixture, { args: ["--skip-preflight", ...args] });
    assert.equal(subset.status, 0, subset.stdout + subset.stderr);
    assert.equal(fs.existsSync(summaryPath), false, "a stale release-grade coverage summary survived");
  });
}

// ── Render suite skip (build/render-suites.txt, lib/render-skip.sh) ─────────
const renderManifestPath = path.join(__dirname, "render-suites.txt");
const renderManifest = fs.readFileSync(renderManifestPath, "utf8");
const renderGroups = {};
{
  let group = null;
  for (const line of renderManifest.split("\n")) {
    const [kind, name] = line.trim().split(/\s+/);
    if (kind === "group") renderGroups[(group = name)] = [];
    if (kind === "suite") (renderGroups[group ?? "(no group)"] ??= []).push(name);
  }
}
const renderSuites = Object.values(renderGroups).flat();
const skipFlag = (suite) => `-skip-testing:ParentodoTests/${suite}`;
const renderSkipFlags = renderSuites.map(skipFlag);
const perfSuite = "FeltSurfaceScrollPerfTests";

const feltFiles = [
  "parentodo-ios/Parentodo/Sources/DesignSystem/Components/FeltSurface.swift",
  "parentodo-ios/Parentodo/Sources/DesignSystem/Components/FeltPrewarm.swift",
  "parentodo-ios/Parentodo/Sources/DesignSystem/Components/FeltTileCache.swift",
  "parentodo-ios/Parentodo/Sources/DesignSystem/Components/FeltRasterizer.swift",
  "parentodo-ios/Parentodo/Sources/DesignSystem/Components/DSSurface+Paint.swift",
];

function renderFixture(t) {
  const fixture = makeFixture(t);
  fs.copyFileSync(renderManifestPath, path.join(fixture.root, "scripts", "build", "render-suites.txt"));
  const write = (relativePath, contents) => {
    const file = path.join(fixture.root, relativePath);
    fs.mkdirSync(path.dirname(file), { recursive: true });
    fs.writeFileSync(file, contents);
  };
  write("parentodo-ios/ParentodoTests/RenderTests/RenderSuites.swift",
    renderSuites.filter((suite) => suite !== perfSuite).map((suite) => `@MainActor\nstruct ${suite} {}\n`).join(""));
  write(`parentodo-ios/ParentodoTests/RenderTests/${perfSuite}.swift`, `@MainActor\nstruct ${perfSuite} {}\n`);
  write("parentodo-ios/Parentodo/Sources/DesignSystem/Components/DSButton.swift", "struct DSButton {}\n");
  for (const felt of feltFiles) write(felt, `// ${felt}\n`);
  write("parentodo-ios/Parentodo/Sources/Views/Home/HomeView.swift", "struct HomeView {}\n");
  write("parentodo-ios/Parentodo/Sources/Models/Todo.swift", "struct Todo {}\n");
  write("parentodo-ios/Parentodo/Sources/Store/FamilyDataStore+Presentation.swift", "extension FamilyDataStore {}\n");
  write("parentodo-ios/Parentodo/Sources/ViewModels/SettingViewModel.swift", "final class SettingViewModel {}\n");
  write("parentodo-ios/Parentodo/Sources/Repositories/TodoRepository.swift", "struct TodoRepository {}\n");
  write("parentodo-ios/Parentodo/Sources/App/AppState.swift", "final class AppState {}\n");
  write("parentodo-ios/ParentodoTests/TodoItemTests.swift", "struct TodoItemTests {}\n");
  write("scripts/tools/unrelated.js", "// not an input\n");
  write("parentodo-ios/Parentodo/Resources/Home.xcstrings", "{}\n");
  write("parentodo-ios/Parentodo/Resources/Fonts/Body.ttf", "font-v1\n");
  write("parentodo-ios/project.yml", "name: Parentodo\n");
  execFileSync("git", ["init", "-q"], { cwd: fixture.root });
  fs.writeFileSync(path.join(fixture.root, ".gitignore"), "/bin/\n/tmp/\n*.log\n/parentodo-ios/build/\n/parentodo-ios/.derivedData/\n");
  return {
    ...fixture,
    write,
    stamp: path.join(fixture.root, ".git", "parentodo-render-suites.render.stamp"),
    feltStamp: path.join(fixture.root, ".git", "parentodo-render-suites.felt-scroll.stamp"),
  };
}

// The group tests below turn the felt scroll opt-in on so they still see its stamp
// logic; runUnitPassFeltOff leaves the variable unset, the real default.
async function runUnitPass(fixture, environment = {}, extraArgs = []) {
  return runUnitPassWith(fixture, { PARENTODO_FELT_SCROLL: "1", ...environment }, extraArgs);
}

async function runUnitPassFeltOff(fixture, environment = {}, extraArgs = []) {
  return runUnitPassWith(fixture, environment, extraArgs);
}

async function runUnitPassWith(fixture, environment, extraArgs) {
  fs.rmSync(fixture.xcodebuildLog, { force: true });
  const result = await runLocalBuild(fixture, { args: ["--skip-preflight", "--phase", "unit", ...extraArgs], environment });
  const unitCalls = xcodebuildCalls(fixture).filter((call) => call.includes("Parentodo-unit.xcresult"));
  const unit = unitCalls.length === 1 ? unitCalls[0].split(" ") : null;
  return {
    result,
    output: result.stdout + result.stderr,
    unit,
    skipped: unit ? renderSkipFlags.filter((flag) => unit.includes(flag)) : null,
  };
}

function assertFullRun(run, why) {
  assert.equal(run.result.status, 0, `${why}: ${run.output}`);
  assert.deepEqual(run.skipped, [], `${why}: render suites were skipped`);
}

// The 12 wide render suites ran and only the felt scroll test was skipped.
function assertWideRun(run, why) {
  assert.equal(run.result.status, 0, `${why}: ${run.output}`);
  assert.deepEqual(run.skipped, [skipFlag(perfSuite)], `${why}: ${run.output.split("\n").filter((l) => /render/.test(l)).join(" | ")}`);
}

function assertSkipRun(run, why) {
  assert.equal(run.result.status, 0, `${why}: ${run.output}`);
  assert.deepEqual(run.skipped, renderSkipFlags, `${why}: ${run.output.split("\n").filter((l) => /render/.test(l)).join(" | ")}`);
  assert.match(run.output, /render suites skipped: inputs unchanged since \d{4}-\d\d-\d\d \d\d:\d\d:\d\d/, why);
}

test("the render manifest lists the capture and felt suites, including the felt scroll test", async () => {
  assert.ok(renderSuites.includes("FeltSurfaceScrollPerfTests"));
  assert.ok(renderSuites.includes("DesignCaptureRenderTests"));
  assert.equal(new Set(renderSuites).size, renderSuites.length, "a suite is listed twice");
});

test("the felt scroll test is alone in a narrow felt group and the other 12 suites keep the wide inputs", async () => {
  assert.deepEqual(renderGroups["felt-scroll"], [perfSuite]);
  assert.equal(renderGroups.render.length, 12);
  const inputs = (group) => renderManifest.split(`group ${group}\n`)[1].split(/\ngroup /)[0]
    .split("\n").filter((line) => line.startsWith("input ")).map((line) => line.slice(6));
  assert.ok(inputs("render").includes("parentodo-ios/Parentodo/"));
  assert.ok(inputs("render").includes("parentodo-ios/ParentodoTests/"));
  assert.ok(!inputs("felt-scroll").some((input) => input.endsWith("/")), "the felt group must not take a whole directory");
});

test("a non-felt app edit skips the scroll perf test but runs the other 12", async (t) => {
  const fixture = renderFixture(t);
  assertFullRun(await runUnitPass(fixture), "first run");
  assert.ok(fs.existsSync(fixture.feltStamp), "a passing unit pass left no felt stamp");
  assertSkipRun(await runUnitPass(fixture), "unchanged inputs");
  for (const [file, contents] of [
    ["parentodo-ios/Parentodo/Sources/Store/FamilyDataStore+Presentation.swift", 'extension FamilyDataStore { var t: String { "BROKEN" } }\n'],
    ["parentodo-ios/Parentodo/Sources/DesignSystem/Components/DSButton.swift", "struct DSButton { let a = 1 }\n"],
    ["parentodo-ios/Parentodo/Sources/Views/Home/HomeView.swift", "struct HomeView { let a = 1 }\n"],
  ]) {
    fixture.write(file, contents);
    const run = await runUnitPass(fixture);
    assertWideRun(run, file);
    assert.match(run.output, /render suites skipped: inputs unchanged since .*group felt-scroll, 1 suites/);
  }
});

test("a felt file edit runs the scroll perf test", async (t) => {
  const fixture = renderFixture(t);
  assertFullRun(await runUnitPass(fixture), "first run");
  assertSkipRun(await runUnitPass(fixture), "unchanged inputs");
  for (const file of [...feltFiles, `parentodo-ios/ParentodoTests/RenderTests/${perfSuite}.swift`]) {
    fixture.write(file, `// ${file} edited\n${file.endsWith(`${perfSuite}.swift`) ? `struct ${perfSuite} {}\n` : ""}`);
    assertFullRun(await runUnitPass(fixture), file);
  }
  fixture.write("parentodo-ios/Parentodo/Sources/DesignSystem/Components/FeltNew.swift", "struct FeltNew {}\n");
  assertFullRun(await runUnitPass(fixture), "a new Felt*.swift file");
  assertSkipRun(await runUnitPass(fixture), "after the last full run");
});

test("the scroll perf test declared outside its felt inputs runs every time", async (t) => {
  const fixture = renderFixture(t);
  fs.rmSync(path.join(fixture.root, `parentodo-ios/ParentodoTests/RenderTests/${perfSuite}.swift`));
  fixture.write("parentodo-ios/ParentodoTests/RenderTests/Moved.swift", `struct ${perfSuite} {}\n`);
  for (let run = 0; run < 2; run += 1) {
    const moved = await runUnitPass(fixture);
    assert.equal(moved.result.status, 0, moved.output);
    assert.ok(!moved.skipped.includes(skipFlag(perfSuite)), `run ${run + 1} skipped the scroll perf test`);
    assert.match(moved.output, new RegExp(`${perfSuite} is declared in parentodo-ios/ParentodoTests/RenderTests/Moved.swift, outside the inputs of group felt-scroll`));
  }
  assert.equal(fs.existsSync(fixture.feltStamp), false);
});

test("an unchanged render input set skips exactly the manifest suites on the next unit pass", async (t) => {
  const fixture = renderFixture(t);
  const first = await runUnitPass(fixture);
  assertFullRun(first, "first run");
  assert.ok(fs.existsSync(fixture.stamp), "a passing unit pass left no stamp");
  const second = await runUnitPass(fixture);
  assertSkipRun(second, "unchanged inputs");
  assert.ok(second.unit.includes("-skip-testing:ParentodoTests/SampleIntegrationTests"));
  assert.ok(second.unit.includes("-skip-testing:ParentodoUITests"));

  fixture.write("scripts/tools/unrelated.js", "// still not an input\n");
  assertSkipRun(await runUnitPass(fixture), "an edit outside parentodo-ios is not a render input");
});

test("an edit to app code the suites execute (Store, Models, ViewModels, Repositories, App) or to any test file runs the render suites", async (t) => {
  const fixture = renderFixture(t);
  assertFullRun(await runUnitPass(fixture), "first run");
  assertSkipRun(await runUnitPass(fixture), "unchanged inputs");
  for (const [file, contents] of [
    // The M4 review changed displayTitle(for:) here to return "BROKEN" and the old key stayed the same.
    ["parentodo-ios/Parentodo/Sources/Store/FamilyDataStore+Presentation.swift", 'extension FamilyDataStore { var t: String { "BROKEN" } }\n'],
    ["parentodo-ios/Parentodo/Sources/Models/Todo.swift", "struct Todo { let id = 1 }\n"],
    ["parentodo-ios/Parentodo/Sources/ViewModels/SettingViewModel.swift", "final class SettingViewModel { var a = 1 }\n"],
    ["parentodo-ios/Parentodo/Sources/Repositories/TodoRepository.swift", "struct TodoRepository { let a = 1 }\n"],
    ["parentodo-ios/Parentodo/Sources/App/AppState.swift", "final class AppState { var a = 1 }\n"],
    ["parentodo-ios/ParentodoTests/TodoItemTests.swift", "struct TodoItemTests { let a = 1 }\n"],
  ]) {
    fixture.write(file, contents);
    assertWideRun(await runUnitPass(fixture), file);
  }
  assertSkipRun(await runUnitPass(fixture), "after the last full run");
});

test("an edit to a design system, view, felt, string catalog or font file runs the render suites", async (t) => {
  const fixture = renderFixture(t);
  assertFullRun(await runUnitPass(fixture), "first run");
  assertSkipRun(await runUnitPass(fixture), "unchanged inputs");
  for (const [file, contents] of [
    ["parentodo-ios/Parentodo/Sources/DesignSystem/Components/DSButton.swift", "struct DSButton { let a = 1 }\n"],
    ["parentodo-ios/Parentodo/Sources/Views/Home/HomeView.swift", "struct HomeView { let a = 1 }\n"],
    ["parentodo-ios/Parentodo/Sources/DesignSystem/Components/FeltSurface.swift", "struct FeltSurface { let a = 1 }\n"],
    ["parentodo-ios/Parentodo/Resources/Home.xcstrings", '{"strings":{}}\n'],
    ["parentodo-ios/Parentodo/Resources/Fonts/Body.ttf", "font-v2\n"],
    ["parentodo-ios/Parentodo/Sources/Views/Home/NewView.swift", "struct NewView {}\n"],
    ["parentodo-ios/project.yml", "name: Parentodo\noptions: {}\n"],
  ]) {
    fixture.write(file, contents);
    const felt = file.endsWith("FeltSurface.swift") || file.endsWith("project.yml");
    (felt ? assertFullRun : assertWideRun)(await runUnitPass(fixture), file);
  }
  fs.rmSync(path.join(fixture.root, "parentodo-ios/Parentodo/Sources/Views/Home/NewView.swift"));
  assertWideRun(await runUnitPass(fixture), "a deleted view");
  assertSkipRun(await runUnitPass(fixture), "after the last full run");
});

test("a toolchain change runs the render suites", async (t) => {
  const fixture = renderFixture(t);
  assertFullRun(await runUnitPass(fixture), "first run");
  assertSkipRun(await runUnitPass(fixture), "unchanged inputs");
  assertFullRun(await runUnitPass(fixture, { XCODE_STUB_VERSION: "26.2" }), "a new Xcode");
  assertFullRun(await runUnitPass(fixture, { XCODE_STUB_VERSION: "26.2", SIM_RUNTIME_STUB: "iOS 26.2" }), "a new simulator runtime");
  assertFullRun(await runUnitPass(fixture, { XCODE_STUB_VERSION: "26.2", SIM_RUNTIME_STUB: "iOS 26.2", SIM_MODEL_STUB: "iPhone 18 Pro" }),
    "another simulator model");
  assertSkipRun(await runUnitPass(fixture, { XCODE_STUB_VERSION: "26.2", SIM_RUNTIME_STUB: "iOS 26.2", SIM_MODEL_STUB: "iPhone 18 Pro" }),
    "the same new toolchain again");
});

test("an unreadable render input runs its group and is never stamped", async (t) => {
  const fixture = renderFixture(t);
  assertFullRun(await runUnitPass(fixture), "first run");
  const view = path.join(fixture.root, "parentodo-ios/Parentodo/Sources/Views/Home/HomeView.swift");
  const stampBefore = fs.readFileSync(fixture.stamp, "utf8");
  fs.chmodSync(view, 0o000);
  try {
    for (let run = 0; run < 2; run += 1) {
      const unreadable = await runUnitPass(fixture);
      assertWideRun(unreadable, `unreadable input, run ${run + 1}`);
      assert.match(unreadable.output, /render suites run: their input digest could not be computed \(group render\)/);
    }
  } finally {
    fs.chmodSync(view, 0o644);
  }
  assert.equal(fs.readFileSync(fixture.stamp, "utf8"), stampBefore);
  const felt = path.join(fixture.root, feltFiles[1]);
  const feltStampBefore = fs.readFileSync(fixture.feltStamp, "utf8");
  fs.chmodSync(felt, 0o000);
  try {
    assertFullRun(await runUnitPass(fixture), "an unreadable felt file is an input of both groups");
  } finally {
    fs.chmodSync(felt, 0o644);
  }
  assert.equal(fs.readFileSync(fixture.feltStamp, "utf8"), feltStampBefore);
});

test("a missing simulator runs everything", async (t) => {
  const fixture = renderFixture(t);
  assertFullRun(await runUnitPass(fixture), "first run");
  const run = await runUnitPass(fixture, { PARENTODO_SIMULATOR_ID: "00000000-0000-0000-0000-000000000009" });
  assert.notEqual(run.result.status, 0, "the stub selector refuses an unknown UDID before any pass");
  assertSkipRun(await runUnitPass(fixture), "the known simulator still matches");
});

test("a failed unit pass leaves no render stamp", async (t) => {
  const fixture = renderFixture(t);
  const failed = await runUnitPass(fixture, { XCODEBUILD_STUB_EXECUTED: "0" });
  assert.notEqual(failed.result.status, 0);
  assert.equal(fs.existsSync(fixture.stamp), false, "a failed unit pass wrote a stamp");
  assert.equal(fs.existsSync(fixture.feltStamp), false, "a failed unit pass wrote a felt stamp");
  assertFullRun(await runUnitPass(fixture), "after a failed pass");
});

test("a failed unit pass keeps the previous stamp, so a fixed tree still compares against the last pass", async (t) => {
  const fixture = renderFixture(t);
  assertFullRun(await runUnitPass(fixture), "first run");
  const stampBefore = fs.readFileSync(fixture.stamp, "utf8");
  fixture.write("parentodo-ios/Parentodo/Sources/Views/Home/HomeView.swift", "struct HomeView { let broken = 1 }\n");
  const failed = await runUnitPass(fixture, { XCODEBUILD_STUB_EXECUTED: "0" });
  assert.notEqual(failed.result.status, 0);
  assert.deepEqual(failed.skipped, [skipFlag(perfSuite)], "a changed view skipped the render suites");
  assert.equal(fs.readFileSync(fixture.stamp, "utf8"), stampBefore);
});

test("an executable-bit-only change to a render input runs the render suites", async (t) => {
  const fixture = renderFixture(t);
  assertFullRun(await runUnitPass(fixture), "first run");
  assertSkipRun(await runUnitPass(fixture), "unchanged inputs");
  fs.chmodSync(path.join(fixture.root, "parentodo-ios/Parentodo/Resources/Fonts/Body.ttf"), 0o755);
  assertWideRun(await runUnitPass(fixture), "chmod +x on a font");
  fs.chmodSync(path.join(fixture.root, feltFiles[2]), 0o755);
  assertFullRun(await runUnitPass(fixture), "chmod +x on a felt file");
});

test("--no-skip and PARENTODO_RENDER_NO_SKIP=1 run the render suites over a matching stamp", async (t) => {
  const fixture = renderFixture(t);
  assertFullRun(await runUnitPass(fixture), "first run");
  const flagged = await runUnitPass(fixture, {}, ["--no-skip"]);
  assertFullRun(flagged, "--no-skip");
  assert.match(flagged.output, /render suites run: --no-skip/);
  assertFullRun(await runUnitPass(fixture, { PARENTODO_RENDER_NO_SKIP: "1" }), "PARENTODO_RENDER_NO_SKIP=1");
  assertSkipRun(await runUnitPass(fixture), "a forced pass also stamps");
});

const feltOffLine = /felt scroll test is OFF by owner decision \(2026-11-22\); run it on purpose with PARENTODO_FELT_SCROLL=1 \(add --no-skip to force it\)/;

test("the felt scroll test is off by default and the render group is unchanged", async (t) => {
  const fixture = renderFixture(t);
  const first = await runUnitPassFeltOff(fixture);
  assertWideRun(first, "first run, nothing recorded, opt-in unset");
  assert.match(first.output, feltOffLine);
  assert.ok(fs.existsSync(fixture.stamp), "the render group was not stamped");
  assert.equal(fs.existsSync(fixture.feltStamp), false, "an off group wrote a stamp");
  const second = await runUnitPassFeltOff(fixture);
  assertSkipRun(second, "unchanged render inputs");
  assert.match(second.output, feltOffLine);
  assert.doesNotMatch(second.output, /group felt-scroll/);
});

test("a felt edit or --no-skip does not turn the felt scroll test on", async (t) => {
  const fixture = renderFixture(t);
  assertWideRun(await runUnitPassFeltOff(fixture), "first run");
  for (const file of feltFiles) {
    fixture.write(file, `// ${file} edited\n`);
    assertWideRun(await runUnitPassFeltOff(fixture), file);
  }
  const forced = await runUnitPassFeltOff(fixture, {}, ["--no-skip"]);
  assertWideRun(forced, "--no-skip");
  assert.match(forced.output, /render suites run: --no-skip/);
  assertWideRun(await runUnitPassFeltOff(fixture, { PARENTODO_RENDER_NO_SKIP: "1" }), "PARENTODO_RENDER_NO_SKIP=1");
  assert.equal(fs.existsSync(fixture.feltStamp), false);
});

test("PARENTODO_FELT_SCROLL=1 runs the felt scroll test, --no-skip forces it over a stamp; other values keep it off", async (t) => {
  const fixture = renderFixture(t);
  assertWideRun(await runUnitPassFeltOff(fixture), "first run");
  const on = await runUnitPassFeltOff(fixture, { PARENTODO_FELT_SCROLL: "1" });
  assert.equal(on.result.status, 0, on.output);
  assert.deepEqual(on.skipped, renderGroups.render.map(skipFlag), "opt-in with no felt stamp runs only the felt test");
  assert.doesNotMatch(on.output, feltOffLine);
  assert.ok(fs.existsSync(fixture.feltStamp), "an opted-in pass left no felt stamp");
  assertFullRun(await runUnitPassFeltOff(fixture, { PARENTODO_FELT_SCROLL: "1" }, ["--no-skip"]), "opt-in with --no-skip");
  for (const value of ["0", "true", ""]) {
    const off = await runUnitPassFeltOff(fixture, { PARENTODO_FELT_SCROLL: value });
    assertSkipRun(off, `PARENTODO_FELT_SCROLL=${value}`);
    assert.match(off.output, feltOffLine);
  }
});

test("the felt scroll test is off outside a git checkout too", async (t) => {
  const fixture = renderFixture(t);
  fs.rmSync(path.join(fixture.root, ".git"), { recursive: true, force: true });
  const run = await runUnitPassFeltOff(fixture);
  assertWideRun(run, "no git checkout");
  assert.match(run.output, feltOffLine);
});

test("a manifest suite that ParentodoTests no longer declares runs its group", async (t) => {
  const fixture = renderFixture(t);
  const [renamed, ...rest] = renderGroups.render;
  fixture.write("parentodo-ios/ParentodoTests/RenderTests/RenderSuites.swift",
    [...rest, `${renamed}Renamed`].map((suite) => `struct ${suite} {}\n`).join(""));
  for (let run = 0; run < 2; run += 1) {
    const missing = await runUnitPass(fixture);
    assert.equal(missing.result.status, 0, missing.output);
    assert.deepEqual(missing.skipped, run === 0 ? [] : [skipFlag(perfSuite)], `run ${run + 1}`);
    assert.match(missing.output, new RegExp(`${renamed} is not declared in parentodo-ios/ParentodoTests`));
  }
  assert.equal(fs.existsSync(fixture.stamp), false);
});

test("a suite declared outside RenderTests is still keyed, so an edit to its file runs its group", async (t) => {
  const fixture = renderFixture(t);
  const [moved, ...rest] = renderGroups.render;
  fixture.write("parentodo-ios/ParentodoTests/RenderTests/RenderSuites.swift",
    rest.map((suite) => `struct ${suite} {}\n`).join(""));
  fixture.write("parentodo-ios/ParentodoTests/Elsewhere.swift", `final class ${moved} {}\n`);
  assertFullRun(await runUnitPass(fixture), "first run");
  assertSkipRun(await runUnitPass(fixture), "unchanged inputs");
  fixture.write("parentodo-ios/ParentodoTests/Elsewhere.swift", `final class ${moved} { let a = 1 }\n`);
  assertWideRun(await runUnitPass(fixture), "an edit to the moved suite");
});

test("a unit pass with no stamp passes the same xcodebuild arguments as a checkout without render skip", async (t) => {
  const plain = makeFixture(t);
  fs.rmSync(plain.xcodebuildLog, { force: true });
  const before = await runLocalBuild(plain, { args: ["--skip-preflight", "--phase", "unit"] });
  assert.equal(before.status, 0, before.stdout + before.stderr);
  assert.doesNotMatch(before.stdout, /render suites/, "a checkout without git printed a render decision");
  const plainUnit = xcodebuildCalls(plain).find((call) => call.includes("Parentodo-unit.xcresult"));

  const fixture = renderFixture(t);
  const first = await runUnitPass(fixture);
  assertFullRun(first, "first run");
  assert.equal(first.unit.join(" ").split(fixture.root).join("<root>"), plainUnit.split(plain.root).join("<root>"));
});

// The M4 (LocalHostName Jasons-MacBook-Air) tests only on the iPhone Duo: an M4 agent once booted an iPhone 12 there.
const M4_DUO = "00000000-0000-0000-0000-000000000001";
const M4_TWELVE = "cccccccc-1212-1212-1212-121212121212";
function m4Environment(fixture, extra = {}) {
  const listing = path.join(fixture.root, "m4-simctl.json");
  fs.writeFileSync(listing, JSON.stringify({ devices: { "com.apple.CoreSimulator.SimRuntime.iOS-26-1": [
    { udid: M4_TWELVE, isAvailable: true, state: "Booted", name: "iPhone 12", deviceTypeIdentifier: "com.apple.CoreSimulator.SimDeviceType.iPhone-12" },
    { udid: M4_DUO, isAvailable: true, state: "Shutdown", name: "iPhone Duo", deviceTypeIdentifier: "com.apple.CoreSimulator.SimDeviceType.iPhone-Duo" },
  ] } }));
  return { FAKE_LOCAL_HOSTNAME: "Jasons-MacBook-Air", FAKE_SIMCTL_JSON: listing, ...extra };
}

test("on the M4, local-build refuses an iPhone 12 before any build and names the Duo in the Fix", async (t) => {
  const fixture = makeFixture(t);
  const result = await runLocalBuild(fixture, { environment: m4Environment(fixture, { PARENTODO_SIMULATOR_ID: M4_TWELVE }) });
  assert.equal(result.status, 2, result.stdout + result.stderr);
  assert.match(result.stderr, new RegExp(`local-build: this Mac is the M4, which builds and tests only on the iPhone Duo simulator, but ${M4_TWELVE} is iPhone 12\\. Fix: set PARENTODO_SIMULATOR_ID=${M4_DUO}`));
  assert.deepEqual(xcodebuildCalls(fixture), []);
});

test("on the M4, local-build with no simulator set builds on the iPhone Duo", async (t) => {
  const fixture = makeFixture(t);
  const selectLog = path.join(fixture.root, "select.log");
  const result = await runLocalBuild(fixture, { environment: m4Environment(fixture, { PARENTODO_SIMULATOR_ID: "", SELECT_ARG_LOG: selectLog }) });
  assert.equal(result.status, 0, result.stdout + result.stderr);
  assert.equal(fs.readFileSync(selectLog, "utf8"), `select ${M4_DUO}\n`, "the simulator selector was not handed the Duo");
  assert.ok(xcodebuildCalls(fixture).some((call) => call.includes(`id=${M4_DUO}`)), xcodebuildCalls(fixture).join("\n"));
});

test("on another Mac, local-build keeps an explicit iPhone 12-type simulator", async (t) => {
  const fixture = makeFixture(t);
  const result = await runLocalBuild(fixture, { environment: m4Environment(fixture, { FAKE_LOCAL_HOSTNAME: "Jasons-Mac-Pro" }) });
  assert.equal(result.status, 0, result.stdout + result.stderr);
});

// ── Build once, background suites, replay pass, per-run logs ────────────────────────────────

const SECOND_SIM = "22222222-2222-2222-2222-222222222222";
const PRIMARY_SIM = "00000000-0000-0000-0000-000000000001";

// build-slot.sh acquire grants a slot unless the UDID is in REFUSE_SIMS; every call is logged.
function stubReplaySlot(fixture) {
  const argvLog = path.join(fixture.root, "build-slot-argv.log");
  writeExecutable(path.join(fixture.root, "scripts", "build", "build-slot.sh"), [
    "#!/bin/bash",
    'printf "%s\\n" "$*" >> "$BUILD_SLOT_ARGV_LOG"',
    'if [ "$1" = acquire ]; then',
    '  case " ${REFUSE_SIMS:-} " in *" $3 "*) echo "build-slot: simulator $3 is already leased" >&2; exit 2 ;; esac',
    '  printf "BUILD_SLOT=7\\nPARENTODO_EMULATOR_PORT_OFFSET=70\\nPARENTODO_SIMULATOR_ID=%s\\nXCODEBUILD_DERIVED_DATA_PATH=/unused\\n" "$3"',
    "fi",
    "exit 0",
    "",
  ].join("\n"));
  writeExecutable(path.join(fixture.root, "scripts", "build", "sim-guard.sh"),
    '#!/bin/bash\n[ "$1 $2" = "prepare ${SIM_PREPARE_FAIL_UDID:-none}" ] && { echo "[sim-guard] refusing to boot: 2 simulators already booted" >&2; exit 4; }\nexit 0\n');
  return argvLog;
}

const slotCalls = (argvLog) => (fs.existsSync(argvLog) ? fs.readFileSync(argvLog, "utf8").trim().split("\n").filter(Boolean) : []);
const callFor = (fixture, bundle) => xcodebuildCalls(fixture).find((call) => call.includes(`Parentodo-${bundle}.xcresult`));

test("with PARENTODO_BUILD_LOG unset the logs live in this run's DerivedData, one per pass, never /tmp", async (t) => {
  const fixture = makeFixture(t);
  const result = await runLocalBuild(fixture, { args: ["--skip-preflight", "--phase", "rules,functions,unit,integration"], environment: { PARENTODO_BUILD_LOG: "" } });
  assert.equal(result.status, 0, result.stdout + result.stderr);
  const logs = path.join(fs.realpathSync(path.join(fixture.iosDir, ".derivedData")), "logs");
  assert.match(result.stdout, new RegExp(`Logs: ${logs}/local-build\\.log`));
  assert.match(fs.readFileSync(path.join(logs, "local-build.log"), "utf8"), /build-for-testing/);
  for (const [pass, bundle] of [["unit", "unit"], ["replay", "replay"], ["integration", "integration"]]) {
    const own = fs.readFileSync(path.join(logs, `local-build-${pass}.log`), "utf8");
    assert.match(own, new RegExp(`Parentodo-${bundle}\\.xcresult`), `${pass} log`);
    assert.equal((own.match(/test-pass:/g) ?? []).length, 1, `the ${pass} log holds another pass's output`);
  }
  for (const suite of ["rules", "functions"]) assert.ok(fs.existsSync(path.join(logs, `local-build-${suite}.log`)), suite);
  assert.doesNotMatch(fullSource, /\/tmp\/parentodo-build\.log/);
});

test("local-build refuses to build when the Firestore rules suite fails", async (t) => {
  const fixture = makeFixture(t);
  const xctestrun = path.join(fixture.iosDir, ".derivedData", "Build", "Products", "Parentodo_Parentodo_iphonesimulator26.1-arm64.xctestrun");
  writeExecutable(path.join(fixture.root, "scripts", "verify", "run-rules-suite.sh"),
    `#!/bin/bash\nfor _ in $(seq 200); do [ -e '${xctestrun}' ] && break; /bin/sleep 0.05; done\necho "rules case: outsider reads a family BROKE"\nexit 1\n`);
  // In a build slot (offset 10-190) the emulators do not wait for the rules suite; outside one they do.
  const result = await runLocalBuild(fixture, { args: ["--skip-preflight"], environment: { BUILD_SLOT: "1" } });
  assert.equal(result.status, 1, result.stdout + result.stderr);
  assert.match(result.stderr, /Firestore rules suite FAILED \(exit 1\); last 30 lines of \S+-rules\.log/);
  assert.match(result.stderr, /outsider reads a family BROKE/);
  assert.match(xcodebuildCalls(fixture)[0] ?? "", /^build-for-testing /, "the build waited for the rules suite");
});

test("failing Cloud Functions tests fail the build with their log tail", async (t) => {
  const fixture = makeFixture(t);
  const result = await runLocalBuild(fixture, { args: ["--skip-preflight", "--phase", "functions,app"], environment: { PARENTODO_FUNCTIONS_TEST_STUB_RC: "3" } });
  assert.equal(result.status, 1, result.stdout + result.stderr);
  assert.match(result.stderr, /Cloud Functions tests FAILED \(exit 3\); last 30 lines of \S+-functions\.log/);
});

test("the replay table drives the unit pass's skip flags and the replay pass's only flags", async (t) => {
  const fixture = makeFixture(t);
  fs.writeFileSync(path.join(fixture.root, "scripts", "build", "replay-suites.txt"),
    "# comment line\nFormalStateGraphReplayTests\n\nSlowCensusTests  # trailing comment\n");
  const result = await runLocalBuild(fixture, { args: ["--skip-preflight", "--phase", "unit"] });
  assert.equal(result.status, 0, result.stdout + result.stderr);
  const unit = callFor(fixture, "unit");
  const replay = callFor(fixture, "replay");
  for (const suite of ["FormalStateGraphReplayTests", "SlowCensusTests"]) {
    assert.ok(unit.includes(`-skip-testing:ParentodoTests/${suite}`), unit);
    assert.ok(replay.includes(`-only-testing:ParentodoTests/${suite}`), replay);
  }
  assert.equal((replay.match(/-only-testing:/g) ?? []).length, 2, replay);
  assert.doesNotMatch(replay, /-skip-testing:/);
  assert.match(replay, /-enableCodeCoverage YES/);
  assert.match(replay, /-parallel-testing-enabled NO/);
});

test("the real replay table lists the state graph replay suite", async () => {
  const listed = fs.readFileSync(path.join(__dirname, "replay-suites.txt"), "utf8").split("\n")
    .map((line) => line.replace(/#.*/, "").trim()).filter(Boolean);
  assert.deepEqual(listed, ["FormalStateGraphReplayTests"]);
});

test("the coverage gate reads every unit-side bundle and the integration bundle, with no merged bundle", async (t) => {
  const fixture = makeFixture(t);
  const result = await runLocalBuild(fixture, { args: ["--skip-preflight", "--phase", "unit,integration"] });
  assert.equal(result.status, 0, result.stdout + result.stderr);
  const out = fs.realpathSync(path.join(fixture.iosDir, "build", "test_output"));
  const xcrun = fs.readFileSync(fixture.xcrunLog, "utf8").split("\n");
  assert.deepEqual(xcrun.filter((line) => line.includes("xcresulttool merge")), []);
  assert.deepEqual(xcrun.filter((line) => line.startsWith("xccov view")).sort(), [
    `xccov view --report --json ${out}/Parentodo-integration.xcresult`,
    `xccov view --report --json ${out}/Parentodo-replay.xcresult`,
    `xccov view --report --json ${out}/Parentodo-unit.xcresult`,
  ]);
});

test("unit and replay coverage join per function, so a file whose functions the two passes split counts both", async (t) => {
  const fixture = makeFixture(t);
  const result = await runLocalBuild(fixture, { args: ["--skip-preflight", "--phase", "unit,integration"], environment: { FAKE_COVERAGE_MODE: "split" } });
  assert.equal(result.status, 0, result.stdout + result.stderr);
  // Per-file MAX would give 40 of 100; each function's best pass gives 40 + 40.
  assert.match(result.stdout, /Coverage: 80\.0% /);
});

test("functions that do not add up to their file fall back to per-file MAX, which can only under-count", async (t) => {
  const fixture = makeFixture(t);
  const result = await runLocalBuild(fixture, { args: ["--skip-preflight", "--phase", "unit,integration"], environment: { FAKE_COVERAGE_MODE: "split-unmatched" } });
  assert.equal(result.status, 1, result.stdout + result.stderr);
  assert.match(result.stdout, /FAILED: Coverage 40\.0% is below minimum/);
});

test("a free second simulator runs the replay pass beside the unit pass and its lease is released", async (t) => {
  const fixture = makeFixture(t);
  const argvLog = stubReplaySlot(fixture);
  const result = await runLocalBuild(fixture, {
    args: ["--skip-preflight", "--phase", "unit,integration"],
    environment: { PARENTODO_REPLAY_SIMULATOR_IDS: `${PRIMARY_SIM} ${SECOND_SIM}`, BUILD_SLOT_ARGV_LOG: argvLog },
  });
  assert.equal(result.status, 0, result.stdout + result.stderr);
  assert.match(result.stdout, new RegExp(`Replay pass runs on a second simulator, ${SECOND_SIM} \\(build slot 7\\)`));
  assert.ok(callFor(fixture, "replay").includes(`id=${SECOND_SIM}`), callFor(fixture, "replay"));
  assert.ok(callFor(fixture, "unit").includes(`id=${PRIMARY_SIM}`));
  assert.deepEqual(slotCalls(argvLog), [`acquire --simulator ${SECOND_SIM}`, "release --slot 7 --keep-derived-data"],
    "the run's own simulator was offered, or the lease was not released once");
});

test("with no second simulator free the replay pass falls back to after the unit pass on the run's simulator", async (t) => {
  for (const [why, environment] of [
    ["lease refused", { REFUSE_SIMS: SECOND_SIM }],
    ["sim-guard refused the boot", { SIM_PREPARE_FAIL_UDID: SECOND_SIM }],
    ["no candidates", { PARENTODO_REPLAY_SIMULATOR_IDS: "" }],
  ]) {
    const fixture = makeFixture(t);
    const argvLog = stubReplaySlot(fixture);
    const result = await runLocalBuild(fixture, {
      args: ["--skip-preflight", "--phase", "unit,integration"],
      environment: { PARENTODO_REPLAY_SIMULATOR_IDS: SECOND_SIM, BUILD_SLOT_ARGV_LOG: argvLog, ...environment },
    });
    assert.equal(result.status, 0, `${why}: ${result.stdout}${result.stderr}`);
    assert.match(result.stdout, /Replay pass fallback: no second simulator is free, so it runs after the unit pass on 0{8}-/, why);
    assert.deepEqual(xcresultPasses(fixture), ["unit", "integration", "replay"], why);
    assert.ok(callFor(fixture, "replay").includes(`id=${PRIMARY_SIM}`), why);
    const releases = slotCalls(argvLog).filter((call) => call.startsWith("release"));
    assert.deepEqual(releases, why === "sim-guard refused the boot" ? ["release --slot 7 --keep-derived-data"] : [], why);
  }
});

test("a failing unit pass stops the replay pass on the second simulator and still releases its lease", async (t) => {
  const fixture = makeFixture(t);
  const argvLog = stubReplaySlot(fixture);
  const result = await runLocalBuild(fixture, {
    args: ["--skip-preflight", "--phase", "unit,integration"],
    environment: { PARENTODO_REPLAY_SIMULATOR_IDS: SECOND_SIM, BUILD_SLOT_ARGV_LOG: argvLog, XCODEBUILD_STUB_EXECUTED: "0" },
  });
  assert.equal(result.status, 1, result.stdout + result.stderr);
  assert.deepEqual(slotCalls(argvLog).filter((call) => call.startsWith("release")), ["release --slot 7 --keep-derived-data"]);
});

// The replay xcodebuild records its pid, and after a TERM (one or more) takes 1 s to end, or ignores TERM with
// REPLAY_IGNORES_TERM=1. It writes nothing to its pipe: once a group TERM ends tee, a write would end it by SIGPIPE.
// The unit pass fails (UNIT_STUB=fail) or hangs once the replay pass is running. A release logs whether the replay
// xcodebuild was still running at that moment.
function stubSlowReplayStop(t, fixture) {
  const argvLog = stubReplaySlot(fixture);
  const replayPid = path.join(fixture.root, "replay-xcodebuild.pid");
  let pid = 0;
  const recordPid = () => { try { pid = Number(fs.readFileSync(replayPid, "utf8")) || pid; } catch {} };
  t.after(() => { if (pid) try { process.kill(pid, "SIGKILL"); } catch {} });
  writeExecutable(path.join(fixture.binDir, "xcodebuild-fixture"), fs.readFileSync(path.join(fixture.binDir, "xcodebuild"), "utf8"));
  writeExecutable(path.join(fixture.binDir, "xcodebuild"), [
    "#!/bin/bash",
    'role=""',
    'for arg in "$@"; do case "$arg" in *Parentodo-replay.xcresult) role=replay ;; *Parentodo-unit.xcresult) role=unit ;; esac; done',
    'case "$role" in',
    "  replay)",
    "    exec > /dev/null 2>&1",
    "    trap 'stopping=1' TERM",
    "    [ \"${REPLAY_IGNORES_TERM:-}\" != 1 ] || trap '' TERM",
    '    echo "$$" > "$REPLAY_XCODEBUILD_PID"',
    '    while [ -z "${stopping:-}" ]; do /bin/sleep 0.05; done',
    "    trap '' TERM",
    "    /bin/sleep 1",
    '    echo "replay xcodebuild exited" >> "$BUILD_SLOT_ARGV_LOG"',
    "    exit 143 ;;",
    "  unit)",
    '    while [ ! -s "$REPLAY_XCODEBUILD_PID" ]; do /bin/sleep 0.05; done',
    '    [ "${UNIT_STUB:-}" != fail ] || { echo "unit stub failed"; exit 1; }',
    '    [ "${UNIT_STUB:-}" != orphan ] || kill -KILL "$PPID"',
    "    while :; do /bin/sleep 0.05; done ;;",
    "esac",
    'exec "$(dirname "$0")/xcodebuild-fixture" "$@"',
    "",
  ].join("\n"));
  writeExecutable(path.join(fixture.root, "scripts", "build", "build-slot.sh"), [
    "#!/bin/bash",
    'if [ "$1" = release ]; then',
    '  case "$(ps -o stat= -p "$(cat "$REPLAY_XCODEBUILD_PID" 2>/dev/null)" 2>/dev/null)" in ""|Z*) state=gone ;; *) state=running ;; esac',
    '  printf "%s (replay xcodebuild %s)\\n" "$*" "$state" >> "$BUILD_SLOT_ARGV_LOG"',
    "  exit 0",
    "fi",
    'printf "%s\\n" "$*" >> "$BUILD_SLOT_ARGV_LOG"',
    '[ "$1" != acquire ] || printf "BUILD_SLOT=7\\nPARENTODO_EMULATOR_PORT_OFFSET=70\\nPARENTODO_SIMULATOR_ID=%s\\nXCODEBUILD_DERIVED_DATA_PATH=/unused\\n" "$3"',
    "exit 0",
    "",
  ].join("\n"));
  const environment = { PARENTODO_REPLAY_SIMULATOR_IDS: SECOND_SIM, BUILD_SLOT_ARGV_LOG: argvLog, REPLAY_XCODEBUILD_PID: replayPid };
  return { argvLog, replayPid, environment, recordPid };
}

// Under a group TERM a forked child of local-build.sh sometimes runs the inherited EXIT trap too (seen in about 1 run of
// 18), so a second release can appear. build-slot.sh refuses that one, because the child is not the shell that holds
// the lease. Only the order and the replay xcodebuild's state at each release count here.
function assertReleasedAfterExit(argvLog) {
  const calls = slotCalls(argvLog);
  const releases = calls.filter((call) => call.startsWith("release"));
  assert.equal(calls[0], `acquire --simulator ${SECOND_SIM}`, calls.join("\n"));
  assert.ok(calls.includes("replay xcodebuild exited") && calls.indexOf("replay xcodebuild exited") < calls.indexOf(releases[0]), calls.join("\n"));
  assert.ok(releases.length > 0 && releases.every((call) => call === "release --slot 7 --keep-derived-data (replay xcodebuild gone)"), calls.join("\n"));
}

test("a failed run releases the second simulator only after the replay xcodebuild has exited", async (t) => {
  const fixture = makeFixture(t);
  const stub = stubSlowReplayStop(t, fixture);
  const result = await runLocalBuild(fixture, {
    args: ["--skip-preflight", "--phase", "unit,integration"],
    environment: { ...stub.environment, UNIT_STUB: "fail" },
  });
  stub.recordPid();
  assert.equal(result.status, 1, result.stdout + result.stderr);
  assertReleasedAfterExit(stub.argvLog);
  assert.doesNotMatch(result.stdout, /killing/, "the wait ran to its bound although the replay pass had ended");
});

// The unit pass is in the foreground. A group TERM can miss a process forked as the signal went out (about 1 run in 25
// under load): the pass's shell, which then starts the unit xcodebuild, or an xcodebuild or watchdog whose parent the
// TERM did end, so it lives on as an orphan. Stages started with & ignore an INT; a TERM of local-build.sh alone
// reaches none of them. Every exit path must stop the pass before the release.
for (const [name, signal, target, unitStub] of [
  ["a TERM of the whole build's process group releases the second simulator only after the replay xcodebuild has exited", "SIGTERM", (pid) => -pid],
  ["an INT of the whole build's process group stops the unit pass and releases the second simulator only after the replay xcodebuild has exited", "SIGINT", (pid) => -pid],
  ["a TERM of local-build.sh alone stops the unit pass and releases the second simulator only after the replay xcodebuild has exited", "SIGTERM", (pid) => pid],
  ["a TERM of local-build.sh alone stops a unit xcodebuild whose pass shell has died, and releases the second simulator only after the replay xcodebuild has exited", "SIGTERM", (pid) => pid, "orphan"],
]) {
  test(name, async (t) => {
    const fixture = makeFixture(t);
    const stub = stubSlowReplayStop(t, fixture);
    let child;
    t.after(() => { try { process.kill(-child.pid, "SIGKILL"); } catch {} });
    const run = runLocalBuild(fixture, {
      args: ["--skip-preflight", "--phase", "unit,integration"],
      environment: { ...stub.environment, UNIT_STUB: unitStub ?? "" },
      detached: true,
      onSpawn: (spawned) => { child = spawned; },
    });
    const started = () => fs.existsSync(stub.replayPid) && fs.readFileSync(stub.replayPid, "utf8").trim() !== "";
    for (let i = 0; i < 600 && !started(); i++) await new Promise((r) => setTimeout(r, 50));
    assert.ok(started(), "the replay pass never started");
    process.kill(target(child.pid), signal);
    const exitBound = 30000;
    const result = await Promise.race([run, new Promise((resolve, reject) => setTimeout(() => reject(new Error(
      `local-build.sh still ran ${exitBound / 1000}s after the ${signal}. Its processes:\n${leftovers(fixture)}`)), exitBound).unref())]);
    stub.recordPid();
    assert.notEqual(result.status, 0, result.stdout + result.stderr);
    assertReleasedAfterExit(stub.argvLog);
    assert.equal(leftovers(fixture), "", "local-build.sh exited and left these processes running");
  });
}

test("a replay xcodebuild that ignores TERM is killed after PARENTODO_BG_STOP_SECONDS, before the release", async (t) => {
  const fixture = makeFixture(t);
  const stub = stubSlowReplayStop(t, fixture);
  const result = await runLocalBuild(fixture, {
    args: ["--skip-preflight", "--phase", "unit,integration"],
    environment: { ...stub.environment, UNIT_STUB: "fail", REPLAY_IGNORES_TERM: "1", PARENTODO_BG_STOP_SECONDS: "1" },
  });
  stub.recordPid();
  assert.equal(result.status, 1, result.stdout + result.stderr);
  assert.match(result.stdout, /still running 1s after TERM; killing/);
  assert.deepEqual(slotCalls(stub.argvLog), [`acquire --simulator ${SECOND_SIM}`, "release --slot 7 --keep-derived-data (replay xcodebuild gone)"]);
});

// The watchdog of each pass sleeps for the pass's timeout. Killing only the watchdog's shell left that sleep running
// for up to an hour after every pass. A timeout no other run uses names this run's sleeps.
test("a test pass leaves no watchdog sleep behind", async (t) => {
  const fixture = makeFixture(t);
  const timeout = String(100000 + crypto.randomInt(900000));
  const result = await runLocalBuild(fixture, {
    args: ["--skip-preflight", "--phase", "unit,integration"],
    environment: { TEST_TIMEOUT: timeout },
  });
  assert.equal(result.status, 0, result.stdout + result.stderr);
  assert.deepEqual(xcresultPasses(fixture), ["unit", "integration", "replay"]);
  const sleeps = () => execFileSync("ps", ["-axo", "pid=,ppid=,command="], { encoding: "utf8" })
    .split("\n").filter((line) => line.trim().endsWith(`/bin/sleep ${timeout}`));
  for (let i = 0; i < 50 && sleeps().length > 0; i++) await new Promise((r) => setTimeout(r, 100));
  assert.deepEqual(sleeps(), [], "a watchdog sleep outlived its pass");
});

test("a stuck pass is stopped by its watchdog once the pass's timeout has passed", async (t) => {
  const fixture = makeFixture(t);
  writeExecutable(path.join(fixture.binDir, "xcodebuild-fixture"), fs.readFileSync(path.join(fixture.binDir, "xcodebuild"), "utf8"));
  writeExecutable(path.join(fixture.binDir, "xcodebuild"), [
    "#!/bin/bash",
    'for arg in "$@"; do case "$arg" in *Parentodo-unit.xcresult) while :; do /bin/sleep 0.05; done ;; esac; done',
    'exec "$(dirname "$0")/xcodebuild-fixture" "$@"',
    "",
  ].join("\n"));
  const result = await runLocalBuild(fixture, {
    args: ["--skip-preflight", "--phase", "unit,integration"],
    environment: { TEST_TIMEOUT: "2" },
  });
  assert.equal(result.status, 1, result.stdout + result.stderr);
  assert.match(result.stdout, /TIMEOUT: unit tests stuck for 2s!/);
  assert.match(result.stdout, /unit tests FAILED/);
  assert.equal(leftovers(fixture), "", "the stuck xcodebuild outlived its pass");
});

// The EXIT trap stops every process of the run but the emulators, which cleanup_emulators stops in order afterwards.
test("the exit stop leaves the emulators it started to cleanup_emulators", async (t) => {
  const fixture = makeFixture(t);
  const emulatorLog = path.join(fixture.root, "emulator.log");
  fs.writeFileSync(path.join(fixture.root, "scripts", "dev", "emulator-lib.sh"), [
    'start_or_reuse_emulators() { ( exec /bin/sleep 300 ) > /dev/null 2>&1 & echo "$!" > "$EMU_PID_FILE"; _EMU_I_STARTED=true; }',
    "cleanup_emulators() {",
    '  local pid; pid="$(cat "$EMU_PID_FILE")"',
    '  case "$(ps -o stat= -p "$pid")" in ""|Z*) echo gone ;; *) echo running; kill "$pid" ;; esac >> "$EMULATOR_LOG"',
    "}",
    "emulators_running() { return 0; }",
    "emulator_probe() { return 0; }",
    "",
  ].join("\n"));
  const result = await runLocalBuild(fixture, {
    args: ["--skip-preflight", "--phase", "unit,integration"],
    environment: { EMU_PID_FILE: path.join(fixture.root, "emulator.pid"), EMULATOR_LOG: emulatorLog },
  });
  assert.equal(result.status, 0, result.stdout + result.stderr);
  assert.equal(fs.readFileSync(emulatorLog, "utf8"), "running\n");
});

runCases();
