// The fixture of the local-build.sh tests: a copy of the real script and its lib folder in a temp tree, with every tool
// it calls (xcodebuild, xcrun, xcodegen, npm, curl, build-slot.sh, sim-guard.sh, ...) replaced by a stub that logs its
// arguments. Shared by local-build.test.js and local-build-replay.test.js.
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { execFileSync, spawn } = require("node:child_process");
const crypto = require("node:crypto");
const { sealedEnv } = require("./lib/test-env");

const sourcePath = path.join(__dirname, "local-build.sh");
const testPassesPath = path.join(__dirname, "lib", "test-passes.sh");

// macOS checks a new executable file the first time it runs: about 35 ms on the M4 and more on an Intel Mac.
// Every fixture ran about 8 fresh stubs, so that check took most of each run. A fixture now hard-links each
// stub to one read-only file per content, and the check runs once per stub for the whole file. Read-only
// makes a write through a link throw instead of changing the stub for every later fixture.
const stubStore = fs.mkdtempSync(path.join(os.tmpdir(), "parentodo-local-build-stubs-"));
process.on("exit", () => fs.rmSync(stubStore, { recursive: true, force: true }));

function writeExecutable(filePath, contents) {
  const shared = path.join(stubStore, crypto.createHash("sha256").update(contents).digest("hex"));
  if (!fs.existsSync(shared)) fs.writeFileSync(shared, contents, { mode: 0o555 });
  fs.rmSync(filePath, { force: true });
  fs.linkSync(shared, filePath);
}

const REPLAY_SHARED_INPUTS = ["parentodo-ios/Parentodo", "parentodo-ios/ParentodoTests", "parentodo-ios/project.yml", "parentodo-ios/Parentodo.xctestplan"];
const replaySuitePath = (suite) => `parentodo-ios/ParentodoTests/${suite}.swift`;
// A file outside the module that only this suite's row lists.
const replayDataPath = (suite) => `docs/replay/${suite}.json`;

// A replay table with one row per suite; columns adds key=value columns to a suite's row.
function replayTable(suites, columns = {}) {
  const own = (suite) => columns[suite] ?? [];
  return suites.map((suite) => [suite, ...(own(suite).some((column) => column.startsWith("seconds=")) ? [] : ["seconds=60"]), ...own(suite), ...[...REPLAY_SHARED_INPUTS, replayDataPath(suite)].map((input) => `in=${input}`)].join(" ") + "\n").join("");
}

function writeReplaySuite(root, suite) {
  fs.mkdirSync(path.join(root, "parentodo-ios", "ParentodoTests"), { recursive: true });
  fs.writeFileSync(path.join(root, replaySuitePath(suite)), `struct ${suite} {}\n`);
  fs.mkdirSync(path.join(root, "docs", "replay"), { recursive: true });
  fs.writeFileSync(path.join(root, replayDataPath(suite)), "{}\n");
}

// Every process a fixture starts runs in a process group of its own. t.after stops each group (TERM, then KILL), so a
// test that throws or times out while a run still goes leaves nothing; it runs before the fixture's folder goes.
// t.after does not run when the test file's process ends by a signal (node --test sends it TERM when it is itself
// ended), so a reaper process outside the group stops the group once that process is gone. A run that outlived its
// test was the orphan of 2026-11-24: local-build.sh and its stuck fake xcodebuild, 4 h under pid 1.
const STOP_WAIT_MS = 2000;
const REAPER = 'while kill -0 "$1" 2>/dev/null; do kill -0 -- "-$2" 2>/dev/null || exit 0; /bin/sleep 0.5; done; ' +
  'kill -TERM -- "-$2" 2>/dev/null; /bin/sleep 2; kill -KILL -- "-$2" 2>/dev/null; exit 0';

const groupAlive = (pgid) => { try { process.kill(-pgid, 0); return true; } catch { return false; } };

async function stopGroup(pgid) {
  if (!groupAlive(pgid)) return;
  try { process.kill(-pgid, "SIGTERM"); } catch {}
  for (let waited = 0; waited < STOP_WAIT_MS && groupAlive(pgid); waited += 50) await new Promise((r) => setTimeout(r, 50));
  try { process.kill(-pgid, "SIGKILL"); } catch {}
}

function spawnInGroup(fixture, command, args, options = {}) {
  const child = spawn(command, args, { ...options, detached: true });
  if (child.pid === undefined) return child;
  fixture.groups.add(child.pid);
  spawn("/bin/bash", ["-c", REAPER, "fixture-reaper", String(process.pid), String(child.pid)], { detached: true, stdio: "ignore" }).unref();
  return child;
}

function makeFixture(t, { preflightContents, withPlist = true, withAudit = true } = {}) {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), "parentodo-local-build-"));
  const groups = new Set();
  t.after(() => Promise.all([...groups].map(stopGroup)));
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
  // One replay row with the real suite's name, and the files a row must list (replay-inputs.js checks them in a
  // fixture that is a git checkout).
  fs.copyFileSync(path.join(__dirname, "replay-inputs.js"), path.join(buildDir, "replay-inputs.js"));
  fs.writeFileSync(path.join(buildDir, "replay-suites.txt"), replayTable(["FormalStateGraphReplayTests"]));
  writeReplaySuite(root, "FormalStateGraphReplayTests");
  fs.mkdirSync(path.join(iosDir, "Parentodo", "Sources", "Models"), { recursive: true });
  fs.writeFileSync(path.join(iosDir, "Parentodo", "Sources", "Models", "Shift.swift"), "struct Shift {}\n");
  fs.writeFileSync(path.join(iosDir, "project.yml"), "name: Parentodo\n");
  fs.writeFileSync(path.join(iosDir, "Parentodo.xctestplan"), "{}\n");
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
  screen)
    if [ "$(cat "\$FAKE_APP_SCREEN")" = start ]; then
      echo "✅ [A11y Audit] 1/1 interactive elements have identifiers (100.0% coverage)"
      exit 0
    fi
    echo "⚠️  [A11y Audit] 9/35 interactive elements MISSING identifiers (74.3% coverage)"
    exit 7
    ;;
  homescreen)
    if [ "$n" -ge "\${AUDIT_STUB_APP_DRAWS_AT:-999}" ]; then
      echo "✅ [A11y Audit] 5/5 interactive elements have identifiers (100.0% coverage)"
      exit 0
    fi
    echo "⚠️  [A11y Audit] audit scanned another app (pid 94887), not com.2pac.parentodo.dev (pid 4242): the app has not drawn its first screen yet. Retry after it renders."
    exit 8
    ;;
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
  [ -z "\${XCODEBUILD_ENV_LOG:-}" ] || printf '%s %s\\n' "\${result_bundle##*/}" "$(env | grep '^TEST_RUNNER_' | sort | tr '\\n' ' ')" >> "$XCODEBUILD_ENV_LOG"
  case "$result_bundle" in *"\${XCODEBUILD_FAIL_BUNDLE:-no such bundle}"*) echo "stub: this pass fails"; exit 65 ;; esac
  case "$result_bundle" in *"\${XCODEBUILD_EDIT_BUNDLE:-no such bundle}"*) echo "// edited while the pass ran" >> "$XCODEBUILD_EDIT_FILE"; [ -z "\${XCODEBUILD_PRUNE_DIR:-}" ] || rm -rf "$XCODEBUILD_PRUNE_DIR" ;; esac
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
  [ -z "\${BUILD_EDIT_FILE:-}" ] || echo "// edited while the build ran" >> "$BUILD_EDIT_FILE"
  mkdir -p "$derived_data/Build/Products/Debug-iphonesimulator/Parentodo.app/PlugIns/Injected.xctest"
  : > "$derived_data/Build/Products/Parentodo_Parentodo_iphonesimulator26.1-arm64.xctestrun"
else
  printf 'final-app-build\\n'
  for app in "$derived_data/Build/Products/Debug-iphonesimulator/Parentodo.app" "$derived_data/Build/Products/Debug-iphoneos/Parentodo.app"; do
    mkdir -p "$app"
    case "\${BUILT_INFO_PLIST:-}" in
      none) ;;
      "") printf '%s\\n' '<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict/></plist>' > "$app/Info.plist" ;;
      *) cp "$BUILT_INFO_PLIST" "$app/Info.plist" ;;
    esac
    case "\${BUILT_APP_BINARY:-}" in
      none) ;;
      "") cp "${path.join(__dirname, "..", "verify", "fixtures", "privacy-binaries", "clean")}" "$app/Parentodo" ;;
      *) cp "$BUILT_APP_BINARY" "$app/Parentodo" ;;
    esac
  done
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
if [ "\${1:-} \${2:-}" = "simctl launch" ] && [ -n "\${FAKE_APP_SESSION:-}" ]; then
  if [[ " $* " == *" --resetAuth "* ]]; then rm -f "$FAKE_APP_SESSION"; fi
  if [ -f "$FAKE_APP_SESSION" ]; then echo signed-in > "$FAKE_APP_SCREEN"; else echo start > "$FAKE_APP_SCREEN"; fi
fi
if [ -n "\${FAKE_SIMCTL_JSON:-}" ] && [[ " $* " == *" --json "* ]]; then cat "$FAKE_SIMCTL_JSON"; exit 0; fi
# SIM_EXTRA_UDIDS: more simulators of the same runtime and device type, each under its own name, as in the M4 pool.
if [ "\${1:-} \${2:-} \${3:-} \${4:-}" = "simctl list devices --json" ]; then
  printf '{"devices":{"%s":[{"udid":"00000000-0000-0000-0000-000000000001","name":"iPhone Duo","deviceTypeIdentifier":"%s"}' \\
    "\${SIM_RUNTIME_STUB:-iOS 26.1}" "\${SIM_MODEL_STUB:-iPhone Duo}"
  n=1
  for extra in \${SIM_EXTRA_UDIDS:-}; do
    n=$((n + 1))
    printf ',{"udid":"%s","name":"iPhone Duo %s","deviceTypeIdentifier":"%s"}' "$extra" "$n" "\${SIM_EXTRA_MODEL:-\${SIM_MODEL_STUB:-iPhone Duo}}"
  done
  printf ']}}\\n'
  exit 0
fi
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
      case "\${5:-}" in *Parentodo-unit.xcresult) a=40 ;; *Parentodo-replay-*.xcresult) b=40 ;; esac
      # split-unmatched: the functions no longer add up to the file, so the gate falls back to per-file MAX.
      [ "$FAKE_COVERAGE_MODE" = split ] || total_a=49
      printf '{"targets":[{"name":"Parentodo.app","files":[{"path":"'"\${FAKE_COVERAGE_ROOT:-}"'/Sources/File.swift","coveredLines":%s,"executableLines":100,"functions":[{"name":"a()","lineNumber":1,"coveredLines":%s,"executableLines":%s},{"name":"b()","lineNumber":9,"coveredLines":%s,"executableLines":50}]}]}]}\\n' "$((a + b))" "$a" "$total_a" "$b" ;;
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
    groups,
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
const CLOSE_AFTER_EXIT_MS = 300000;

function localBuildEnv(fixture, options = {}) {
  const environment = sealedEnv({
    PATH: `${fixture.binDir}${path.delimiter}${process.env.PATH}`,
    PARENTODO_BUILD_NO_SLOT: "1",
    PARENTODO_BUILD_LOG: fixture.buildLog,
    XCODEBUILD_LOG: fixture.xcodebuildLog,
    XCRUN_LOG: fixture.xcrunLog,
    XCODEGEN_LOG: fixture.xcodegenLog,
    // Fake passes finish instantly; 1 s timed them out on a loaded build Mac.
    TEST_TIMEOUT: "300",
    TMPDIR: fixture.tmpDir,
    PARENTODO_UI_TEST_WAIT_SECONDS: "300",
    DEVELOPMENT_TEAM: "TESTTEAM",
    PARENTODO_SIMULATOR_ID: "00000000-0000-0000-0000-000000000001",
    UI_GATE_LOG: fixture.uiGateLog,
    FAKE_LOCAL_HOSTNAME: "",
    FAKE_SIMCTL_JSON: "",
    // No second simulator unless a case names one, so the machine's ~/.config/buildslot-sims never leaks in.
    PARENTODO_REPLAY_SIMULATOR_IDS: "",
    // Every replay run runs unless a case turns the cache on; a fixture that is a git checkout would skip a second one.
    PARENTODO_REPLAY_NO_CACHE: "1",
    ...options.environment,
  });
  if (options.callerPath === undefined) {
    delete environment.XCODEBUILD_DERIVED_DATA_PATH;
  } else {
    environment.XCODEBUILD_DERIVED_DATA_PATH = options.callerPath;
  }
  return environment;
}

function runLocalBuild(fixture, options = {}) {
  const environment = localBuildEnv(fixture, options);
  const child = spawnInGroup(
    fixture,
    options.bash ?? "bash",
    [fixture.localBuild, ...(options.args ?? ["--skip-preflight", "--skip-tests"])],
    { cwd: fixture.root, env: environment },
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

const xcresultPasses = (fixture) => xcodebuildCalls(fixture).flatMap((call) => [...call.matchAll(/-resultBundlePath \S*Parentodo-([\w-]+)\.xcresult/g)].map((m) => m[1]));

const SECOND_SIM = "22222222-2222-2222-2222-222222222222";
const THIRD_SIM = "33333333-3333-3333-3333-333333333333";
const FOURTH_SIM = "44444444-4444-4444-4444-444444444444";
const PRIMARY_SIM = "00000000-0000-0000-0000-000000000001";

// build-slot.sh acquire grants a slot unless the UDID is in REFUSE_SIMS; every call is logged. SECOND_SIM gets slot 7,
// THIRD_SIM slot 8 and FOURTH_SIM slot 9.
function stubReplaySlot(fixture) {
  const argvLog = path.join(fixture.root, "build-slot-argv.log");
  writeExecutable(path.join(fixture.root, "scripts", "build", "build-slot.sh"), [
    "#!/bin/bash",
    'printf "%s\\n" "$*" >> "$BUILD_SLOT_ARGV_LOG"',
    'if [ "$1" = acquire ]; then',
    '  case " ${REFUSE_SIMS:-} " in *" $3 "*) echo "build-slot: simulator $3 is already leased" >&2; exit 2 ;; esac',
    '  case "$3" in 3*) slot=8 ;; 4*) slot=9 ;; *) slot=7 ;; esac',
    '  printf "BUILD_SLOT=%s\\nPARENTODO_EMULATOR_PORT_OFFSET=70\\nPARENTODO_SIMULATOR_ID=%s\\nXCODEBUILD_DERIVED_DATA_PATH=/unused\\n" "$slot" "$3"',
    "fi",
    "exit 0",
    "",
  ].join("\n"));
  writeExecutable(path.join(fixture.root, "scripts", "build", "sim-guard.sh"),
    '#!/bin/bash\n[ "$1 $2" = "prepare ${SIM_PREPARE_FAIL_UDID:-none}" ] && { echo "[sim-guard] refusing to boot: 2 simulators already booted" >&2; exit 4; }\nexit 0\n');
  return argvLog;
}

const slotCalls = (argvLog) => (fs.existsSync(argvLog) ? fs.readFileSync(argvLog, "utf8").trim().split("\n").filter(Boolean) : []);
// The xcodebuild call that wrote Parentodo-<bundle>.xcresult; "replay" is the state graph replay run of the real table.
const REPLAY_BUNDLE = "replay-FormalStateGraphReplayTests";
const callFor = (fixture, bundle) => xcodebuildCalls(fixture).find((call) => call.includes(`Parentodo-${bundle === "replay" ? REPLAY_BUNDLE : bundle}.xcresult`));

module.exports = {
  writeExecutable, makeFixture, spawnInGroup, leftovers, localBuildEnv, runLocalBuild, xcodebuildCalls, passLog, xcresultPasses,
  SECOND_SIM, THIRD_SIM, FOURTH_SIM, PRIMARY_SIM, REPLAY_BUNDLE, stubReplaySlot, slotCalls, callFor,
  replayTable, writeReplaySuite,
};
