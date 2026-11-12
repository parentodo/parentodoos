const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const test = require("node:test");

const scriptPath = path.join(__dirname, "accessibility-audit.sh");
const UDID = "00000000-0000-0000-0000-000000000001";

function makeFixture(t, axeBody) {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), "parentodo-a11y-audit-"));
  t.after(() => fs.rmSync(root, { recursive: true, force: true }));
  const binDir = path.join(root, "bin");
  fs.mkdirSync(binDir);
  fs.writeFileSync(path.join(binDir, "axe"), `#!/bin/bash\n${axeBody}\n`, { mode: 0o755 });
  fs.writeFileSync(
    path.join(binDir, "xcrun"),
    '#!/bin/bash\nif [ "$1" = simctl ] && [ "$2" = get_app_container ]; then exit 0; fi\nexit 1\n',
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
  assert.equal(result.status, 0, result.stdout + result.stderr);
  assert.match(result.stdout, /audit unavailable: axe cannot load SimulatorKit on Xcode 27\.3/);
  assert.match(result.stderr, /SimulatorKit\.framework does not exist/);
  assert.doesNotMatch(result.stdout, /Only \d+ interactive elements found/);
});

test("keeps the empty-tree outcome when axe succeeds with an empty tree", (t) => {
  const fixture = makeFixture(t, "printf '[]\\n'");
  const result = runAudit(fixture);
  assert.equal(result.status, 0, result.stdout + result.stderr);
  assert.match(result.stdout, /Only 0 interactive elements found \(min 3\)/);
  assert.doesNotMatch(result.stdout, /audit unavailable/);
});

test("reports audit unavailable for any other axe failure", (t) => {
  const fixture = makeFixture(t, 'echo "axe crashed" >&2\nexit 2');
  const result = runAudit(fixture);
  assert.equal(result.status, 0, result.stdout + result.stderr);
  assert.match(result.stdout, /audit unavailable: axe describe-ui failed \(exit 2\)/);
  assert.match(result.stderr, /axe crashed/);
  assert.doesNotMatch(result.stdout, /Only \d+ interactive elements found/);
});
