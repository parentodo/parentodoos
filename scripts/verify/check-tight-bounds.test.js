const assert = require("node:assert/strict");
const test = require("node:test");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { spawnSync, execFileSync } = require("node:child_process");

const { scan, inScope, message } = require("./check-tight-bounds.js");

const hits = (file, text) => scan(file, text).map((f) => f.form + ":" + f.line + ":" + f.value);

// Each fixture is a line copied from the tree at a9876e79, before the owner order of 2026-11-26 widened them.

test("SWIFT_TIMEOUT: a 10 s positive wait and a helper default are refused, 60 s passes", () => {
  const file = "parentodo-ios/ParentodoUITests/UserFlowUITests.swift";
  assert.deepEqual(hits(file, "        XCTAssertTrue(saveButton.waitForExistence(timeout: 10))"), ["SWIFT_TIMEOUT:1:10"]); // bound-ok: fixture text
  assert.deepEqual(hits(file, "    func waitUntilEnabled(_ element: XCUIElement, timeout: TimeInterval = 10) {"), ["SWIFT_TIMEOUT:1:10"]); // bound-ok: fixture text
  assert.deepEqual(hits(file, "        wait(for: [expectation], timeout: 2.0)"), ["SWIFT_TIMEOUT:1:2"]); // bound-ok: fixture text
  assert.deepEqual(hits(file, "        XCTAssertTrue(saveButton.waitForExistence(timeout: 60))"), []); // bound-ok: fixture text
});

test("SWIFT_TIMELIMIT and PLAN_ALLOWANCE: the 5 min replay limit and the 60 s plan allowance are refused", () => {
  assert.deepEqual(
    hits("parentodo-ios/ParentodoTests/FormalAnchorGraphReplayTests.swift", '@Suite("Formal anchor graph replay", .serialized, .timeLimit(.minutes(5)))'), // bound-ok: fixture text
    ["SWIFT_TIMELIMIT:1:5"],
  );
  assert.deepEqual(hits("parentodo-ios/Parentodo.xctestplan", '    "defaultTestExecutionTimeAllowance" : 60'), ["PLAN_ALLOWANCE:1:60"]);
  assert.deepEqual(hits("parentodo-ios/Parentodo.xctestplan", '    "defaultTestExecutionTimeAllowance" : 300'), []);
});

test("JS_TIMEOUT: the 15 s spawn bound of ui-test-lock.test.js and a 5 s poll default are refused", () => {
  assert.deepEqual(hits("scripts/build/ui-test-lock.test.js", "  const r = spawnSync(\"bash\", [LIB], { encoding: \"utf8\", timeout: 15000 });"), ["JS_TIMEOUT:1:15000"]); // bound-ok: fixture text
  assert.deepEqual(hits("functions/test/dmv2-emulator.integration.test.js", "async function waitFor(read, { timeoutMs = 5000 } = {}) {"), ["JS_TIMEOUT:1:5000"]); // bound-ok: fixture text
  assert.deepEqual(hits("scripts/build/ui-test-lock.test.js", "  spawnSync(\"bash\", [LIB], { timeout: 300_000 });"), []);
});

test("ENV_SECONDS: shell and JavaScript defaults of a TIMEOUT or SECONDS variable are refused below 300 s", () => {
  assert.deepEqual(hits("scripts/build/build-slot.sh", 'LOCK_TIMEOUT_SECONDS="${BUILD_SLOT_LOCK_TIMEOUT_SECONDS:-120}"'), ["ENV_SECONDS:1:120"]); // bound-ok: fixture text
  assert.deepEqual(hits("scripts/verify/warm-emulator-triggers.js", "const seconds = Number(process.env.PARENTODO_EMULATOR_WARMUP_SECONDS || 120);"), ["ENV_SECONDS:1:120"]); // bound-ok: fixture text
  assert.deepEqual(hits("scripts/build/build-slot.sh", 'WAIT_SECONDS="${BUILD_SLOT_WAIT_SECONDS:-3600}"'), []);
});

test("a same-line bound-ok comment with a reason keeps a low value; a bare marker and a comment-only line do not count", () => {
  const file = "parentodo-ios/ParentodoUITests/LoginUITestBase.swift";
  assert.deepEqual(hits(file, "XCTAssertFalse(banner.waitForExistence(timeout: 1)) // bound-ok: negative wait"), []);
  assert.deepEqual(hits(file, "XCTAssertFalse(banner.waitForExistence(timeout: 1)) // bound-ok:"), ["SWIFT_TIMEOUT:1:1"]);
  assert.deepEqual(hits(file, "// waits with timeout: 1 are refused"), []); // bound-ok: fixture text
});

test("fixtures, node_modules and product code outside scripts are out of scope", () => {
  assert.equal(inScope("scripts/build/build-slot.sh"), true);
  assert.equal(inScope("functions/test/telemetry.test.js"), true);
  assert.equal(inScope("parentodo-ios/ParentodoTests/FooTests.swift"), true);
  assert.equal(inScope("scripts/verify/fixtures/static-checks/run-functions-emulator-suite.a.sh.txt"), false);
  assert.equal(inScope("scripts/node_modules/x/index.js"), false);
  assert.equal(inScope("functions/src/index.js"), false);
});

test("the message names the floor and the fix", () => {
  const [f] = scan("scripts/build/xcodebuild-test.test.js", "  spawnSync(cmd, args, { timeout: 30000 });"); // bound-ok: fixture text
  assert.match(message(f), /below the floor of 300000 ms/);
  assert.match(message(f), /Fix: raise it to at least 300000 ms .*stall check.*bound-ok: <reason>/);
});

test("checks.d/63-tight-bounds.sh is the only 63 check, is executable and runs this check on PARENTODO_CHECK_ROOT", () => {
  const dir = path.join(__dirname, "checks.d");
  const hook = path.join(dir, "63-tight-bounds.sh");
  assert.ok(fs.statSync(hook).mode & 0o111, "63-tight-bounds.sh is not executable");
  assert.deepEqual(fs.readdirSync(dir).filter((n) => n.startsWith("63-")), ["63-tight-bounds.sh"]);
  assert.match(fs.readFileSync(hook, "utf8"), /PARENTODO_CHECK_ROOT[\s\S]*check-tight-bounds\.js" "\$@"/);
});

test("--all exits 1 on a repo with a tight bound and 0 after the fix, called through the git-hook check", () => {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), "tight-bounds-"));
  const g = (...args) => execFileSync("git", args, { cwd: root, stdio: "ignore" });
  g("init", "-q");
  fs.mkdirSync(path.join(root, "scripts"));
  const file = path.join(root, "scripts", "x.test.js");
  fs.writeFileSync(file, "spawnSync(\"true\", [], { timeout: 15000 });\n"); // bound-ok: fixture text
  g("add", "-A");
  fs.mkdirSync(path.join(root, "scripts", "verify", "checks.d"), { recursive: true });
  for (const f of ["check-tight-bounds.js", "test-hygiene-lib.js", "checks.d/63-tight-bounds.sh"]) {
    fs.copyFileSync(path.join(__dirname, f), path.join(root, "scripts", "verify", f));
  }
  const run = () => spawnSync("bash", [path.join(root, "scripts", "verify", "checks.d", "63-tight-bounds.sh"), "--all"], {
    encoding: "utf8",
    env: { ...process.env, PARENTODO_CHECK_ROOT: root },
  });
  const red = run();
  assert.equal(red.status, 1, red.stderr);
  assert.match(red.stderr, /TIGHT_BOUND: JS_TIMEOUT is 15000 ms, below the floor of 300000 ms .* at scripts\/x\.test\.js:1\./);
  fs.writeFileSync(file, "spawnSync(\"true\", [], { timeout: 300000 });\n");
  const green = run();
  assert.equal(green.status, 0, green.stderr);
  fs.rmSync(root, { recursive: true, force: true });
});
