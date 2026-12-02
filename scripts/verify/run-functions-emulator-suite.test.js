const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const { sealedEnv } = require("../build/lib/test-env");

const SCRIPT = path.join(__dirname, "run-functions-emulator-suite.sh");

function runWithFakeFirebase(args, firebaseExit = 0, environment = {}) {
  const bin = fs.mkdtempSync(path.join(os.tmpdir(), "functions-suite-test-"));
  const calls = path.join(bin, "calls.log");
  fs.writeFileSync(path.join(bin, "firebase"), `#!/bin/bash\necho "FUNCTIONS_DISCOVERY_TIMEOUT=${"$"}{FUNCTIONS_DISCOVERY_TIMEOUT-unset} $@" >> "${calls}"\nexit ${firebaseExit}\n`, { mode: 0o755 });
  // A real emulator listening at the offset on this Mac must not hold up these cases.
  fs.writeFileSync(path.join(bin, "lsof"), "#!/bin/bash\nexit 1\n", { mode: 0o755 });
  const result = spawnSync("bash", [SCRIPT, ...args], {
    encoding: "utf8",
    env: sealedEnv({ PATH: `${bin}:${process.env.PATH}`, PARENTODO_EMULATOR_LEASE_DIR: bin, ...environment }),
  });
  const invoked = fs.existsSync(calls) ? fs.readFileSync(calls, "utf8") : "";
  fs.rmSync(bin, { recursive: true, force: true });
  return { ...result, invoked };
}

test("an offset that puts the Functions emulator on Node fetch's blocked port 5061 is refused before any emulator starts", () => {
  const result = runWithFakeFirebase(["--port-offset", "60"]);
  assert.equal(result.status, 2, result.stderr);
  assert.match(result.stderr, /functions.*5061/);
  assert.equal(result.invoked, "");
});

test("a usable offset starts the emulators from the offset single-database config", () => {
  const result = runWithFakeFirebase(["--port-offset", "70"]);
  assert.equal(result.status, 0, result.stderr);
  assert.match(result.invoked, /emulators:exec --config \S+\.firebase-emulators\.functions-suite\.\d+\.json --only auth,firestore,functions/);
  assert.match(result.invoked, /FUNCTIONS_EMULATOR_HOST=127\.0\.0\.1:5071/);
});

// firebase-tools drops a request whose new function worker does not load within FUNCTIONS_DISCOVERY_TIMEOUT s; the
// gate's functions suite gets the same 450 s as every emulator-lib.sh start.
test("the suite gives a cold function worker at least 450 s to load, and a caller can only raise it", () => {
  for (const [caller, limit] of [[undefined, "450"], ["", "450"], ["90", "450"], ["abc", "450"], ["900", "900"], ["2147483", "2147483"], ["3000000", "2147483"], ["99999999999", "2147483"]]) {
    const result = runWithFakeFirebase(["--port-offset", "70"], 0, caller === undefined ? {} : { FUNCTIONS_DISCOVERY_TIMEOUT: caller });
    assert.equal(result.status, 0, result.stderr);
    assert.match(result.invoked, new RegExp(`^FUNCTIONS_DISCOVERY_TIMEOUT=${limit} emulators:exec `), String(caller));
  }
});

test("every Firestore trigger is warmed before node --test, and a failed warm-up stops the suites", () => {
  const result = runWithFakeFirebase(["--port-offset", "70"]);
  assert.equal(result.status, 0, result.stderr);
  assert.match(
    result.invoked,
    /env FIRESTORE_EMULATOR_HOST=127\.0\.0\.1:8150 \S+ \S+ node \S+\/warm-emulator-triggers\.js \S+parentodo-functions-suite-log\.\S+ parentodo-4e4c6 && env FIRESTORE_EMULATOR_HOST=127\.0\.0\.1:8150 \S+ \S+ node --test /,
  );
});

// Row 5 of the Guide gate failed twice on account-deletion.integration.test.js (different tests) with the callable
// returning inProgress. Each later file runs in its own node --test call, and the emulator must go quiet between them.
test("the account deletion files run one file at a time, each after the emulator goes quiet", () => {
  const result = runWithFakeFirebase(["--port-offset", "70"]);
  assert.equal(result.status, 0, result.stderr);
  for (const file of ["family-purge", "account-deletion", "formal-account-deletion-replay"]) {
    assert.ok(result.invoked.includes(`node --test test/${file}.integration.test.js`), file);
    assert.doesNotMatch(result.invoked, /--test [^;&]*' '/, "an empty argument reaches node");
  }
  assert.match(result.invoked, /node \S*wait-emulator-quiet\.js \S*parentodo-functions-suite-log\.\S+/);
  assert.ok(result.invoked.indexOf("node --test test/family-purge") < result.invoked.indexOf("wait-emulator-quiet"), "the quiet wait comes after the file");
});

test("a failing emulator run fails the script through the output copy the warm-up reads", () => {
  const result = runWithFakeFirebase(["--port-offset", "70"], 3);
  assert.equal(result.status, 3, result.stderr);
});
