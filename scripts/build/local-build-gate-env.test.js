const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const test = require("node:test");
const { writeExecutable, makeFixture, runLocalBuild } = require("./local-build.fixture");

// gate-runner.js gives its rows MERGE_GATE=true, but a --gate run by hand had only local-build.sh's own unexported
// variable, so its preflight-doctor.sh read the script test stamp and its run-checks.sh the recorded check passes.
test("local-build.sh --gate gives preflight-doctor.sh and run-checks.sh MERGE_GATE=true, and a lane build does not", async (t) => {
  const record = (name) => `#!/bin/bash\nprintf '${name} %s\\n' "\${MERGE_GATE-unset}" >> "$GATE_ENV_LOG"\nexit 0\n`;
  const fixture = makeFixture(t, { preflightContents: record("preflight-doctor.sh") });
  writeExecutable(path.join(fixture.root, "scripts", "verify", "run-checks.sh"), record("run-checks.sh"));
  const log = path.join(fixture.root, "gate-env.log");
  const seen = async (args) => {
    fs.rmSync(log, { force: true });
    const result = await runLocalBuild(fixture, { args: [...args, "--phase", "rules,functions"], environment: { GATE_ENV_LOG: log } });
    assert.equal(result.status, 0, result.stdout + result.stderr);
    return fs.readFileSync(log, "utf8").trim().split("\n").map((line) => line.split(" ")).sort();
  };

  assert.deepEqual(await seen(["--gate"]), [["preflight-doctor.sh", "true"], ["run-checks.sh", "true"]]);
  const lane = await seen([]);
  assert.deepEqual(lane.map(([name]) => name), ["preflight-doctor.sh", "run-checks.sh"]);
  for (const [name, value] of lane) assert.notEqual(value, "true", name + " saw MERGE_GATE=true in a lane build");
});

// A matching .xcodegen.signature in DerivedData skips xcodegen. It does not cover project.pbxproj, so a hand-edited
// project (a test file dropped from its target) would build in the merge gate.
test("local-build.sh --gate regenerates the Xcode project over a matching signature and still writes it", async (t) => {
  const fixture = makeFixture(t);
  const signature = path.join(fixture.root, "dd", ".xcodegen.signature");
  const calls = () => (fs.existsSync(fixture.xcodegenLog) ? fs.readFileSync(fixture.xcodegenLog, "utf8").trim().split("\n").filter(Boolean).length : 0);
  const build = async (args) => {
    const result = await runLocalBuild(fixture, { args: ["--skip-preflight", "--phase", "app", ...args], callerPath: path.join(fixture.root, "dd") });
    assert.equal(result.status, 0, result.stdout + result.stderr);
    return result.stdout;
  };

  await build([]);
  assert.equal(calls(), 1);
  assert.ok(fs.existsSync(signature), "a lane build wrote no signature");
  await build(["--gate"]);
  assert.equal(calls(), 2, "the merge gate skipped xcodegen on a matching signature");
  fs.rmSync(signature);
  await build(["--gate"]);
  assert.equal(calls(), 3);
  assert.match(await build([]), /skipping xcodegen/);
  assert.equal(calls(), 3, "a lane build did not use the signature the merge gate wrote");
});
