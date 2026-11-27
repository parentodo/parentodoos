const assert = require("node:assert/strict");
const test = require("node:test");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { spawnSync, execFileSync } = require("node:child_process");

const { scan, inScope, message } = require("./check-tight-bounds.js");

const hits = (file, text) => scan(file, text).map((f) => f.form + ":" + f.line + ":" + +f.seconds.toPrecision(6));
const SW = "parentodo-ios/ParentodoTests/FooTests.swift";
const UI = "parentodo-ios/ParentodoUITests/UserFlowUITests.swift";
const JS = "scripts/build/x.test.js";

// Fixture lines are copied from the tree at e85b7071 / a9876e79 (before the owner order of 2026-11-26 widened them),
// or are the probes of review r1 (/Volumes/Build/Work/lanes/review-timeouts-relax.md, F1-F3).

test("SWIFT_TIMEOUT: a numeric, TimeInterval, Double or Duration timeout below 60 s is refused; 60 s passes", () => {
  assert.deepEqual(hits(UI, "        XCTAssertTrue(saveButton.waitForExistence(timeout: 10))"), ["SWIFT_TIMEOUT:1:10"]); // bound-ok: fixture text
  assert.deepEqual(hits(UI, "    func waitUntilEnabled(_ element: XCUIElement, timeout: TimeInterval = 10) {"), ["SWIFT_TIMEOUT:1:10"]); // bound-ok: fixture text
  assert.deepEqual(hits(SW, "        wait(for: [expectation], timeout: 2.0)"), ["SWIFT_TIMEOUT:1:2"]); // bound-ok: fixture text
  assert.deepEqual(hits(SW, "func w(timeout: Duration = .seconds(2)) async {}"), ["SWIFT_TIMEOUT:1:2"]); // bound-ok: fixture text
  assert.deepEqual(hits(SW, "func w(timeout: Double = 2) {}"), ["SWIFT_TIMEOUT:1:2"]); // bound-ok: fixture text
  assert.deepEqual(hits(SW, "        timeout: Duration = .seconds(30)"), ["SWIFT_TIMEOUT:1:30"]); // bound-ok: fixture text
  assert.deepEqual(hits(SW, "    try await waitFor(timeout: .milliseconds(500)) { done }"), ["SWIFT_TIMEOUT:1:0.5"]); // bound-ok: fixture text
  assert.deepEqual(hits(SW, "    timeoutNanoseconds: UInt64 = 500_000_000,"), ["SWIFT_TIMEOUT:1:0.5"]); // bound-ok: fixture text
  assert.deepEqual(hits(UI, "        XCTAssertTrue(saveButton.waitForExistence(timeout: 60))"), []); // bound-ok: fixture text
  assert.deepEqual(hits(SW, "    timeoutNanoseconds: UInt64 = 60_000_000_000,"), []);
});

test("SWIFT_DEADLINE and SWIFT_CLOCK_NOW: a deadline from the clock or Date() below 60 s is refused", () => {
  assert.deepEqual(hits(SW, "        let deadline = ContinuousClock.now.advanced(by: .seconds(10))"), ["SWIFT_DEADLINE:1:10", "SWIFT_CLOCK_NOW:1:10"]); // bound-ok: fixture text
  assert.deepEqual(hits(SW, "        let deadline = clock.now + .seconds(2)"), ["SWIFT_DEADLINE:1:2", "SWIFT_CLOCK_NOW:1:2"]); // bound-ok: fixture text
  assert.deepEqual(hits(SW, "    let deadline = Date().addingTimeInterval(15)"), ["SWIFT_DEADLINE:1:15"]); // bound-ok: fixture text
  assert.deepEqual(hits(UI, "        let deadline: DispatchTime = .now() + 30"), ["SWIFT_DEADLINE:1:30", "SWIFT_CLOCK_NOW:1:30"]); // bound-ok: fixture text
  assert.deepEqual(hits(SW, "    while ContinuousClock.now < ContinuousClock.now.advanced(by: .seconds(2)) {}"), ["SWIFT_CLOCK_NOW:1:2"]); // bound-ok: fixture text
  assert.deepEqual(hits(SW, "        let deadline = ContinuousClock.now.advanced(by: .seconds(60))"), []);
  assert.deepEqual(hits(SW, "    let deadline = Date().addingTimeInterval(2 * 60)"), []);
  // Date arithmetic on a fixture date is not a deadline.
  assert.deepEqual(hits(SW, "    private var purgeAt: Date { now.addingTimeInterval(30 * 24 * 60 * 60) }"), []);
  assert.deepEqual(hits(SW, "                pendingPurgeAt: now.addingTimeInterval(1),"), []);
});

test("SWIFT_TIMELIMIT and PLAN_ALLOWANCE: the 5 min replay limit and the 60 s plan allowance are refused", () => {
  assert.deepEqual(
    hits("parentodo-ios/ParentodoTests/FormalAnchorGraphReplayTests.swift", '@Suite("Formal anchor graph replay", .serialized, .timeLimit(.minutes(5)))'), // bound-ok: fixture text
    ["SWIFT_TIMELIMIT:1:300"],
  );
  assert.deepEqual(hits("parentodo-ios/Parentodo.xctestplan", '    "defaultTestExecutionTimeAllowance" : 60'), ["PLAN_ALLOWANCE:1:60"]);
  assert.deepEqual(hits("parentodo-ios/Parentodo.xctestplan", '    "defaultTestExecutionTimeAllowance" : 300'), []);
});

test("JS_TIMEOUT: timeout and timeoutMs as key, default or assignment, this.timeout() and exponent literals are refused", () => {
  assert.deepEqual(hits(JS, "  const r = spawnSync(\"bash\", [LIB], { encoding: \"utf8\", timeout: 15000 });"), ["JS_TIMEOUT:1:15"]); // bound-ok: fixture text
  assert.deepEqual(hits(JS, "async function waitFor(read, { timeoutMs = 5000 } = {}) {"), ["JS_TIMEOUT:1:5"]); // bound-ok: fixture text
  assert.deepEqual(hits(JS, "  await waitFor(read, { timeoutMs: 5000 });"), ["JS_TIMEOUT:1:5"]); // bound-ok: fixture text
  assert.deepEqual(hits(JS, "  this.timeout(5000);"), ["JS_TIMEOUT:1:5"]); // bound-ok: fixture text
  assert.deepEqual(hits(JS, "  spawnSync(cmd, args, { timeout: 1e4 });"), ["JS_TIMEOUT:1:10"]); // bound-ok: fixture text
  assert.deepEqual(hits(JS, "  spawnSync(cmd, args, { timeout: 60 * 1000 });"), ["JS_TIMEOUT:1:60"]); // bound-ok: fixture text
  assert.deepEqual(hits(JS, "  const r = spawnSync(\"bash\", [LIB], { timeout: 300_000 });"), []);
  assert.deepEqual(hits(JS, "  spawnSync(cmd, args, { timeout: 0 });"), []);
});

test("JS_DEADLINE and SHELL_DEADLINE: a deadline from the clock below 300 s is refused", () => {
  assert.deepEqual(hits(JS, "  const deadline = Date.now() + 15000;"), ["JS_DEADLINE:1:15"]); // bound-ok: fixture text
  assert.deepEqual(hits("scripts/dev/x.sh", 'deadline=$((SECONDS + 30))'), ["SHELL_DEADLINE:1:30"]); // bound-ok: fixture text
  assert.deepEqual(hits(JS, "  const deadline = Date.now() + 600000;"), []);
});

test("ENV_DEFAULT: a TIMEOUT, SECONDS or _MS default below 300 s is refused, in ms when the name ends in _MS", () => {
  assert.deepEqual(hits("scripts/build/build-slot.sh", 'LOCK_TIMEOUT_SECONDS="${BUILD_SLOT_LOCK_TIMEOUT_SECONDS:-120}"'), ["ENV_DEFAULT:1:120"]); // bound-ok: fixture text
  assert.deepEqual(hits("scripts/verify/warm-emulator-triggers.js", "const seconds = Number(process.env.PARENTODO_EMULATOR_WARMUP_SECONDS || 120);"), ["ENV_DEFAULT:1:120"]); // bound-ok: fixture text
  assert.deepEqual(hits("scripts/x.sh", 'wait_ms="${FOO_TIMEOUT_MS:-5000}"'), ["ENV_DEFAULT:1:5"]); // bound-ok: fixture text
  assert.deepEqual(hits("scripts/x.js", "const ms = Number(process.env.FOO_TIMEOUT_MS || 5000);"), ["ENV_DEFAULT:1:5"]); // bound-ok: fixture text
  assert.deepEqual(hits("scripts/x.js", "const s = Number(process.env.FOO_TIMEOUT_SECONDS ?? 15);"), ["ENV_DEFAULT:1:15"]); // bound-ok: fixture text
  assert.deepEqual(hits("scripts/x.sh", ': "${FOO_TIMEOUT:=15}"'), ["ENV_DEFAULT:1:15"]); // bound-ok: fixture text
  assert.deepEqual(hits("scripts/build/build-slot.sh", 'WAIT_SECONDS="${BUILD_SLOT_WAIT_SECONDS:-3600}"'), []);
  assert.deepEqual(hits("scripts/x.js", "const ms = Number(process.env.FOO_TIMEOUT_MS || 300000);"), []);
});

test("a same-line bound-ok comment with a reason keeps a low value; a bare marker and a comment-only line do not count", () => {
  assert.deepEqual(hits(UI, "XCTAssertFalse(banner.waitForExistence(timeout: 1)) // bound-ok: negative wait"), []);
  assert.deepEqual(hits(UI, "XCTAssertFalse(banner.waitForExistence(timeout: 1)) // bound-ok:"), ["SWIFT_TIMEOUT:1:1"]); // bound-ok: fixture text
  assert.deepEqual(hits(UI, "// waits with timeout: 1 are refused"), []); // bound-ok: fixture text
});

test("scripts (.sh .js .mjs .cjs) and test files are in scope; fixtures, node_modules and product code are not", () => {
  assert.equal(inScope("scripts/build/build-slot.sh"), true);
  assert.equal(inScope("scripts/build/helper.mjs"), true);
  assert.equal(inScope("scripts/build/helper.cjs"), true);
  assert.equal(inScope("functions/test/telemetry.test.js"), true);
  assert.equal(inScope("parentodo-ios/ParentodoTests/FooTests.swift"), true);
  assert.equal(inScope("scripts/verify/fixtures/static-checks/run-functions-emulator-suite.a.sh.txt"), false);
  assert.equal(inScope("scripts/node_modules/x/index.js"), false);
  assert.equal(inScope("functions/src/index.js"), false);
});

test("the message quotes the site, states the value and the floor, and names the fix", () => {
  const [f] = scan(JS, "  spawnSync(cmd, args, { timeout: 30000 });"); // bound-ok: fixture text
  assert.match(message(f), /^TIGHT_BOUND: JS_TIMEOUT "timeout: 30000" is 30 s, below the floor of 5 min/); // bound-ok: fixture text
  assert.match(message(f), /Fix: raise it to at least 5 min .*stall check.*bound-ok: <reason>/);
});

test("checks.d/64-tight-bounds.sh is the only 64 check, is executable and runs this check on PARENTODO_CHECK_ROOT", () => {
  const dir = path.join(__dirname, "checks.d");
  const hook = path.join(dir, "64-tight-bounds.sh");
  assert.ok(fs.statSync(hook).mode & 0o111, "64-tight-bounds.sh is not executable");
  assert.deepEqual(fs.readdirSync(dir).filter((n) => n.startsWith("64-")), ["64-tight-bounds.sh"]);
  assert.match(fs.readFileSync(hook, "utf8"), /PARENTODO_CHECK_ROOT[\s\S]*check-tight-bounds\.js" "\$@"/);
});

test("--all exits 1 on a repo with a tight bound and 0 after the fix, called through the git-hook check", () => {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), "tight-bounds-"));
  const g = (...args) => execFileSync("git", args, { cwd: root, stdio: "ignore" });
  g("init", "-q");
  fs.mkdirSync(path.join(root, "scripts", "verify", "checks.d"), { recursive: true });
  fs.mkdirSync(path.join(root, "scripts", "verify", "lib"));
  for (const f of ["check-tight-bounds.js", "test-hygiene-lib.js", "lib/changed-paths.js", "lib/select.js", "checks.d/64-tight-bounds.sh"]) {
    fs.copyFileSync(path.join(__dirname, f), path.join(root, "scripts", "verify", f));
  }
  const file = path.join(root, "scripts", "x.test.js");
  fs.writeFileSync(file, "spawnSync(\"true\", [], { timeout: 15000 });\n"); // bound-ok: fixture text
  g("add", "-A");
  const run = () => spawnSync("bash", [path.join(root, "scripts", "verify", "checks.d", "64-tight-bounds.sh"), "--all"], {
    encoding: "utf8",
    env: { ...process.env, PARENTODO_CHECK_ROOT: root },
  });
  const red = run();
  assert.equal(red.status, 1, red.stderr);
  assert.match(red.stderr, /TIGHT_BOUND: JS_TIMEOUT "timeout: 15000" is 15 s, below the floor of 5 min .* at scripts\/x\.test\.js:1\./); // bound-ok: fixture text
  fs.writeFileSync(file, "spawnSync(\"true\", [], { timeout: 300000 });\n");
  const green = run();
  assert.equal(green.status, 0, green.stderr);
  fs.rmSync(root, { recursive: true, force: true });
});
