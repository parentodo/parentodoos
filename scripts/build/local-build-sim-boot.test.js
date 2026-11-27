const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const test = require("node:test");
const { writeExecutable, makeFixture, runLocalBuild, PRIMARY_SIM } = require("./local-build.fixture");

// local-build.sh:441 at ff8c6a0c: bash "$SCRIPT_DIR/sim-guard.sh" boot "$SIMULATOR_ID" || true. A refused boot (exit 4,
// three simulators already booted) was thrown away, and the run went on to install on a simulator it had not booted.
// sim-guard.sh, xcodebuild and xcrun are the fixture's stubs: no simulator starts.
const installs = (fixture) => (fs.existsSync(fixture.xcrunLog) ? fs.readFileSync(fixture.xcrunLog, "utf8") : "").split("\n").filter((line) => line.includes("simctl install"));

test("local-build stops when sim-guard refuses to boot the simulator, and installs nothing", async (t) => {
  const booted = makeFixture(t);
  const control = await runLocalBuild(booted);
  assert.equal(control.status, 0, control.stdout + control.stderr);
  assert.equal(installs(booted).length, 1, "with a booted simulator the app is installed once");

  const refused = makeFixture(t);
  writeExecutable(path.join(refused.root, "scripts", "build", "sim-guard.sh"),
    '#!/bin/bash\n[ "$1" = boot ] || exit 0\necho "[sim-guard] refusing to boot $2: 3 simulators already booted. Run: scripts/build/sim-guard.sh shutdown --stale" >&2\nexit 4\n');
  const result = await runLocalBuild(refused);
  const output = result.stdout + result.stderr;
  assert.equal(result.status, 1, output);
  assert.match(output, new RegExp("ERROR: sim-guard\\.sh boot " + PRIMARY_SIM + " ended with exit 4"));
  assert.deepEqual(installs(refused), [], "the app was installed after the boot was refused");
});
