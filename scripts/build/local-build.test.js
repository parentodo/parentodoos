const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { sealedEnv } = require("./lib/test-env");
const { execFileSync } = require("node:child_process");
const crypto = require("node:crypto");
const { once } = require("node:events");
const nodeTest = require("node:test");
const { parallelCases } = require("./lib/parallel-cases");
const { parseTable } = require("./replay-inputs");

const sourcePath = path.join(__dirname, "local-build.sh");
const testPassesPath = path.join(__dirname, "lib", "test-passes.sh");
const source = fs.readFileSync(sourcePath, "utf8");
const testPasses = fs.existsSync(testPassesPath) ? fs.readFileSync(testPassesPath, "utf8") : "";
const fullSource = [source, testPasses, ...["test-pass.sh", "coverage-gate.sh", "replay-pass.sh", "background-jobs.sh"]
  .map((name) => fs.readFileSync(path.join(__dirname, "lib", name), "utf8"))].join("\n");

const {
  writeExecutable, makeFixture, spawnInGroup, leftovers, runLocalBuild, xcodebuildCalls, passLog, xcresultPasses,
  SECOND_SIM, PRIMARY_SIM, REPLAY_BUNDLE, stubReplaySlot, slotCalls, callFor, replayTable, writeReplaySuite,
} = require("./local-build.fixture");

// Each case runs the real local-build.sh, often several times: 125 runs of 0.4 s (M4) to 0.9 s (opti) took
// 51 s and 111 s one after another, near the 120 s preflight limit per file. Every case has its own fixture,
// TMPDIR, logs and lock folder, so the cases run 4 at a time inside one describe at the end of this file.
const { test, run: runCases } = parallelCases(nodeTest, "local-build.sh", 4);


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

// A fresh worktree has no plist; local-build found that only after build-slot.sh run had waited for a slot (2026-11-26).
test("local-build refuses a missing Firebase plist before it waits for a build slot", async (t) => {
  const fixture = makeFixture(t, { withPlist: false });
  const argvLog = stubReplaySlot(fixture);
  const result = await runLocalBuild(fixture, { args: ["--skip-preflight"], environment: { PARENTODO_BUILD_NO_SLOT: "", BUILD_SLOT_ARGV_LOG: argvLog } });
  assert.notEqual(result.status, 0);
  assert.match(result.stdout + result.stderr, /missing .*GoogleService-Info\.plist/);
  assert.deepEqual(slotCalls(argvLog), [], "local-build asked build-slot.sh for a slot first");
});

// --clean-only builds nothing; the plist check before the slot wait refused it in a fresh worktree (review of 4f47cdc9).
test("local-build --clean-only cleans without the Firebase plist", async (t) => {
  const fixture = makeFixture(t, { withPlist: false });
  const cleaned = path.join(fixture.root, "cleaned");
  writeExecutable(path.join(fixture.root, "scripts", "build", "clean-derived-data.sh"), `#!/bin/bash\n: > '${cleaned}'\n`);
  const result = await runLocalBuild(fixture, { args: ["--clean-only", "--skip-preflight"] });
  assert.equal(result.status, 0, result.stdout + result.stderr);
  assert.ok(fs.existsSync(cleaned), "clean-derived-data.sh did not run");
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
  for (const [pass, bundle] of [["unit", "unit"], [REPLAY_BUNDLE, REPLAY_BUNDLE], ["integration", "integration"], ["ui", "ui"]]) {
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
  assert.doesNotMatch(commands, /simctl terminate/);
  assert.equal((commands.match(/simctl launch /g) ?? []).length, 1);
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
  assert.equal((commands.match(/simctl launch /g) ?? []).length, 1);
});

test("local-build launches the app signed out, so a session an earlier test pass left cannot change the scanned screen", async (t) => {
  const fixture = makeFixture(t, { withAudit: true });
  const stub = auditStubPaths(fixture);
  const session = path.join(fixture.root, "leftover-session");
  fs.writeFileSync(session, "uid-from-integration-tests\n");
  const result = await runLocalBuild(fixture, {
    environment: {
      AUDIT_STUB_COUNTER: stub.counter,
      AUDIT_STUB_LOG: stub.log,
      AUDIT_STUB_MODE: "screen",
      FAKE_APP_SESSION: session,
      FAKE_APP_SCREEN: path.join(fixture.root, "app-screen"),
    },
  });
  assert.equal(result.status, 0, result.stdout + result.stderr);
  assert.doesNotMatch(result.stdout, /MISSING identifiers/);
  const launches = fs.readFileSync(fixture.xcrunLog, "utf8").split("\n").filter((line) => line.startsWith("simctl launch "));
  assert.ok(launches.length > 0);
  for (const launch of launches) assert.match(launch, / --resetAuth\b/, launch);
});

test("local-build scans again while the home screen owns the tree and scores the app once it draws", async (t) => {
  const fixture = makeFixture(t, { withAudit: true });
  const stub = auditStubPaths(fixture);
  const result = await runLocalBuild(fixture, {
    environment: {
      AUDIT_STUB_COUNTER: stub.counter,
      AUDIT_STUB_LOG: stub.log,
      AUDIT_STUB_MODE: "homescreen",
      AUDIT_STUB_APP_DRAWS_AT: "3",
    },
  });
  assert.equal(result.status, 0, result.stdout + result.stderr);
  assert.equal(auditInvocations(fixture), 3);
  assert.match(result.stdout, /interactive elements have identifiers/);
  assert.doesNotMatch(result.stdout + result.stderr, /missing accessibilityIdentifier/);
});

test("local-build never blames the app for a home screen that stays in front", async (t) => {
  const fixture = makeFixture(t, { withAudit: true });
  const stub = auditStubPaths(fixture);
  const result = await runLocalBuild(fixture, {
    environment: {
      AUDIT_STUB_COUNTER: stub.counter,
      AUDIT_STUB_LOG: stub.log,
      AUDIT_STUB_MODE: "homescreen",
      PARENTODO_AUDIT_ATTEMPTS: "3",
    },
  });
  assert.notEqual(result.status, 0);
  assert.equal(auditInvocations(fixture), 3);
  assert.match(result.stdout + result.stderr, /never saw the app's own drawn screen in 3 scans \(last exit 8\)/);
  assert.doesNotMatch(result.stdout + result.stderr, /missing accessibilityIdentifier/);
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
    environment: {
      AUDIT_STUB_COUNTER: stub.counter,
      AUDIT_STUB_LOG: stub.log,
      AUDIT_STUB_MODE: "empty",
      PARENTODO_AUDIT_ATTEMPTS: "3",
    },
  });
  assert.notEqual(result.status, 0);
  assert.match(result.stdout + result.stderr, /never saw the app's own drawn screen in 3 scans \(last exit 5\)/);
  assert.match(result.stdout + result.stderr, /the app did not draw its UI/);
  assert.equal(auditInvocations(fixture), 3);
  const commands = fs.readFileSync(fixture.xcrunLog, "utf8");
  assert.equal((commands.match(/simctl launch /g) ?? []).length, 1);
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
  const holder = spawnInGroup(fixture, "bash", ["-c",
    `source '${lib}'; ui_test_lock_acquire '${udid}' holder; echo READY; read -r _ < '${fifo}'; ui_test_lock_release '${udid}'`,
  ], { env: sealedEnv({ TMPDIR: fixture.tmpDir }), stdio: ["ignore", "pipe", "pipe"] });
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

test("--formal-checked-by-gate without --gate is refused before taking a build slot, in either flag order", async (t) => {
  const fixture = makeFixture(t);
  const argvLog = stubBuildSlot(fixture);
  const environment = { PARENTODO_BUILD_NO_SLOT: "", BUILD_SLOT: "", BUILD_SLOT_ARGV_LOG: argvLog };
  const alone = await runLocalBuild(fixture, { args: ["--formal-checked-by-gate", "--phase", "unit"], environment });
  assert.equal(alone.status, 1, alone.stdout + alone.stderr);
  assert.match(alone.stderr, /ERROR: --formal-checked-by-gate needs --gate/);
  assert.equal(fs.existsSync(argvLog), false, "a build slot was taken for a refused --formal-checked-by-gate");
  const withGate = await runLocalBuild(fixture, { args: ["--formal-checked-by-gate", "--gate", "--phase", "unit,bogus"], environment });
  assert.doesNotMatch(withGate.stderr, /--formal-checked-by-gate needs --gate/, "with --gate the flag is accepted, before or after it");
  assert.match(withGate.stderr, /unknown phase 'bogus'/);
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
  assert.deepEqual(xcresultPasses(fixture), ["unit", "integration", REPLAY_BUNDLE]);
  assert.match(result.stdout, /Coverage check passed/);
  assert.doesNotMatch(fs.readFileSync(fixture.buildLog, "utf8"), /final-app-build/);
  assert.deepEqual(gateLog(fixture), [], "the viewer was probed although UI was not in scope");
});

const ANCHOR = "FormalAnchorGraphReplayRest";
const ANCHOR_OFF_LINE = "ANCHOR REPLAY PASS OFF (owner 2026-11-26, v1 without Guides): turn on with GATE_ANCHOR_REPLAY_PASS=on in scripts/build/local-build.sh";
// The anchor pass switch in the fixture's copy of local-build.sh.
const setAnchorPass = (fixture, value) => fs.writeFileSync(fixture.localBuild,
  fs.readFileSync(fixture.localBuild, "utf8").replace(/^GATE_ANCHOR_REPLAY_PASS=off$/m, "GATE_ANCHOR_REPLAY_PASS=" + value));
// The real anchor row's columns (build/replay-suites.txt), beside the fixture's state graph row.
function addAnchorRow(fixture) {
  fs.appendFileSync(path.join(fixture.root, "scripts", "build", "replay-suites.txt"), replayTable([ANCHOR], { [ANCHOR]: [
    "suite=FormalAnchorGraphReplayTests", "unit=keep", "merge-gate=only", "timeout=13500/30000", "env=TEST_RUNNER_PARENTODO_ANCHOR_REPLAY=rest",
  ] }));
  writeReplaySuite(fixture.root, ANCHOR);
}

test("--gate runs the merge-gate=only replay row of the anchor shards; without it that row does not run", async (t) => {
  const run = async (args) => {
    const fixture = makeFixture(t);
    setAnchorPass(fixture, "on");
    addAnchorRow(fixture);
    const envLog = path.join(fixture.root, "xcodebuild-env.log");
    const result = await runLocalBuild(fixture, {
      args: ["--skip-preflight", ...args, "--phase", "unit"],
      environment: { XCODEBUILD_ENV_LOG: envLog, TEST_TIMEOUT: undefined, PARENTODO_CPU_ARCH: "arm64" },
    });
    assert.equal(result.status, 0, result.stdout + result.stderr);
    const flags = Object.fromEntries(fs.readFileSync(envLog, "utf8").trim().split("\n")
      .map((line) => [line.split(" ")[0].replace(/^Parentodo-|\.xcresult$/g, ""), /TEST_RUNNER_PARENTODO_ANCHOR_REPLAY=(\S+)/.exec(line)?.[1] ?? "unset"]));
    return { result, fixture, flags };
  };
  const gate = await run(["--gate"]);
  const passes = xcresultPasses(gate.fixture);
  assert.deepEqual(passes.filter((p) => !p.startsWith("replay-")), ["unit"], "no separate anchor pass any more");
  assert.ok(passes.includes(REPLAY_BUNDLE), "--gate must not drop the other replay runs");
  assert.ok(passes.includes("replay-" + ANCHOR), "--gate runs the anchor row");
  assert.deepEqual(Object.entries(gate.flags).filter(([, v]) => v !== "unset"), [["replay-" + ANCHOR, "rest"]], "only the anchor row's run may see the rest-of-shards flag");
  const anchor = callFor(gate.fixture, "replay-" + ANCHOR);
  assert.match(anchor, /-only-testing:ParentodoTests\/FormalAnchorGraphReplayTests/);
  assert.match(anchor, /-parallel-testing-enabled NO/);
  assert.match(anchor, /-enableCodeCoverage YES/, "the anchor run must reuse the unit pass's coverage build");
  assert.doesNotMatch(callFor(gate.fixture, "unit"), /FormalAnchorGraphReplayTests/, "unit=keep: the unit pass keeps its every-16th anchor shards");
  assert.match(gate.result.stdout, new RegExp("Running replay-" + ANCHOR + " tests on \\S+ \\(timeout: 13500s,"));
  assert.ok(!(gate.result.stdout + gate.result.stderr).includes(ANCHOR_OFF_LINE), "an on switch prints no off line");
  const plain = await run([]);
  assert.deepEqual(xcresultPasses(plain.fixture).filter((p) => !p.startsWith("replay-")), ["unit"]);
  assert.ok(!xcresultPasses(plain.fixture).includes("replay-" + ANCHOR), "a lane build leaves the merge-gate row out");
  assert.deepEqual(Object.values(plain.flags).filter((v) => v !== "unset"), []);
});

test("the anchor pass is off by owner order: --gate runs no anchor pass and says so, at the start and at pass 1b", async (t) => {
  assert.match(fs.readFileSync(path.join(__dirname, "local-build.sh"), "utf8"), /^GATE_ANCHOR_REPLAY_PASS=off$/m,
    "owner order 2026-11-26: the switch stays off until the owner turns it on");
  // Pass 1b is the anchor row's place in the replay table: off, the table loads no anchor run and says so.
  const fixture = makeFixture(t);
  addAnchorRow(fixture);
  const result = await runLocalBuild(fixture, { args: ["--skip-preflight", "--gate", "--phase", "unit"] });
  assert.equal(result.status, 0, result.stdout + result.stderr);
  assert.deepEqual(xcresultPasses(fixture).filter((p) => !p.startsWith("replay-")), ["unit"]);
  assert.ok(!xcresultPasses(fixture).includes("replay-" + ANCHOR), "an off switch runs no anchor row");
  assert.equal(result.stdout.split("\n").filter((line) => line.endsWith(ANCHOR_OFF_LINE)).length, 2, result.stdout);
  assert.doesNotMatch(callFor(fixture, "unit"), /FormalAnchorGraphReplayTests/, "the unit pass keeps its every-16th anchor shards");
  const plain = await runLocalBuild(makeFixture(t), { args: ["--skip-preflight", "--phase", "unit"] });
  assert.ok(!plain.stdout.includes(ANCHOR_OFF_LINE), "a lane build is not the gate and prints no off line");
  const bad = makeFixture(t);
  setAnchorPass(bad, "maybe");
  const refused = await runLocalBuild(bad, { args: ["--skip-preflight", "--gate", "--phase", "unit"] });
  assert.equal(refused.status, 1);
  assert.match(refused.stderr + refused.stdout, /GATE_ANCHOR_REPLAY_PASS=maybe .* is not on or off/);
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

test("--phase app refuses a built Info.plist that asks for tracking", async (t) => {
  const fixture = makeFixture(t);
  const plist = path.join(fixture.root, "Tracking-Info.plist");
  fs.writeFileSync(plist, '<?xml version="1.0" encoding="UTF-8"?>\n<plist version="1.0"><dict><key>NSUserTrackingUsageDescription</key><string>ads</string></dict></plist>\n');
  const result = await runLocalBuild(fixture, { args: ["--skip-preflight", "--phase", "app"], environment: { BUILT_INFO_PLIST: plist } });
  const out = result.stdout + result.stderr;
  assert.notEqual(result.status, 0, out);
  assert.match(out, /Parentodo\.app\/Info\.plist: NSUserTrackingUsageDescription/);
  assert.doesNotMatch(out, /App running in simulator/, "the app was launched after the privacy check failed");
});

test("--device refuses a built Info.plist that asks for tracking before it installs", async (t) => {
  const fixture = makeFixture(t);
  fs.writeFileSync(path.join(fixture.iosDir, ".env"), "DEVELOPMENT_TEAM=TESTTEAM\n");
  const plist = path.join(fixture.root, "Tracking-Info.plist");
  fs.writeFileSync(plist, '<?xml version="1.0" encoding="UTF-8"?>\n<plist version="1.0"><dict><key>NSUserTrackingUsageDescription</key><string>ads</string></dict></plist>\n');
  const result = await runLocalBuild(fixture, { args: ["--skip-preflight", "--device", "--phase", "app"], environment: { BUILT_INFO_PLIST: plist } });
  const out = result.stdout + result.stderr;
  assert.notEqual(result.status, 0, out);
  assert.match(out, /Debug-iphoneos\/Parentodo\.app\/Info\.plist: NSUserTrackingUsageDescription/);
  const commands = fs.existsSync(fixture.xcrunLog) ? fs.readFileSync(fixture.xcrunLog, "utf8") : "";
  assert.doesNotMatch(commands, /devicectl device install/, "the app was installed after the privacy check failed");
});

test("in the merge gate a build that left no Info.plist fails, and outside it that is a note", async (t) => {
  const gate = await runLocalBuild(makeFixture(t), { args: ["--skip-preflight", "--gate", "--phase", "app"], environment: { BUILT_INFO_PLIST: "none" } });
  assert.notEqual(gate.status, 0, gate.stdout + gate.stderr);
  assert.match(gate.stdout + gate.stderr, /FAIL: no built Info\.plist at \S+Parentodo\.app\/Info\.plist/);
  const lane = await runLocalBuild(makeFixture(t), { args: ["--skip-preflight", "--phase", "app"], environment: { BUILT_INFO_PLIST: "none" } });
  assert.equal(lane.status, 0, lane.stdout + lane.stderr);
  assert.match(lane.stdout + lane.stderr, /note: no built Info\.plist at \S+Parentodo\.app\/Info\.plist/);
});

const LOCATION_BINARY = path.join(__dirname, "..", "verify", "fixtures", "privacy-binaries", "loc-link.dylib");

test("--phase app refuses a built app binary that links CoreLocation", async (t) => {
  const fixture = makeFixture(t);
  const result = await runLocalBuild(fixture, { args: ["--skip-preflight", "--phase", "app"], environment: { BUILT_APP_BINARY: LOCATION_BINARY } });
  const out = result.stdout + result.stderr;
  assert.notEqual(result.status, 0, out);
  assert.match(out, /Debug-iphonesimulator\/Parentodo\.app\/Parentodo: otool -L: \/System\/Library\/Frameworks\/CoreLocation\.framework/);
  assert.doesNotMatch(out, /App running in simulator/, "the app was launched after the privacy check failed");
});

test("--device refuses a built app binary that links CoreLocation before it installs", async (t) => {
  const fixture = makeFixture(t);
  fs.writeFileSync(path.join(fixture.iosDir, ".env"), "DEVELOPMENT_TEAM=TESTTEAM\n");
  const result = await runLocalBuild(fixture, { args: ["--skip-preflight", "--device", "--phase", "app"], environment: { BUILT_APP_BINARY: LOCATION_BINARY } });
  const out = result.stdout + result.stderr;
  assert.notEqual(result.status, 0, out);
  assert.match(out, /Debug-iphoneos\/Parentodo\.app\/Parentodo: otool -L: \/System\/Library\/Frameworks\/CoreLocation\.framework/);
  const commands = fs.existsSync(fixture.xcrunLog) ? fs.readFileSync(fixture.xcrunLog, "utf8") : "";
  assert.doesNotMatch(commands, /devicectl device install/, "the app was installed after the privacy check failed");
});

test("in the merge gate a build that left no app binary fails, and outside it that is a note", async (t) => {
  const gate = await runLocalBuild(makeFixture(t), { args: ["--skip-preflight", "--gate", "--phase", "app"], environment: { BUILT_APP_BINARY: "none" } });
  assert.notEqual(gate.status, 0, gate.stdout + gate.stderr);
  assert.match(gate.stdout + gate.stderr, /FAIL: no app binary at \S+Parentodo\.app\/Parentodo/);
  const lane = await runLocalBuild(makeFixture(t), { args: ["--skip-preflight", "--phase", "app"], environment: { BUILT_APP_BINARY: "none" } });
  assert.equal(lane.status, 0, lane.stdout + lane.stderr);
  assert.match(lane.stdout + lane.stderr, /note: no app binary at \S+Parentodo\.app\/Parentodo/);
});

test("in the merge gate DEVELOPER_DIR is pinned to the Xcode xcode-select names, so a caller's DEVELOPER_DIR is not trusted", async (t) => {
  const fake = fs.mkdtempSync(path.join(require("node:os").tmpdir(), "local-build-fake-xcode-"));
  t.after(() => fs.rmSync(fake, { recursive: true, force: true }));
  const gate = await runLocalBuild(makeFixture(t), { args: ["--skip-preflight", "--gate", "--phase", "app"], environment: { DEVELOPER_DIR: fake } });
  assert.equal(gate.status, 0, gate.stdout + gate.stderr);
  assert.doesNotMatch(gate.stdout + gate.stderr, /is not the Xcode/);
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

for (const [arch, unitLimit] of [["arm64", 9000], ["x86_64", 18000]]) {
  test(`on ${arch} the unit pass gets ${unitLimit} s and the other passes 4500 s unless TEST_TIMEOUT is set`, async (t) => {
    const fixture = makeFixture(t);
    const result = await runLocalBuild(fixture, {
      args: ["--skip-preflight", "--phase", "unit,integration"],
      environment: { TEST_TIMEOUT: undefined, PARENTODO_CPU_ARCH: arch },
    });
    assert.equal(result.status, 0, result.stdout + result.stderr);
    assert.match(result.stdout, new RegExp(`Running unit tests on \\S+ \\(timeout: ${unitLimit}s,`));
    assert.match(result.stdout, new RegExp(`Running ${REPLAY_BUNDLE} tests on \\S+ \\(timeout: ${unitLimit}s,`));
    assert.match(result.stdout, /Running integration tests on \S+ \(timeout: 4500s,/);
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

// The 11 wide render suites ran and only the felt scroll test was skipped.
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
  assert.equal(renderGroups.render.length, 11);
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

// Review gate-cache-key r4 F2: a stamp is a file its own user can write, so the merge gate reads none and still records one.
test("--gate runs the render suites over a matching stamp and still records the stamp", async (t) => {
  const fixture = renderFixture(t);
  assertWideRun(await runUnitPassFeltOff(fixture), "a unit pass records the stamp");
  const gate = await runUnitPassFeltOff(fixture, {}, ["--gate"]);
  assertWideRun(gate, "--gate over a matching stamp");
  assert.doesNotMatch(gate.output, /render suites skipped/);
  assert.equal(fs.existsSync(fixture.feltStamp), false, "--gate turned the felt scroll test on");
  fs.rmSync(fixture.stamp);
  assertWideRun(await runUnitPassFeltOff(fixture, {}, ["--gate"]), "--gate with no stamp");
  assertSkipRun(await runUnitPassFeltOff(fixture), "the --gate pass recorded the stamp");
  assert.equal((await runUnitPass(fixture)).result.status, 0, "felt opt-in pass");
  assert.ok(fs.existsSync(fixture.feltStamp), "the felt opt-in pass left no felt stamp");
  assertFullRun(await runUnitPass(fixture, {}, ["--gate"]), "--gate with the felt opt-in over matching stamps");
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


test("with PARENTODO_BUILD_LOG unset the logs live in this run's DerivedData, one per pass, never /tmp", async (t) => {
  const fixture = makeFixture(t);
  const result = await runLocalBuild(fixture, { args: ["--skip-preflight", "--phase", "rules,functions,unit,integration"], environment: { PARENTODO_BUILD_LOG: "" } });
  assert.equal(result.status, 0, result.stdout + result.stderr);
  const logs = path.join(fs.realpathSync(path.join(fixture.iosDir, ".derivedData")), "logs");
  assert.match(result.stdout, new RegExp(`Logs: ${logs}/local-build\\.log`));
  assert.match(fs.readFileSync(path.join(logs, "local-build.log"), "utf8"), /build-for-testing/);
  for (const [pass, bundle] of [["unit", "unit"], [REPLAY_BUNDLE, REPLAY_BUNDLE], ["integration", "integration"]]) {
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

// With --skip-preflight nothing else stops it: the functions phase ran npm test on an install made for an older
// package-lock.json, and passed on the old deps (review of 2e8c8d06).
test("the functions phase refuses a functions/node_modules installed for another package-lock.json", async (t) => {
  const fixture = makeFixture(t);
  const functions = path.join(fixture.root, "functions");
  const versions = (v) => JSON.stringify({ lockfileVersion: 3, packages: { "": {}, "node_modules/firebase-admin": { version: v } } }) + "\n";
  fs.writeFileSync(path.join(functions, "package-lock.json"), versions("2.0.0"));
  fs.mkdirSync(path.join(functions, "node_modules", "firebase-admin"), { recursive: true });
  fs.writeFileSync(path.join(functions, "node_modules", "firebase-admin", "package.json"), "{}\n");
  fs.writeFileSync(path.join(functions, "node_modules", ".package-lock.json"), versions("1.0.0"));
  const stale = await runLocalBuild(fixture, { args: ["--skip-preflight", "--phase", "functions,app"] });
  assert.notEqual(stale.status, 0, stale.stdout + stale.stderr);
  assert.match(stale.stdout + stale.stderr, /Cloud Functions tests FAILED/);
  assert.match(fs.readFileSync(passLog(fixture, "functions"), "utf8"), /functions\/node_modules was installed for another package-lock\.json/);
  fs.writeFileSync(path.join(functions, "node_modules", ".package-lock.json"), versions("2.0.0"));
  const current = await runLocalBuild(fixture, { args: ["--skip-preflight", "--phase", "functions,app"] });
  assert.doesNotMatch(current.stdout + current.stderr, /Cloud Functions tests FAILED/);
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
    "# comment line\nFormalStateGraphReplayTests seconds=684 in=parentodo-ios\n\nSlowCensusTests seconds=60 \\\n  in=parentodo-ios  # trailing comment\n");
  const result = await runLocalBuild(fixture, { args: ["--skip-preflight", "--phase", "unit"] });
  assert.equal(result.status, 0, result.stdout + result.stderr);
  const unit = callFor(fixture, "unit");
  for (const suite of ["FormalStateGraphReplayTests", "SlowCensusTests"]) {
    const replay = callFor(fixture, `replay-${suite}`);
    assert.ok(unit.includes(`-skip-testing:ParentodoTests/${suite}`), unit);
    assert.ok(replay.includes(`-only-testing:ParentodoTests/${suite}`), replay);
    assert.equal((replay.match(/-only-testing:/g) ?? []).length, 1, replay);
    assert.doesNotMatch(replay, /-skip-testing:/);
    assert.match(replay, /-enableCodeCoverage YES/);
    assert.match(replay, /-parallel-testing-enabled NO/);
  }
});

test("the real replay table lists the state graph and sync graph replay suites", async () => {
  const { rows, problems } = parseTable(fs.readFileSync(path.join(__dirname, "replay-suites.txt"), "utf8"));
  assert.deepEqual(problems, []);
  assert.deepEqual(rows.map((row) => row.suite), ["FormalStateGraphReplayTests", "FormalSyncGraphReplayTests", "FormalAnchorGraphReplayTests"]);
  const anchor = rows.find((row) => row.id === "FormalAnchorGraphReplayRest");
  assert.deepEqual([anchor.fields["merge-gate"], anchor.fields.unit, anchor.fields.env], [["only"], ["keep"], ["TEST_RUNNER_PARENTODO_ANCHOR_REPLAY=rest"]],
    "the anchor shards run in the merge gate only, beside the unit pass's every-16th shards");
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
    `xccov view --report --json ${out}/Parentodo-${REPLAY_BUNDLE}.xcresult`,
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
  assert.match(result.stdout, new RegExp(`Replay pass leased simulator ${SECOND_SIM} \\(build slot 7\\)`));
  assert.ok(callFor(fixture, "replay").includes(`id=${SECOND_SIM}`), callFor(fixture, "replay"));
  assert.ok(callFor(fixture, "unit").includes(`id=${PRIMARY_SIM}`));
  assert.deepEqual(slotCalls(argvLog).map(laneHold), [`acquire --simulator ${SECOND_SIM}`, "hold --slot 7 --pid <lane>", "release --slot 7 --keep-derived-data"],
    "the run's own simulator was offered, the lease was not held for its lane, or it was not released once");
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
    assert.deepEqual(xcresultPasses(fixture), ["unit", "integration", REPLAY_BUNDLE], why);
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
function stubSlowReplayStop(fixture) {
  const argvLog = stubReplaySlot(fixture);
  const replayPid = path.join(fixture.root, "replay-xcodebuild.pid");
  writeExecutable(path.join(fixture.binDir, "xcodebuild-fixture"), fs.readFileSync(path.join(fixture.binDir, "xcodebuild"), "utf8"));
  writeExecutable(path.join(fixture.binDir, "xcodebuild"), [
    "#!/bin/bash",
    'role=""',
    'for arg in "$@"; do case "$arg" in *Parentodo-replay-*.xcresult) role=replay ;; *Parentodo-unit.xcresult) role=unit ;; esac; done',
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
  return { argvLog, replayPid, environment };
}

// Under a group TERM a forked child of local-build.sh sometimes runs the inherited EXIT trap too (seen in about 1 run of
// 18), so a second release can appear. build-slot.sh refuses that one, because the child is not the shell that holds
// the lease. Only the order and the replay xcodebuild's state at each release count here.
// The replay lane's pid in a "build-slot.sh hold" call, which differs per run.
const laneHold = (call) => call.replace(/^(hold --slot \d+ --pid) [1-9][0-9]*$/, "$1 <lane>");

function assertReleasedAfterExit(argvLog) {
  const calls = slotCalls(argvLog);
  const releases = calls.filter((call) => call.startsWith("release"));
  assert.equal(calls[0], `acquire --simulator ${SECOND_SIM}`, calls.join("\n"));
  assert.ok(calls.includes("replay xcodebuild exited") && calls.indexOf("replay xcodebuild exited") < calls.indexOf(releases[0]), calls.join("\n"));
  assert.ok(releases.length > 0 && releases.every((call) => call === "release --slot 7 --keep-derived-data (replay xcodebuild gone)"), calls.join("\n"));
}

test("a failed run releases the second simulator only after the replay xcodebuild has exited", async (t) => {
  const fixture = makeFixture(t);
  const stub = stubSlowReplayStop(fixture);
  const result = await runLocalBuild(fixture, {
    args: ["--skip-preflight", "--phase", "unit,integration"],
    environment: { ...stub.environment, UNIT_STUB: "fail" },
  });
  assert.equal(result.status, 1, result.stdout + result.stderr);
  assertReleasedAfterExit(stub.argvLog);
  assert.doesNotMatch(result.stdout, /killing/, "the wait ran to its bound although the replay pass had ended");
});

// The unit pass is in the foreground. A group TERM can miss a process forked as the signal went out (about 1 run in 25
// under load): the pass's shell, which then starts the unit xcodebuild, or an xcodebuild or watchdog whose parent the
// TERM did end, so it lives on as an orphan. Stages started with & ignore an INT; a TERM of local-build.sh alone
// reaches none of them. Every exit path must stop the pass before the release.
// No fixed bound on the stop: under two whole script suites at once the scan alone took up to 17 s, and a 30 s bound
// failed. The case waits on local-build's exit and then asserts what is left. Each pass's watchdog sleeps past the case,
// so only the stop can end the stubs, and a stop that misses one leaves it to the leftovers check (or to runLocalBuild's
// close-after-exit check). HANG_MS only catches a run that never ends.
// A pass timeout no other run uses: it outlasts the case, and it names this run's watchdog sleeps in ps, whose command
// line holds no fixture path for leftovers() to match.
const neverTimeout = () => String(100000 + crypto.randomInt(900000));
async function assertNoWatchdogSleep(timeout) {
  const sleeps = () => execFileSync("ps", ["-axo", "pid=,ppid=,command="], { encoding: "utf8" })
    .split("\n").filter((line) => line.trim().endsWith(`/bin/sleep ${timeout}`));
  for (let i = 0; i < 250 && sleeps().length > 0; i++) await new Promise((r) => setTimeout(r, 100));
  assert.deepEqual(sleeps(), [], "a watchdog sleep outlived the stop");
}
const HANG_MS = 1500000;
for (const [name, signal, target, unitStub] of [
  ["a TERM of the whole build's process group releases the second simulator only after the replay xcodebuild has exited", "SIGTERM", (pid) => -pid],
  ["an INT of the whole build's process group stops the unit pass and releases the second simulator only after the replay xcodebuild has exited", "SIGINT", (pid) => -pid],
  ["a TERM of local-build.sh alone stops the unit pass and releases the second simulator only after the replay xcodebuild has exited", "SIGTERM", (pid) => pid],
  ["a TERM of local-build.sh alone stops a unit xcodebuild whose pass shell has died, and releases the second simulator only after the replay xcodebuild has exited", "SIGTERM", (pid) => pid, "orphan"],
]) {
  test(name, async (t) => {
    const fixture = makeFixture(t);
    const stub = stubSlowReplayStop(fixture);
    const timeout = neverTimeout();
    let child;
    const run = runLocalBuild(fixture, {
      args: ["--skip-preflight", "--phase", "unit,integration"],
      environment: { ...stub.environment, UNIT_STUB: unitStub ?? "", TEST_TIMEOUT: timeout },
      onSpawn: (spawned) => { child = spawned; },
    });
    const hang = new Promise((resolve, reject) => setTimeout(() => reject(new Error(
      `local-build.sh still ran ${HANG_MS / 1000}s after it started. Its processes:\n${leftovers(fixture)}`)), HANG_MS).unref());
    const ended = run.then(() => true, () => true);
    const started = () => fs.existsSync(stub.replayPid) && fs.readFileSync(stub.replayPid, "utf8").trim() !== "";
    while (!started()) {
      assert.equal(await Promise.race([ended, hang, new Promise((r) => setTimeout(r, 50))]), undefined, "local-build.sh ended before the replay pass started");
    }
    process.kill(target(child.pid), signal);
    const result = await Promise.race([run, hang]);
    assert.notEqual(result.status, 0, result.stdout + result.stderr);
    assert.doesNotMatch(result.stdout, /TIMEOUT:/, "a watchdog, not the stop, ended a pass");
    assertReleasedAfterExit(stub.argvLog);
    assert.equal(leftovers(fixture), "", "local-build.sh exited and left these processes running");
    await assertNoWatchdogSleep(timeout);
  });
}

// gate-runner.js KILLs a row's process group once its grace has passed. No trap runs then, so the replay lease outlives
// the build's shell: build-slot.sh hold keeps it for the replay lane, and the next acquire frees it once that lane has
// ended (build-slot.test.js). The group KILL must end the lane and every process under it.
test("a KILL of the whole build's process group ends the replay lane that build-slot.sh hold keeps the lease for", async (t) => {
  const fixture = makeFixture(t);
  const stub = stubSlowReplayStop(fixture);
  const timeout = neverTimeout();
  let child;
  const run = runLocalBuild(fixture, {
    args: ["--skip-preflight", "--phase", "unit,integration"],
    environment: { ...stub.environment, TEST_TIMEOUT: timeout },
    onSpawn: (spawned) => { child = spawned; },
  });
  const hang = new Promise((resolve, reject) => setTimeout(() => reject(new Error(
    `local-build.sh still ran ${HANG_MS / 1000}s after it started. Its processes:\n${leftovers(fixture)}`)), HANG_MS).unref());
  const ended = run.then(() => true, () => true);
  const held = () => fs.existsSync(stub.replayPid) && fs.readFileSync(stub.replayPid, "utf8").trim() !== ""
    && slotCalls(stub.argvLog).some((call) => call.startsWith("hold "));
  while (!held()) {
    assert.equal(await Promise.race([ended, hang, new Promise((r) => setTimeout(r, 50))]), undefined, "local-build.sh ended before the replay lane was held");
  }
  const lane = Number(slotCalls(stub.argvLog).find((call) => call.startsWith("hold ")).split(" ").pop());
  process.kill(-child.pid, "SIGKILL");
  const result = await Promise.race([run, hang]);
  assert.notEqual(result.status, 0, result.stdout + result.stderr);
  const alive = () => { try { process.kill(lane, 0); return true; } catch { return false; } };
  for (let i = 0; i < 250 && alive(); i++) await new Promise((r) => setTimeout(r, 100));
  assert.equal(alive(), false, `the replay lane ${lane} outlived the KILL of the build's process group`);
  // A group KILL that lands while a watchdog forks misses the new child (review r2 of test-pass-stall); such a child ends
  // within a second of its pass, so wait for that before naming what is left.
  assert.equal(await settledLeftovers(fixture), "", "the KILL of the build's process group left these processes running");
  await assertNoWatchdogSleep(timeout);
});

test("a replay xcodebuild that ignores TERM is killed after PARENTODO_BG_STOP_SECONDS, before the release", async (t) => {
  const fixture = makeFixture(t);
  const stub = stubSlowReplayStop(fixture);
  const result = await runLocalBuild(fixture, {
    args: ["--skip-preflight", "--phase", "unit,integration"],
    environment: { ...stub.environment, UNIT_STUB: "fail", REPLAY_IGNORES_TERM: "1", PARENTODO_BG_STOP_SECONDS: "1" },
  });
  assert.equal(result.status, 1, result.stdout + result.stderr);
  assert.match(result.stdout, /still running 1s after TERM; killing/);
  assert.deepEqual(slotCalls(stub.argvLog).map(laneHold), [`acquire --simulator ${SECOND_SIM}`, "hold --slot 7 --pid <lane>", "release --slot 7 --keep-derived-data (replay xcodebuild gone)"]);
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
  assert.deepEqual(xcresultPasses(fixture), ["unit", "integration", REPLAY_BUNDLE]);
  const sleeps = () => execFileSync("ps", ["-axo", "pid=,ppid=,command="], { encoding: "utf8" })
    .split("\n").filter((line) => line.trim().endsWith(`/bin/sleep ${timeout}`));
  for (let i = 0; i < 250 && sleeps().length > 0; i++) await new Promise((r) => setTimeout(r, 100));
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

// Ledger 122: a hung pass (train 1: XCTest relaunched after an allowance timeout and ran nothing) waited out the whole
// pass timeout. The stall check ends it once the pass log stops growing, long before the timeout.
test("a pass whose log stops growing is stopped by the stall check long before its timeout", async (t) => {
  const fixture = makeFixture(t);
  writeExecutable(path.join(fixture.binDir, "xcodebuild-fixture"), fs.readFileSync(path.join(fixture.binDir, "xcodebuild"), "utf8"));
  writeExecutable(path.join(fixture.binDir, "xcodebuild"), [
    "#!/bin/bash",
    'for arg in "$@"; do case "$arg" in *Parentodo-unit.xcresult) echo "Test Suite started"; while :; do /bin/sleep 0.05; done ;; esac; done',
    'exec "$(dirname "$0")/xcodebuild-fixture" "$@"',
    "",
  ].join("\n"));
  const result = await runLocalBuild(fixture, {
    args: ["--skip-preflight", "--phase", "unit,integration"],
    environment: { TEST_TIMEOUT: "3600", PARENTODO_TEST_STALL_SECONDS: "3", PARENTODO_TEST_STALL_POLL_SECONDS: "1" },
  });
  assert.equal(result.status, 1, result.stdout + result.stderr);
  assert.match(result.stdout, /unit stall check: the pass fails after 3s with no new output/);
  assert.match(result.stdout, /STALL: unit tests wrote no output for 3s/);
  assert.doesNotMatch(result.stdout, /TIMEOUT: unit tests stuck/);
  assert.match(result.stdout, /unit tests FAILED/);
  assert.equal(leftovers(fixture), "", "the stalled xcodebuild outlived its pass");
});

function hungUnitPass(t, { exitOnTerm = false } = {}) {
  const fixture = makeFixture(t);
  writeExecutable(path.join(fixture.binDir, "xcodebuild-fixture"), fs.readFileSync(path.join(fixture.binDir, "xcodebuild"), "utf8"));
  writeExecutable(path.join(fixture.binDir, "xcodebuild"), [
    "#!/bin/bash",
    exitOnTerm ? "trap 'exit 0' TERM" : "",
    'for arg in "$@"; do case "$arg" in *Parentodo-unit.xcresult) echo "Executed 5 tests"; while :; do /bin/sleep 0.05; done ;; esac; done',
    'exec "$(dirname "$0")/xcodebuild-fixture" "$@"',
    "",
  ].join("\n"));
  return fixture;
}

// Review r1 of test-pass-stall: bash read 08 as octal and the watchdog died, so neither STALL nor TIMEOUT ended the pass.
test("a stall setting with a leading zero is read as base-10 seconds: 08 stalls after 8 s, 0900 means 900 s", async (t) => {
  const fixture = hungUnitPass(t);
  const result = await runLocalBuild(fixture, {
    args: ["--skip-preflight", "--phase", "unit"],
    environment: { TEST_TIMEOUT: "3600", PARENTODO_TEST_STALL_SECONDS: "08", PARENTODO_TEST_STALL_POLL_SECONDS: "01" },
  });
  assert.equal(result.status, 1, result.stdout + result.stderr);
  assert.match(result.stdout, /STALL: unit tests wrote no output for 8s/);
  assert.equal(leftovers(fixture), "", "the stalled xcodebuild outlived its pass");
  const plain = await runLocalBuild(makeFixture(t), { args: ["--skip-preflight", "--phase", "unit"], environment: { PARENTODO_TEST_STALL_SECONDS: "0900" } });
  assert.equal(plain.status, 0, plain.stdout + plain.stderr);
  assert.match(plain.stdout, /unit stall check: the pass fails after 900s with no new output/);
});

test("a stall setting that is not whole seconds of 1 or more fails the pass before any test runs", async (t) => {
  for (const [name, value] of [["PARENTODO_TEST_STALL_SECONDS", "abc"], ["PARENTODO_TEST_STALL_SECONDS", "00"], ["PARENTODO_TEST_STALL_SECONDS", "-5"], ["PARENTODO_TEST_STALL_POLL_SECONDS", "1.5"]]) {
    const fixture = makeFixture(t);
    const result = await runLocalBuild(fixture, { args: ["--skip-preflight", "--phase", "unit"], environment: { [name]: value } });
    assert.notEqual(result.status, 0, `${name}=${value}: ${result.stdout}${result.stderr}`);
    assert.match(result.stdout + result.stderr, new RegExp(`ERROR: ${name}=${value.replace(".", "\\.")} is not a whole number of seconds of 1 or more`));
    assert.doesNotMatch(result.stdout, /unit tests passed/);
  }
});

test("a stall watchdog that breaks stops the pass red instead of leaving it to hang", async (t) => {
  const fixture = hungUnitPass(t);
  const broken = path.join(fixture.root, "date-broken");
  // date +%s answers junk once the unit pass hangs, so the stall loop's arithmetic fails.
  writeExecutable(path.join(fixture.binDir, "date"), [
    "#!/bin/bash",
    `if [ "$1" = +%s ] && [ -f ${JSON.stringify(broken)} ]; then echo "not-a-number"; exit 0; fi`,
    'exec /bin/date "$@"',
    "",
  ].join("\n"));
  writeExecutable(path.join(fixture.binDir, "xcodebuild"), fs.readFileSync(path.join(fixture.binDir, "xcodebuild"), "utf8")
    .replace('echo "Executed 5 tests";', `echo "Executed 5 tests"; : > ${JSON.stringify(broken)};`));
  const result = await runLocalBuild(fixture, {
    args: ["--skip-preflight", "--phase", "unit"],
    environment: { TEST_TIMEOUT: "3600", PARENTODO_TEST_STALL_SECONDS: "3", PARENTODO_TEST_STALL_POLL_SECONDS: "1" },
  });
  assert.notEqual(result.status, 0, result.stdout + result.stderr);
  assert.match(result.stdout, /ERROR: the unit stall watchdog failed \(exit \d+\); the pass is stopped so it cannot hang!/);
  assert.doesNotMatch(result.stdout, /unit tests passed/);
  assert.equal(leftovers(fixture), "", "the xcodebuild of the broken watchdog outlived its pass");
});

// The pid a run's process recorded under the given role (run_record_self writes the role into its record in
// RUN_PID_DIR, which local-build.sh makes under TMPDIR).
function recordedPid(fixture, role) {
  for (const dir of fs.readdirSync(fixture.tmpDir).filter((name) => name.startsWith("parentodo-local-build-pids."))) {
    let names;
    try { names = fs.readdirSync(path.join(fixture.tmpDir, dir)); } catch { continue; }
    for (const name of names.filter((entry) => /^\d+$/.test(entry))) {
      let content;
      try { content = fs.readFileSync(path.join(fixture.tmpDir, dir, name), "utf8").trim(); } catch { continue; }
      if (content === role) return Number(name);
    }
  }
  return undefined;
}

const hasChild = (pid) => {
  try { execFileSync("pgrep", ["-P", String(pid)], { stdio: "ignore" }); return true; } catch { return false; }
};

// A TERMed process leaves the table only after it exits and its parent reaps it; an orphan waits for launchd, which
// under the full suite's load took longer than the run's exit (#186). Polls ps for up to waitMs and returns the ps line
// of the process while it still runs, or "" once it is gone or a zombie.
async function stillRunning(pid, waitMs = 120000) {
  const row = () => {
    try { return execFileSync("/bin/ps", ["-o", "pid=,ppid=,stat=,command=", "-p", String(pid)], { encoding: "utf8" }).trim(); } catch { return ""; }
  };
  const running = (line) => line !== "" && !/^\d+\s+\d+\s+Z/.test(line);
  let line = row();
  for (const end = Date.now() + waitMs; running(line) && Date.now() < end; line = row()) await new Promise((r) => setTimeout(r, 100));
  return running(line) ? line : "";
}

async function settledLeftovers(fixture) {
  for (let i = 0; i < 300 && leftovers(fixture) !== ""; i++) await new Promise((r) => setTimeout(r, 100));
  return leftovers(fixture);
}

// Review r2 of test-pass-stall: killed alone, the stall watchdog left its loop polling as an orphan that held
// local-build.sh's output for the stall time (900 s at the default). The watchdog is found from its pid record once its
// loop runs. Both waits are stall bounds that fail loud: 1200 polls of 100 ms to find it, and 3000 polls after the KILL
// for a run whose TIMEOUT watchdog ends it at 20 s; on the second the case kills the build's process group.
test("a KILL of the stall watchdog alone leaves no loop behind that polls on or holds the build's output", async (t) => {
  const fixture = hungUnitPass(t);
  let child;
  const run = runLocalBuild(fixture, {
    args: ["--skip-preflight", "--phase", "unit"],
    environment: { TEST_TIMEOUT: "20", PARENTODO_TEST_STALL_SECONDS: "900", PARENTODO_TEST_STALL_POLL_SECONDS: "1" },
    onSpawn: (spawned) => { child = spawned; },
  });
  const ended = run.then(() => true, () => true);
  const poll = () => Promise.race([ended, new Promise((r) => setTimeout(() => r(false), 100))]);
  let watchdog;
  for (let polls = 0; watchdog === undefined; polls++) {
    const pid = recordedPid(fixture, "unit-stall");
    if (pid !== undefined && hasChild(pid)) watchdog = pid;
    else if (await poll()) {
      const early = await run;
      assert.fail(`the pass ended before its stall watchdog was found:\n${early.stdout}${early.stderr}`);
    } else if (polls >= 1200) {
      process.kill(-child.pid, "SIGKILL");
      assert.fail(`no "unit-stall" pid record with a running loop after 1200 polls. Processes:\n${leftovers(fixture)}`);
    }
  }
  process.kill(watchdog, "SIGKILL");
  for (let polls = 0; !(await poll()); polls++) {
    if (polls >= 3000) {
      const left = leftovers(fixture);
      process.kill(-child.pid, "SIGKILL");
      assert.fail(`the build did not end 3000 polls after the stall watchdog's KILL. Processes:\n${left}`);
    }
  }
  const result = await run;
  assert.equal(result.status, 1, result.stdout + result.stderr);
  assert.match(result.stdout, /TIMEOUT: unit tests stuck for 20s!/);
  assert.equal(await settledLeftovers(fixture), "", "the stall loop outlived its watchdog");
});

test("a pass a watchdog stopped fails even when xcodebuild exits 0 on the TERM", async (t) => {
  const fixture = hungUnitPass(t, { exitOnTerm: true });
  const result = await runLocalBuild(fixture, {
    args: ["--skip-preflight", "--phase", "unit"],
    environment: { TEST_TIMEOUT: "3600", PARENTODO_TEST_STALL_SECONDS: "3", PARENTODO_TEST_STALL_POLL_SECONDS: "1" },
  });
  assert.equal(result.status, 1, result.stdout + result.stderr);
  assert.match(result.stdout, /STALL: unit tests wrote no output for 3s/);
  assert.match(result.stdout, /unit tests FAILED/);
  assert.doesNotMatch(result.stdout, /unit tests passed/);
});

test("a pass that keeps writing output runs past the stall time and passes", async (t) => {
  const fixture = makeFixture(t);
  writeExecutable(path.join(fixture.binDir, "xcodebuild-fixture"), fs.readFileSync(path.join(fixture.binDir, "xcodebuild"), "utf8"));
  writeExecutable(path.join(fixture.binDir, "xcodebuild"), [
    "#!/bin/bash",
    'for arg in "$@"; do case "$arg" in *Parentodo-unit.xcresult) for i in $(seq 1 16); do echo "still testing $i"; /bin/sleep 0.5; done ;; esac; done',
    'exec "$(dirname "$0")/xcodebuild-fixture" "$@"',
    "",
  ].join("\n"));
  const result = await runLocalBuild(fixture, {
    args: ["--skip-preflight", "--phase", "unit"],
    environment: { PARENTODO_TEST_STALL_SECONDS: "3", PARENTODO_TEST_STALL_POLL_SECONDS: "1" },
  });
  assert.equal(result.status, 0, result.stdout + result.stderr);
  assert.doesNotMatch(result.stdout, /STALL: /);
  assert.match(result.stdout, /unit tests passed/);
});

test("without a setting the stall check gives a pass 900 s, three times the test plan allowance", async (t) => {
  const fixture = makeFixture(t);
  const result = await runLocalBuild(fixture, { args: ["--skip-preflight", "--phase", "unit"] });
  assert.equal(result.status, 0, result.stdout + result.stderr);
  assert.match(result.stdout, /unit stall check: the pass fails after 900s with no new output/);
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


// macOS /bin/bash 3.2 under set -e enters the EXIT trap with $? = 0 after a set -u death, and the trap's status becomes
// the exit status, so a run that died midway exited 0 (#139).
test("an unbound variable midway fails the run under macOS /bin/bash 3.2", async (t) => {
  const fixture = makeFixture(t);
  fs.writeFileSync(path.join(fixture.root, "scripts", "dev", "emulator-lib.sh"), [
    'start_or_reuse_emulators() { echo "$PARENTODO_NEVER_SET"; }',
    "cleanup_emulators() { :; }",
    "emulators_running() { return 1; }",
    "emulator_probe() { return 0; }",
    "",
  ].join("\n"));
  const result = await runLocalBuild(fixture, { bash: "/bin/bash", args: ["--skip-preflight", "--phase", "integration"] });
  const output = result.stdout + result.stderr;
  assert.match(output, /PARENTODO_NEVER_SET: unbound variable/, "the run died on the unbound variable");
  assert.notEqual(result.status, 0, output);
  assert.doesNotMatch(output, /Done\./, output);
});

test("a TERM while the emulators start stops the emulator suite the run spawned", async (t) => {
  const fixture = makeFixture(t);
  const emulatorLog = path.join(fixture.root, "emulator.log");
  const pidFile = path.join(fixture.root, "emulator.pid");
  const startedFile = path.join(fixture.root, "emulator.started");
  fs.writeFileSync(path.join(fixture.root, "scripts", "dev", "emulator-lib.sh"), [
    'start_or_reuse_emulators() {',
    '  ( exec /bin/sleep 300 ) > /dev/null 2>&1 & echo "$!" > "$EMU_PID_FILE"; _EMU_I_STARTED=true',
    '  : > "$EMU_STARTED_FILE"',
    '  while :; do /bin/sleep 0.1; done',
    '}',
    "cleanup_emulators() {",
    '  local pid; pid="$(cat "$EMU_PID_FILE")"',
    '  case "$(ps -o stat= -p "$pid")" in ""|Z*) echo gone ;; *) echo running; kill "$pid" ;; esac >> "$EMULATOR_LOG"',
    "}",
    "emulators_running() { return 1; }",
    "emulator_probe() { return 0; }",
    "",
  ].join("\n"));
  let child;
  const run = runLocalBuild(fixture, {
    args: ["--skip-preflight", "--phase", "integration"],
    environment: { EMU_PID_FILE: pidFile, EMULATOR_LOG: emulatorLog, EMU_STARTED_FILE: startedFile },
    onSpawn: (spawned) => { child = spawned; },
  });
  const ended = run.then(() => true, () => true);
  while (!fs.existsSync(startedFile)) {
    assert.equal(await Promise.race([ended, new Promise((r) => setTimeout(r, 50))]), undefined, "local-build.sh ended before the emulator start");
  }
  process.kill(child.pid, "SIGTERM");
  const result = await run;
  assert.notEqual(result.status, 0, result.stdout + result.stderr);
  assert.equal(fs.existsSync(emulatorLog) ? fs.readFileSync(emulatorLog, "utf8") : "", "running\n", "the exit cleanup stopped the starting emulator suite");
  const pid = Number(fs.readFileSync(pidFile, "utf8").trim());
  const left = await stillRunning(pid);
  assert.equal(left, "", `the emulator suite outlived the TERM; still running (pid ppid stat command): ${left}`);
});

test("a TERM in the real emulator-lib readiness wait stops the firebase it spawned", async (t) => {
  const fixture = makeFixture(t);
  const devDir = path.join(fixture.root, "scripts", "dev");
  for (const name of fs.readdirSync(path.join(__dirname, "..", "dev"))) {
    if (/^emulator-.*\.sh$/.test(name)) fs.copyFileSync(path.join(__dirname, "..", "dev", name), path.join(devDir, name));
  }
  // The real emulator-lib.sh takes the machine-wide port lease the suites share, so the fixture carries that library too.
  fs.mkdirSync(path.join(fixture.root, "scripts", "verify", "lib"), { recursive: true });
  fs.copyFileSync(path.join(__dirname, "..", "verify", "lib", "emulator-lease.sh"), path.join(fixture.root, "scripts", "verify", "lib", "emulator-lease.sh"));
  const leaseDir = path.join(fixture.root, "leases");
  fs.mkdirSync(leaseDir, { recursive: true });
  fs.writeFileSync(path.join(fixture.root, "firebase.json"), '{"firestore":{"rules":"firestore.rules"}}\n');
  fs.writeFileSync(path.join(fixture.root, ".firebaserc"), '{"projects":{"default":"parentodo-4e4c6"}}\n');
  t.after(() => {
    for (const name of fs.readdirSync("/tmp")) {
      if (name.startsWith(`parentodo-emulators-${path.basename(fixture.root)}`)) fs.rmSync(path.join("/tmp", name), { recursive: true, force: true });
    }
  });
  writeExecutable(path.join(fixture.binDir, "lsof"), [
    "#!/bin/bash",
    'case " $* " in *" -d cwd "*) exec /usr/sbin/lsof "$@" ;; esac',
    "exit 1",
    "",
  ].join("\n"));
  const spawnedFile = path.join(fixture.root, "firebase.spawned");
  writeExecutable(path.join(fixture.binDir, "firebase"), [
    "#!/bin/bash",
    'echo "fake firebase $*"',
    'echo "$$" > "$FAKE_FIREBASE_SPAWNED.tmp" && mv "$FAKE_FIREBASE_SPAWNED.tmp" "$FAKE_FIREBASE_SPAWNED"',
    "for _ in $(/usr/bin/seq 1 300); do /bin/sleep 1; done",
    "",
  ].join("\n"));
  let child;
  let firebasePid;
  t.after(() => { if (firebasePid) { try { process.kill(firebasePid, "SIGKILL"); } catch {} } });
  let live = "";
  const run = runLocalBuild(fixture, {
    args: ["--skip-preflight", "--phase", "integration"],
    environment: {
      FAKE_FIREBASE_SPAWNED: spawnedFile,
      PARENTODO_EMULATOR_LEASE_DIR: leaseDir,
      PARENTODO_EMULATOR_PORT_OFFSET: "",
      PARENTODO_EMULATOR_STALL_SECONDS: "600",
    },
    onSpawn: (spawned) => { child = spawned; spawned.stdout.on("data", (chunk) => { live += chunk; }); },
  });
  const ended = run.then(() => true, () => true);
  while (!fs.existsSync(spawnedFile) || !/Waiting for emulators to be ready/.test(live)) {
    assert.equal(await Promise.race([ended, new Promise((r) => setTimeout(r, 50))]), undefined, `local-build.sh ended before the readiness wait:\n${live}`);
  }
  firebasePid = Number(fs.readFileSync(spawnedFile, "utf8").trim());
  const command = execFileSync("/bin/ps", ["-p", String(firebasePid), "-o", "command="], { encoding: "utf8" });
  assert.match(command, /firebase.*emulators:start.*--project.*parentodo-4e4c6/, "the fake firebase has the command line of a real start");
  process.kill(child.pid, "SIGTERM");
  const result = await run;
  const output = result.stdout + result.stderr;
  assert.notEqual(result.status, 0, output);
  assert.doesNotMatch(output, /Emulators ready|died before it was ready|start is stalled|Failed to start Firebase emulators/, "the TERM landed in the readiness wait");
  const left = await stillRunning(firebasePid);
  assert.equal(left, "", `the firebase the run spawned outlived the TERM; still running (pid ppid stat command): ${left}\n${output}`);
  assert.match(output, /Stopping Firebase emulators/);
  assert.doesNotMatch(output, /Refusing to signal|Skipping emulator cleanup/);
});

runCases();
