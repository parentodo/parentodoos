const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { sealedEnv } = require("./lib/test-env");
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
    'const [mode, arg] = process.argv.slice(2);',
    'const id = "00000000-0000-0000-0000-000000000001";',
    'if (process.env.SIM_SELECT_STUB_RC === "1" || (arg && arg !== id)) process.exit(2);',
    "console.log(id);",
    "",
  ].join("\n"));
  fs.copyFileSync(path.join(__dirname, "build-paths.sh"), path.join(buildDir, "build-paths.sh"));
  fs.copyFileSync(path.join(__dirname, "replay-suites.txt"), path.join(buildDir, "replay-suites.txt"));
  fs.writeFileSync(path.join(toolsDir, "validate-siri-artifact.js"),
    'if (process.env.ARTIFACT_GATE_STUB_RC === "1") { console.error("artifact rejected"); process.exit(1); }\n');
  for (const name of ["privacy-code-scan.js", "privacy-files.js"]) fs.copyFileSync(path.join(__dirname, "..", "verify", name), path.join(verifyDir, name));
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
    path.join(verifyDir, "run-checks.sh"),
    '#!/bin/bash\n[ "$*" = "--all --only 50-functions-tests" ] || { echo "unexpected run-checks.sh $*"; exit 2; }\nexit "${PARENTODO_FUNCTIONS_TEST_STUB_RC:-0}"\n',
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
  case "\${SKIP_XCRESULT_LABEL:-}" in
    unit) if [[ "$result_bundle" == *Parentodo-unit.xcresult ]]; then exit 0; fi ;;
    integration) if [[ "$result_bundle" == *Parentodo-integration.xcresult ]]; then exit 0; fi ;;
  esac
  mkdir -p "$result_bundle"
  printf 'test-pass:%s\\n' "$result_bundle"
  printf 'Executed 1 test, with 0 failures (0 unexpected)\\n'
  [ -z "$derived_data" ] || mkdir -p "$derived_data/Build/Products/Debug-iphonesimulator/Parentodo.app/PlugIns/Injected.xctest"
elif [ "$mode" = build-for-testing ]; then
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
  // The Firestore wipe DELETE answers with the next code in FAKE_FIRESTORE_WIPE_CODES (the last one repeats)
  // and honours -w '%{http_code}' and -f like real curl. Every other request succeeds silently.
  writeExecutable(
    path.join(binDir, "curl"),
    `#!/bin/bash
case "$*" in
  *"DELETE"*"/databases/"*) ;;
  *) exit 0 ;;
esac
counter="$FAKE_CURL_STATE/firestore-wipe-count"
n=$(( $(cat "$counter" 2>/dev/null || echo 0) + 1 ))
echo "$n" > "$counter"
IFS=, read -r -a codes <<< "\${FAKE_FIRESTORE_WIPE_CODES:-200}"
index=$(( n <= \${#codes[@]} ? n - 1 : \${#codes[@]} - 1 ))
code="\${codes[$index]}"
for arg in "$@"; do
  if [ "$arg" = "%{http_code}" ]; then printf '%s' "$code"; fi
done
if [ "$code" -ge 400 ]; then
  for arg in "$@"; do
    case "$arg" in -f|-f*) echo "curl: (22) The requested URL returned error: $code" >&2; exit 22 ;; esac
  done
fi
exit 0
`,
  );
  // The M4 is recognised by its LocalHostName (lib/m4-simulator.sh); these cases run as another Mac.
  writeExecutable(path.join(binDir, "scutil"), '#!/bin/bash\n[ "$*" = "--get LocalHostName" ] && echo Test-Mac\n');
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
    localBuild: path.join(buildDir, "local-build.sh"),
    tmpDir: path.join(root, "tmp"),
    xcodebuildLog: path.join(root, "xcodebuild.log"),
    xcrunLog: path.join(root, "xcrun.log"),
    xcodegenLog: path.join(root, "xcodegen.log"),
    curlState: root,
    buildLog: path.join(root, "build.log"),
  };
}

function runLocalBuild(fixture, options = {}) {
  const environment = sealedEnv({
    PATH: `${fixture.binDir}${path.delimiter}${process.env.PATH}`,
    PARENTODO_BUILD_NO_SLOT: "1",
    PARENTODO_BUILD_LOG: fixture.buildLog,
    XCODEBUILD_LOG: fixture.xcodebuildLog,
    XCRUN_LOG: fixture.xcrunLog,
    XCODEGEN_LOG: fixture.xcodegenLog,
    FAKE_CURL_STATE: fixture.curlState,
    TEST_TIMEOUT: "300",
    TMPDIR: fixture.tmpDir,
    PARENTODO_UI_TEST_WAIT_SECONDS: "300",
    DEVELOPMENT_TEAM: "TESTTEAM",
    PARENTODO_SIMULATOR_ID: "00000000-0000-0000-0000-000000000001",
    PARENTODO_REPLAY_SIMULATOR_IDS: "",
    ...options.environment,
  });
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
    path.join(fixture.root, "scripts", "build", "build-slot.sh"),
    '#!/bin/bash\nprintf "%s\\n" "$*" >> "$BUILD_SLOT_ARGV_LOG"\nexit 0\n',
  );
  return argvLog;
}

test("the UI pass runs on its own scheme at a non-zero emulator offset", (t) => {
  const fixture = makeFixture(t);
  const result = runLocalBuild(fixture, { args: ["--skip-preflight"], environment: { EMU_PORT_OFFSET: "80" } });
  assert.equal(result.status, 0, result.stdout + result.stderr);
  const calls = xcodebuildCalls(fixture);
  // build-for-testing, the unit and integration passes, one pass per replay-suites.txt row (FormalStateGraphReplayTests,
  // FormalSyncGraphReplayTests), the UI pass, and the app build.
  assert.equal(calls.length, 7, calls.join("\n"));
  assert.match(calls[5], /-scheme ParentodoUITests/);
  assert.doesNotMatch(calls[5], /-testPlan Parentodo/);
  assert.match(calls[5], /PARENTODO_EMULATOR_PORT_OFFSET=80/);
  assert.match(calls[0], /^build-for-testing .*-scheme Parentodo -testPlan Parentodo/);
  assert.match(calls[0], /PARENTODO_EMULATOR_PORT_OFFSET=80/, "the test passes run products built for another offset");
});

function firestoreWipeAttempts(fixture) {
  const counter = path.join(fixture.curlState, "firestore-wipe-count");
  return fs.existsSync(counter) ? Number(fs.readFileSync(counter, "utf8").trim()) : 0;
}

// A listen target left by an integration host that already exited makes the emulator's clearData answer 499
// CANCELLED once; the emulator drops that target, and the next wipe succeeds.
test("a Firestore wipe that the emulator cancels once is retried before the UI pass", (t) => {
  const fixture = makeFixture(t);
  const result = runLocalBuild(fixture, {
    args: ["--skip-preflight"],
    environment: { FAKE_FIRESTORE_WIPE_CODES: "499,200" },
  });
  assert.equal(result.status, 0, result.stdout + result.stderr);
  assert.equal(firestoreWipeAttempts(fixture), 2);
  assert.match(result.stdout, /Emulator wiped/);
  assert.match(xcodebuildCalls(fixture)[5], /-scheme ParentodoUITests/);
});

test("a Firestore wipe that the emulator keeps cancelling stops the build before the UI pass", (t) => {
  const fixture = makeFixture(t);
  const result = runLocalBuild(fixture, {
    args: ["--skip-preflight"],
    environment: { FAKE_FIRESTORE_WIPE_CODES: "499" },
  });
  assert.notEqual(result.status, 0);
  assert.equal(firestoreWipeAttempts(fixture), 3);
  assert.match(result.stdout, /Failed to wipe Firestore emulator/);
  assert.ok(xcodebuildCalls(fixture).every((call) => !call.includes("-scheme ParentodoUITests")), "the UI pass ran after a failed wipe");
  // build-for-testing, the unit and integration passes and the two replay-suites.txt rows; no UI pass, no app build.
  assert.equal(xcodebuildCalls(fixture).length, 5);
});

test("a Firestore wipe that fails with another status is not retried", (t) => {
  const fixture = makeFixture(t);
  const result = runLocalBuild(fixture, {
    args: ["--skip-preflight"],
    environment: { FAKE_FIRESTORE_WIPE_CODES: "500,200" },
  });
  assert.notEqual(result.status, 0);
  assert.equal(firestoreWipeAttempts(fixture), 1);
  assert.match(result.stdout, /Failed to wipe Firestore emulator/);
  // build-for-testing, the unit and integration passes and the two replay-suites.txt rows; no UI pass, no app build.
  assert.equal(xcodebuildCalls(fixture).length, 5);
});

function runEmulatorLib(t, { mode = "reuse", runningOffset = 0, desiredOffset = 0, environment = {} } = {}) {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), "parentodo-emulator-reuse-"));
  // emulator-lib.sh keeps its state in /tmp/parentodo-emulators-<repo dir name>, so a fixed name let two concurrent
  // runs of this file (two lanes' preflights) overwrite each other's pid and offset files.
  const repoName = `repo-${path.basename(root)}`;
  t.after(() => {
    fs.rmSync(root, { recursive: true, force: true });
    for (const name of fs.readdirSync("/tmp")) {
      if (name.startsWith(`parentodo-emulators-${repoName}`)) fs.rmSync(path.join("/tmp", name), { recursive: true, force: true });
    }
  });
  const repo = path.join(root, repoName);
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
if [ "$MODE" = "start" ]; then
  # A fresh start: the fake firebase writes the env it got, and that file is the "running" signal.
  emulators_running() { [ -s "$FAKE_FIREBASE_ENV_OUT" ]; }
  emulator_pid_is_owned() { return 0; }
  emulator_rules_enforced() { return 0; }
  clean_stale_emulator_state() { :; }
  _emu_write_config() { return 0; }
  _emu_ensure_function_deps() { :; }
  acquire_emulator_lock() { return 0; }
  release_emulator_lock() { :; }
  _emu_config_identity() { printf 'test-config'; }
  start_or_reuse_emulators "$REPO"
  kill "$(cat "$EMU_PID_FILE")" 2>/dev/null || true
  exit 0
fi
if [ "$MODE" = "partial" ]; then
  emulators_running() { return 1; }
  stop_emulator_pid() { printf 'STOP %s\n' "$1"; }
  _emu_write_config() { return 1; }
else
  emulators_running() { return 0; }
fi
emulator_pid_is_owned() { return 0; }
emulator_rules_enforced() { printf 'RULES_PROBE\\n'; return "\${RULES_PROBE_RC:-0}"; }
_emu_config_identity() { printf 'test-config'; }
acquire_emulator_lock() { return 0; }
release_emulator_lock() { :; }
printf '%s\\n' "$$" > "$EMU_PID_FILE"
printf '%s\\n' "$RUNNING_OFFSET" > "$EMU_STATE_DIR/offset"
printf '%s\\n' "$REPO" > "$EMU_REPO_FILE"
_emu_config_identity > "$EMU_CONFIG_FILE"
start_or_reuse_emulators "$REPO"
`, { mode: 0o755 });
  const env = sealedEnv();
  delete env.PARENTODO_EMULATOR_PORT_OFFSET;
  Object.assign(env, environment, { PARENTODO_EMULATOR_LEASE_DIR: root });
  // The lsof stub goes first on any caller PATH: without it the start runs the real lsof, and a suite another worktree
  // runs on the default ports fails the start ("Refusing to terminate unverified emulator port holders").
  env.PATH = `${binDir}${path.delimiter}${env.PATH}`;
  return spawnSync(
    "bash",
    [harness, path.join(__dirname, "..", "dev", "emulator-lib.sh"), repo, mode, String(runningOffset), String(desiredOffset)],
    { encoding: "utf8", env },
  );
}

function startedEmulatorEnv(t, environment) {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), "parentodo-emulator-env-"));
  t.after(() => fs.rmSync(root, { recursive: true, force: true }));
  const out = path.join(root, "firebase-env");
  const binDir = path.join(root, "bin");
  fs.mkdirSync(binDir);
  writeExecutable(path.join(binDir, "firebase"), [
    "#!/bin/bash",
    'printf "FUNCTIONS_DISCOVERY_TIMEOUT=%s\\n" "${FUNCTIONS_DISCOVERY_TIMEOUT-unset}" > "$FAKE_FIREBASE_ENV_OUT.tmp"',
    'mv "$FAKE_FIREBASE_ENV_OUT.tmp" "$FAKE_FIREBASE_ENV_OUT"',
    "while :; do /bin/sleep 1; done",
    "",
  ].join("\n"));
  const result = runEmulatorLib(t, {
    mode: "start",
    environment: { ...environment, FAKE_FIREBASE_ENV_OUT: out, PATH: `${binDir}${path.delimiter}${process.env.PATH}` },
  });
  assert.equal(result.status, 0, result.stdout + result.stderr);
  return fs.readFileSync(out, "utf8").trim();
}

// firebase-tools gives a new function worker FUNCTIONS_DISCOVERY_TIMEOUT s (default 30) to load and then leaves the
// request with no response; train 1 and the iOS integration pass hung on "Failed to load function." under load.
test("every emulator start gives a cold function worker 450 s to load", (t) => {
  assert.equal(startedEmulatorEnv(t, {}), "FUNCTIONS_DISCOVERY_TIMEOUT=450");
  assert.equal(startedEmulatorEnv(t, { FUNCTIONS_DISCOVERY_TIMEOUT: "100" }), "FUNCTIONS_DISCOVERY_TIMEOUT=450");
});

test("a caller's larger function load limit reaches the emulator unchanged", (t) => {
  assert.equal(startedEmulatorEnv(t, { FUNCTIONS_DISCOVERY_TIMEOUT: "900" }), "FUNCTIONS_DISCOVERY_TIMEOUT=900");
});

test("emulator reuse accepts a running suite at the run's port offset", (t) => {
  const result = runEmulatorLib(t, { runningOffset: 10, desiredOffset: 10 });
  assert.equal(result.status, 0, result.stdout + result.stderr);
  assert.match(result.stdout, /reusing verified suite/);
});

// A suite started before the lib loaded Rules has the same repo and config identity, so only the probe tells it apart.
test("emulator reuse refuses a running suite that does not enforce firestore.rules", (t) => {
  const result = runEmulatorLib(t, { runningOffset: 10, desiredOffset: 10, environment: { RULES_PROBE_RC: "1" } });
  assert.notEqual(result.status, 0, result.stdout + result.stderr);
  assert.match(result.stdout, /RULES_PROBE/);
  assert.doesNotMatch(result.stdout, /reusing verified suite/);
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

test("emulator start refuses to stop another slot's running suite at a different offset", (t) => {
  const result = runEmulatorLib(t, { mode: "partial", runningOffset: 10, desiredOffset: 20 });
  assert.notEqual(result.status, 0, result.stdout + result.stderr);
  assert.match(result.stdout, /Refusing to stop the running emulator suite/);
  assert.match(result.stdout, /port offset 10/);
  assert.match(result.stdout, /needs offset 20/);
  assert.match(result.stdout, /scripts\/local-dev\.sh --stop/);
  assert.doesNotMatch(result.stdout, /STOP /);
  assert.doesNotMatch(result.stdout, /Stopping verified partial emulator suite/);
});

test("emulator start stops a partial suite that uses the run's own offset", (t) => {
  const result = runEmulatorLib(t, { mode: "partial", runningOffset: 10, desiredOffset: 10 });
  assert.notEqual(result.status, 0, result.stdout + result.stderr);
  assert.match(result.stdout, /Stopping verified partial emulator suite/);
  assert.match(result.stdout, /STOP /);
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
  assert.equal(calls.length, 7, calls.join("\n"));
  assert.match(calls[5], /-scheme ParentodoUITests/);
  assert.match(calls[5], /PARENTODO_EMULATOR_PORT_OFFSET=0/);
  assert.match(calls[0], /^build-for-testing .*-scheme Parentodo -testPlan Parentodo/);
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

