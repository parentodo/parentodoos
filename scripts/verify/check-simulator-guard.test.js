// SIMULATOR-GUARD: the review of fix/build-guards (head c353ebbb) found that only local-build.sh and build-slot.sh kept
// the M4 on the iPhone Duo; xcodebuild-test.sh, ui-test-simulator.js select, verify-onboarding.sh, local-dev.sh and
// figma-compare.sh still reached other devices. The fixtures in scripts/verify/fixtures/simulator-guard/ are those files
// as commit c353ebbb had them.
const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const test = require("node:test");
const { spawnSync } = require("node:child_process");
const { check, scan } = require("./check-simulator-guard");

const REPO = path.resolve(__dirname, "../..");
const FIXTURES = path.join(__dirname, "fixtures", "simulator-guard");
const UNGUARDED_AT_MISTAKE = {
  "scripts/build/xcodebuild-test.sh": "xcodebuild-test-c353ebbb.sh.fixture",
  "scripts/build/ui-test-simulator.js": "ui-test-simulator-c353ebbb.js.fixture",
  ".agents/skills/verify-onboarding/scripts/verify-onboarding.sh": "verify-onboarding-c353ebbb.sh.fixture",
  "scripts/dev/local-dev.sh": "local-dev-c353ebbb.sh.fixture",
  "scripts/release/figma-compare.sh": "figma-compare-c353ebbb.sh.fixture",
};
// Round-2 review, finding 4: open-simulator-gui.sh took any UDID and opened (so booted) it, and its -CurrentDeviceUDID was not
// a pick the check knew. The fixture is the file as commit c031f007 had it.
const UNGUARDED_AT_C031F007 = { "scripts/build/open-simulator-gui.sh": "open-simulator-gui-c031f007.sh.fixture" };

function sandbox(t, files) {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "simulator-guard-"));
  t.after(() => fs.rmSync(dir, { recursive: true, force: true }));
  for (const [rel, text] of Object.entries(files)) {
    fs.mkdirSync(path.dirname(path.join(dir, rel)), { recursive: true });
    fs.writeFileSync(path.join(dir, rel), text);
  }
  spawnSync("git", ["init", "-q", dir]);
  spawnSync("git", ["-C", dir, "add", "-A"]);
  return dir;
}

test("each entry point the review named fails the check as commit c353ebbb had it", (t) => {
  const dir = sandbox(t, Object.fromEntries(Object.entries(UNGUARDED_AT_MISTAKE).map(([rel, name]) => [rel, fs.readFileSync(path.join(FIXTURES, name), "utf8")])));
  const findings = check(dir);
  for (const rel of Object.keys(UNGUARDED_AT_MISTAKE)) {
    assert.ok(findings.some((line) => line.startsWith(`SIMULATOR-GUARD: ${rel} picks a simulator without the M4 guard`) && /at .+:\d+\. Fix: /.test(line)), `${rel} not reported:\n${findings.join("\n")}`);
  }
});

test("open-simulator-gui.sh as commit c031f007 had it fails the check at its -CurrentDeviceUDID line", (t) => {
  const dir = sandbox(t, Object.fromEntries(Object.entries(UNGUARDED_AT_C031F007).map(([rel, name]) => [rel, fs.readFileSync(path.join(FIXTURES, name), "utf8")])));
  const findings = check(dir);
  assert.equal(findings.length, 1, findings.join("\n"));
  assert.match(findings[0], /^SIMULATOR-GUARD: scripts\/build\/open-simulator-gui\.sh picks a simulator without the M4 guard, .* at scripts\/build\/open-simulator-gui\.sh:\d+\. Fix: /);
  const line = Number(/open-simulator-gui\.sh:(\d+)\./.exec(findings[0])[1]);
  assert.match(fs.readFileSync(path.join(FIXTURES, UNGUARDED_AT_C031F007["scripts/build/open-simulator-gui.sh"]), "utf8").split("\n")[line - 1], /-CurrentDeviceUDID/);
});

test("today's tree passes, through the checks.d runner as the hooks call it", () => {
  const result = spawnSync("bash", [path.join(REPO, "scripts/verify/checks.d/75-simulator-guard.sh"), "--all"], { cwd: REPO, encoding: "utf8", env: { ...process.env, PARENTODO_CHECK_ROOT: REPO } });
  assert.equal(result.status, 0, result.stderr);
});

test("a picker counts in shell and node; advice in quotes, comments and generic destinations do not", () => {
  assert.ok(scan("a.sh", 'xcrun simctl boot "$udid"\n').pick);
  assert.ok(scan("a.sh", 'xcodebuild test -destination "platform=iOS Simulator,name=iPhone 16"\n').pick);
  assert.ok(scan("a.js", 'spawnSync("xcrun", ["simctl", "install", udid, app]);\n').pick);
  assert.ok(scan("a.py", 'subprocess.run(["xcodebuild", "-destination", dest])\n').pick);
  assert.ok(scan("a.sh", 'xcrun simctl bootstatus "$udid" -b\n').pick);
  assert.ok(scan("a.sh", 'open -a Simulator --args -CurrentDeviceUDID "$udid"\n').pick);
  assert.ok(scan("a.js", 'spawnSync("open", ["-a", "Simulator", "--args", "-CurrentDeviceUDID", udid]);\n').pick);
  assert.equal(scan("a.sh", 'echo "boot one: xcrun simctl boot <udid>"\n').pick, 0);
  assert.equal(scan("a.sh", "# xcrun simctl boot X\n").pick, 0);
  assert.equal(scan("a.sh", "xcodebuild build -destination 'generic/platform=iOS Simulator'\n").pick, 0);
});

test("the guard counts only as a call: a comment naming it, or a call through another script, does not", (t) => {
  const picker = 'xcrun simctl boot "$udid"\n';
  const dir = sandbox(t, {
    "scripts/commented.sh": "# m4_simulator would go here\n" + picker,
    "scripts/delegated.sh": 'udid="$(node scripts/build/ui-test-simulator.js select)"\n' + picker,
    "scripts/guarded.sh": 'udid="$(m4_simulator demo "$udid")" || exit 2\n' + picker,
    "scripts/guarded.js": 'const { m4Simulator } = require("../build/lib/m4-simulator");\nconst udid = m4Simulator("demo", "");\nspawnSync("xcrun", ["simctl", "boot", udid]);\n',
    "scripts/picker.test.js": 'spawnSync("xcrun", ["simctl", "boot", udid]);\n',
  });
  const reported = check(dir).map((line) => line.split(" ")[1]).sort();
  assert.deepEqual(reported, ["scripts/commented.sh", "scripts/delegated.sh"]);
});

test("a test fixture helper (*.fixture.js), which only tests load, is out of scope like a test file", (t) => {
  const dir = sandbox(t, {
    "scripts/build/local-build.fixture.js": 'const stub = "if [ \\"$1 $2\\" = \\"simctl launch\\" ]";\nspawnSync("xcrun", ["simctl", "boot", udid]);\n',
    "scripts/build/picker.js": 'spawnSync("xcrun", ["simctl", "boot", udid]);\n',
  });
  assert.deepEqual(check(dir).map((line) => line.split(" ")[1]), ["scripts/build/picker.js"]);
});
