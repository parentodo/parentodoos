const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const test = require("node:test");
const { writeExecutable, makeFixture, runLocalBuild } = require("./local-build.fixture");

const REPO = path.resolve(__dirname, "../..");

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

// Pre-review attack r3 of gate-no-stamp, G6: find does not descend into a start point that is a symlink, so a planted
// Intermediates.noindex link kept the stamps.
test("local-build.sh --gate removes the gate-stamp.sh stamps behind a symlinked Intermediates.noindex", async (t) => {
  const fixture = makeFixture(t);
  const dd = path.join(fixture.root, "dd");
  const elsewhere = path.join(fixture.root, "elsewhere");
  const stamp = path.join(elsewhere, "Parentodo.build", "gate-test-only-symbols.stamp");
  fs.mkdirSync(path.dirname(stamp), { recursive: true });
  fs.writeFileSync(stamp, "digest\n");
  fs.mkdirSync(path.join(dd, "Build"), { recursive: true });
  fs.symlinkSync(elsewhere, path.join(dd, "Build", "Intermediates.noindex"));
  const result = await runLocalBuild(fixture, { args: ["--skip-preflight", "--phase", "app", "--gate"], callerPath: dd });
  assert.equal(result.status, 0, result.stdout + result.stderr);
  assert.ok(!fs.existsSync(stamp), "the merge gate kept a stamp behind a symlinked Intermediates.noindex");
});

// gate-stamp.sh skips the [Lint] SwiftLint and [Arch] Detect Test-Only Symbols phases on a stamp in DerivedData. The
// slot keeps its DerivedData, so the train-4 merge gate skipped the test-only symbol detector on a lane build's stamp.
test("local-build.sh --gate runs the gate-stamp.sh build phases over a lane build's stamp, and lane builds still skip", async (t) => {
  const fixture = makeFixture(t);
  const dd = path.join(fixture.root, "dd");
  const detectorLog = path.join(fixture.root, "detector.log");
  fs.copyFileSync(path.join(REPO, "parentodo-ios", "scripts", "gate-stamp.sh"), path.join(fixture.iosDir, "scripts", "gate-stamp.sh"));
  writeExecutable(path.join(fixture.binDir, "python3"), '#!/bin/bash\necho ran >> "$DETECTOR_LOG"\n');
  const xcodebuild = path.join(fixture.binDir, "xcodebuild");
  writeExecutable(path.join(fixture.binDir, "xcodebuild-stub"), fs.readFileSync(xcodebuild, "utf8"));
  writeExecutable(xcodebuild, `#!/bin/bash
set -eu
if [ "$1" = build ] || [ "$1" = build-for-testing ]; then
  dfd="${dd}/Build/Intermediates.noindex/Parentodo.build/Debug-iphonesimulator/Parentodo.build/DerivedSources"
  mkdir -p "$dfd"
  (cd "${fixture.iosDir}" && DERIVED_FILE_DIR="$dfd" /bin/bash scripts/gate-stamp.sh run test-only-symbols Parentodo/Sources -- python3 scripts/detect-test-only-symbols.sh Parentodo/Sources)
fi
exec "${path.join(fixture.binDir, "xcodebuild-stub")}" "$@"
`);
  const detected = () => (fs.existsSync(detectorLog) ? fs.readFileSync(detectorLog, "utf8").trim().split("\n").filter(Boolean).length : 0);
  const build = async (args) => {
    const result = await runLocalBuild(fixture, { args: ["--skip-preflight", "--phase", "app", ...args], callerPath: dd, environment: { DETECTOR_LOG: detectorLog } });
    assert.equal(result.status, 0, result.stdout + result.stderr);
  };

  await build([]);
  const first = detected();
  assert.ok(first > 0, "the lane build ran no detector");
  await build([]);
  assert.equal(detected(), first, "a lane build did not skip on its own stamp");
  await build(["--gate"]);
  assert.ok(detected() > first, "the merge gate skipped the test-only symbol detector on a lane build's stamp");
  const afterGate = detected();
  await build([]);
  assert.equal(detected(), afterGate, "a lane build did not use the stamp the merge gate wrote");
});
