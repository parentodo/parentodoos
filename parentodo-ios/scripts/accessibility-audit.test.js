const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const test = require("node:test");

const scriptPath = path.join(__dirname, "accessibility-audit.sh");
const UDID = "00000000-0000-0000-0000-000000000001";
const APP_PID = 4242;

function makeFixture(t, axeBody, { appPid = APP_PID } = {}) {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), "parentodo-a11y-audit-"));
  t.after(() => fs.rmSync(root, { recursive: true, force: true }));
  const binDir = path.join(root, "bin");
  fs.mkdirSync(binDir);
  fs.writeFileSync(path.join(binDir, "axe"), `#!/bin/bash\n${axeBody}\n`, { mode: 0o755 });
  const launchctlPid = appPid === null ? "-" : String(appPid);
  fs.writeFileSync(
    path.join(binDir, "xcrun"),
    [
      "#!/bin/bash",
      'if [ "$1" = simctl ] && [ "$2" = get_app_container ]; then exit 0; fi',
      'if [ "$1" = simctl ] && [ "$2" = spawn ] && [ "$4 $5" = "launchctl list" ]; then',
      `  printf '%s\\t0\\t%s\\n' "${launchctlPid}" "UIKitApplication:com.2pac.parentodo.dev[084d][rb-legacy]"`,
      "  exit 0",
      "fi",
      "exit 1",
      "",
    ].join("\n"),
    { mode: 0o755 },
  );
  return { root, binDir };
}

function runAudit(fixture) {
  return spawnSync("bash", [scriptPath, "--udid", UDID], {
    encoding: "utf8",
    env: {
      ...process.env,
      PATH: `${fixture.binDir}${path.delimiter}${process.env.PATH}`,
      SRCROOT: fixture.root,
    },
  });
}

test("reports audit unavailable when axe cannot load SimulatorKit", (t) => {
  const fixture = makeFixture(
    t,
    [
      'echo "Failed to load essential private frameworks:" >&2',
      'echo "/Applications/Xcode-27.3.app/Contents/Developer/Library/PrivateFrameworks/SimulatorKit.framework does not exist" >&2',
      "exit 1",
    ].join("\n"),
  );
  const result = runAudit(fixture);
  assert.equal(result.status, 3, result.stdout + result.stderr);
  assert.match(result.stdout, /audit unavailable: .*SimulatorKit\.framework does not exist/);
  assert.match(result.stderr, /SimulatorKit\.framework does not exist/);
  assert.doesNotMatch(result.stdout, /Only \d+ interactive elements found/);
});

const ONE_ELEMENT_TREE = JSON.stringify([
  {
    type: "Application",
    AXLabel: "ParenTodo",
    pid: APP_PID,
    frame: { x: 0, y: 0, width: 402, height: 874 },
    children: [
      {
        type: "Button",
        AXUniqueId: "start-next-button",
        AXLabel: "Next",
        frame: { x: 16, y: 800, width: 370, height: 44 },
        children: [],
      },
    ],
  },
]);

const ZERO_FRAME_TREE = JSON.stringify([
  {
    type: "Application",
    AXLabel: "ParenTodo",
    pid: APP_PID,
    frame: { x: 0, y: 0, width: 0, height: 0 },
    children: [
      {
        type: "Button",
        AXUniqueId: "start-next-button",
        AXLabel: "Next",
        frame: { x: 0, y: 0, width: 0, height: 0 },
        children: [],
      },
    ],
  },
]);

const NO_INTERACTIVE_TREE = JSON.stringify([
  {
    type: "Application",
    AXLabel: "ParenTodo",
    pid: APP_PID,
    frame: { x: 0, y: 0, width: 402, height: 874 },
    children: [
      {
        type: "StaticText",
        AXLabel: "ParenTodo",
        frame: { x: 16, y: 100, width: 200, height: 30 },
        children: [],
      },
    ],
  },
]);

const MIXED_TREE = JSON.stringify([
  {
    type: "Application",
    AXLabel: "ParenTodo",
    pid: APP_PID,
    frame: { x: 0, y: 0, width: 402, height: 874 },
    children: [
      {
        type: "Button",
        AXUniqueId: "save-button",
        AXLabel: "Save",
        frame: { x: 16, y: 700, width: 170, height: 44 },
        children: [],
      },
      {
        type: "Button",
        AXLabel: "Cancel",
        frame: { x: 200, y: 700, width: 170, height: 44 },
        children: [],
      },
    ],
  },
]);

// The home screen the f17 gate scored on 2026-11-24: the app had launched but not drawn yet.
const HOME_SCREEN_TREE = JSON.stringify([
  {
    type: "Application",
    AXLabel: " ",
    pid: 94887,
    frame: { x: 0, y: 0, width: 466, height: 678 },
    children: [
      { type: "Button", AXLabel: "", frame: { x: 0, y: 0, width: 0, height: 0 }, children: [] },
      { type: "Button", AXUniqueId: "Maps", AXLabel: "Maps", frame: { x: 52, y: 326, width: 185, height: 162 }, children: [] },
      { type: "Slider", AXLabel: "", frame: { x: 121, y: 313, width: 28, height: 17 }, children: [] },
      { type: "Slider", AXLabel: "Horizontal scroll bar, 1 page", frame: { x: 179, y: 328, width: 30, height: 158 }, children: [] },
      { type: "Slider", AXLabel: "Horizontal scroll bar, 1 page", frame: { x: 179, y: 328, width: 30, height: 158 }, children: [] },
      { type: "Button", AXUniqueId: "Calendar", AXLabel: "Calendar", frame: { x: 52, y: 150, width: 185, height: 162 }, children: [] },
      { type: "Slider", AXLabel: "", frame: { x: 109, y: 137, width: 51, height: 17 }, children: [] },
      { type: "Slider", AXLabel: "Horizontal scroll bar, 1 page", frame: { x: 179, y: 152, width: 30, height: 158 }, children: [] },
      { type: "Slider", AXLabel: "Horizontal scroll bar, 1 page", frame: { x: 179, y: 152, width: 30, height: 158 }, children: [] },
      { type: "Button", AXLabel: "", frame: { x: 0, y: 0, width: 0, height: 0 }, children: [] },
      { type: "Button", AXUniqueId: "ParenTodo", AXLabel: "ParenTodo", frame: { x: 280, y: 151, width: 81, height: 87 }, children: [] },
      { type: "Slider", AXLabel: "", frame: { x: 163, y: 640, width: 55, height: 35 }, children: [] },
    ],
  },
]);

test("refuses to score the home screen when the app has not drawn yet", (t) => {
  const fixture = makeFixture(t, `printf '%s\\n' '${HOME_SCREEN_TREE}'`);
  const result = runAudit(fixture);
  assert.equal(result.status, 8, result.stdout + result.stderr);
  assert.match(result.stdout, /scanned another app \(pid 94887\), not com\.2pac\.parentodo\.dev \(pid 4242\)/);
  assert.doesNotMatch(result.stdout, /MISSING identifiers/);
  assert.equal(fs.existsSync(path.join(fixture.root, ".accessibility-audit-report.json")), false);
});

test("refuses to score any tree while the app is not running", (t) => {
  const fixture = makeFixture(t, `printf '%s\\n' '${ONE_ELEMENT_TREE}'`, { appPid: null });
  const result = runAudit(fixture);
  assert.equal(result.status, 8, result.stdout + result.stderr);
  assert.match(result.stdout, /com\.2pac\.parentodo\.dev is not running/);
  assert.doesNotMatch(result.stdout, /interactive elements have identifiers/);
});

test("fails the audit when an interactive element has no identifier", (t) => {
  const fixture = makeFixture(t, `printf '%s\\n' '${MIXED_TREE}'`);
  const result = runAudit(fixture);
  assert.equal(result.status, 7, result.stdout + result.stderr);
  assert.match(result.stdout, /1\/2 interactive elements MISSING identifiers/);
  assert.match(result.stdout, /Button at \(200, 700\): Cancel/);
  const report = JSON.parse(
    fs.readFileSync(path.join(fixture.root, ".accessibility-audit-report.json"), "utf8"),
  );
  assert.equal(report.total_interactive, 2);
  assert.equal(report.missing_identifier, 1);
});

test("fails the audit when the app drew a tree with no interactive element", (t) => {
  const fixture = makeFixture(t, `printf '%s\\n' '${NO_INTERACTIVE_TREE}'`);
  const result = runAudit(fixture);
  assert.equal(result.status, 6, result.stdout + result.stderr);
  assert.match(result.stdout, /audit saw no interactive element/);
  assert.doesNotMatch(result.stdout, /interactive elements have identifiers/);
  assert.equal(fs.existsSync(path.join(fixture.root, ".accessibility-audit-report.json")), false);
});

test("passes a one-element tree that has a drawn frame", (t) => {
  const fixture = makeFixture(t, `printf '%s\\n' '${ONE_ELEMENT_TREE}'`);
  const result = runAudit(fixture);
  assert.equal(result.status, 0, result.stdout + result.stderr);
  assert.match(result.stdout, /1\/1 interactive elements have identifiers/);
  const report = JSON.parse(
    fs.readFileSync(path.join(fixture.root, ".accessibility-audit-report.json"), "utf8"),
  );
  assert.equal(report.total_interactive, 1);
  assert.equal(report.with_identifier, 1);
  assert.equal(report.missing_identifier, 0);
});

test("fails the audit when the tree is empty", (t) => {
  const fixture = makeFixture(t, "printf '[]\\n'");
  const result = runAudit(fixture);
  assert.equal(result.status, 5, result.stdout + result.stderr);
  assert.match(result.stdout, /audit did not render: no element has a non-zero frame/);
  assert.doesNotMatch(result.stdout, /Only \d+ interactive elements found/);
  assert.equal(fs.existsSync(path.join(fixture.root, ".accessibility-audit-report.json")), false);
});

test("fails the audit when no element has a non-zero frame", (t) => {
  const fixture = makeFixture(t, `printf '%s\\n' '${ZERO_FRAME_TREE}'`);
  const result = runAudit(fixture);
  assert.equal(result.status, 5, result.stdout + result.stderr);
  assert.match(result.stdout, /audit did not render: no element has a non-zero frame/);
  assert.doesNotMatch(result.stdout, /interactive elements have identifiers/);
});

test("reports audit did not run when AXe is missing", (t) => {
  const fixture = makeFixture(t, "printf '[]\\n'");
  fs.rmSync(path.join(fixture.binDir, "axe"));
  const result = spawnSync("bash", [scriptPath, "--udid", UDID], {
    encoding: "utf8",
    env: {
      ...process.env,
      PATH: `${fixture.binDir}:/usr/bin:/bin`,
      SRCROOT: fixture.root,
    },
  });
  assert.equal(result.status, 2, result.stdout + result.stderr);
  assert.match(result.stdout, /audit did not run: AXe not installed/);
  assert.match(result.stdout, /brew install cameroncooke\/axe\/axe/);
  assert.doesNotMatch(result.stdout, /Only \d+ interactive elements found/);
  assert.doesNotMatch(result.stdout, /Skipping/);
});

test("reports audit did not run when the app is not installed", (t) => {
  const fixture = makeFixture(t, "printf '[]\\n'");
  fs.writeFileSync(path.join(fixture.binDir, "xcrun"), "#!/bin/bash\nexit 1\n", { mode: 0o755 });
  const result = runAudit(fixture);
  assert.equal(result.status, 2, result.stdout + result.stderr);
  assert.match(result.stdout, /audit did not run: app com\.2pac\.parentodo\.dev is not installed/);
  assert.match(result.stdout, /xcrun simctl install/);
  assert.doesNotMatch(result.stdout, /Only \d+ interactive elements found/);
});

test("reports audit did not run when axe output is not JSON", (t) => {
  const fixture = makeFixture(t, "printf 'axe version drift\\n'");
  const result = runAudit(fixture);
  assert.equal(result.status, 4, result.stdout + result.stderr);
  assert.match(result.stdout, /audit did not run: axe describe-ui output was not JSON/);
  assert.match(result.stdout, /brew upgrade axe/);
  assert.doesNotMatch(result.stdout, /Only \d+ interactive elements found/);
  assert.doesNotMatch(result.stdout, /Report saved/);
});

test("reports audit unavailable for any other axe failure", (t) => {
  const fixture = makeFixture(t, 'echo "axe crashed" >&2\nexit 2');
  const result = runAudit(fixture);
  assert.equal(result.status, 3, result.stdout + result.stderr);
  assert.match(result.stdout, /audit unavailable: axe crashed/);
  assert.match(result.stderr, /axe crashed/);
  assert.doesNotMatch(result.stdout, /Only \d+ interactive elements found/);
});
