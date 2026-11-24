// The functions emulator suites (functions/test/*.integration.test.js, scripts/verify/run-functions-emulator-suite.sh) hold
// the server lifecycle cases (Q-07 restore, the F17 pins, Guide upgrade, anchors). Until this test the full merge gate
// and the release receipts ran only the unit tests (cd functions && npm test): a full gate log on 110d60c7 has no line
// from dmv2-emulator.integration.test.js. Every path that runs the Functions unit tests must run the emulator suites too,
// on a port offset no other emulator set in the same gate or on the same Mac uses.
const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const { GATES } = require("./diff-risk");

const REPO = path.resolve(__dirname, "../..");
const read = (file) => fs.readFileSync(path.join(REPO, file), "utf8");
const SUITE = "scripts/verify/run-functions-emulator-suite.sh";
const STEP = new RegExp("^" + SUITE.replace(/[.]/g, "\\.") + " --port-offset (\\d+)$");

// The ports the suite opens at offset 0: firebase.rules-test.json plus the defaults the suite script fills in.
function suitePorts(offset) {
  const config = JSON.parse(read("firebase.rules-test.json"));
  const filled = read(SUITE).match(/Object\.entries\((\{ hub: \d+[^}]*\})\)/);
  assert.ok(filled, SUITE + " no longer fills in hub, logging, eventarc and tasks the way this test reads them");
  const defaults = Function("return " + filled[1])();
  const ports = { ...defaults };
  for (const [name, value] of Object.entries(config.emulators)) if (typeof value?.port === "number") ports[name] = value.port;
  return Object.values(ports).map((port) => port + offset);
}

// Each emulator set that can run beside the gate's suite: the build-slot offsets local-build leases, the default suite,
// and the fixed offsets of the rules and lifecycle suites (their OFFSET= default).
function takenPorts() {
  const table = spawnSync("bash", ["-c", 'source scripts/dev/emulator-ports.sh; echo "${EMU_PORT_BASES[*]}"; echo "${EMU_DEFAULT_PORTS[*]} ${EMU_BAD_PORTS[*]}"; echo "$EMU_OFFSET_MIN $EMU_OFFSET_MAX $EMU_OFFSET_STEP"'], { cwd: REPO, encoding: "utf8" });
  assert.equal(table.status, 0, table.stderr);
  const [bases, fixed, range] = table.stdout.trim().split("\n").map((line) => line.split(" ").map(Number));
  const taken = new Map(fixed.map((port) => [port, "a Firebase default or a port Node fetch refuses"]));
  for (let offset = range[0]; offset <= range[1]; offset += range[2]) {
    for (const base of bases) taken.set(base + offset, "build-slot offset " + offset);
  }
  for (const script of ["scripts/verify/run-rules-suite.sh", "scripts/verify/run-lifecycle-equivalence.sh"]) {
    const offset = Number(read(script).match(/^OFFSET=(\d+)$/m)[1]);
    for (const port of suitePorts(offset)) taken.set(port, script + " at offset " + offset);
  }
  for (const port of suitePorts(0)) taken.set(port, "the default-offset suite");
  return taken;
}

function gateOffset(steps) {
  const matches = steps.map((step) => step.match(STEP)).filter(Boolean);
  assert.equal(matches.length, 1, "expected one step '" + SUITE + " --port-offset N' in: " + steps.join("; "));
  return Number(matches[0][1]);
}

test("the full merge gate runs the functions emulator suites", () => {
  gateOffset(GATES.full);
});

test("the gate's emulator suite offset collides with no other emulator set", () => {
  const taken = takenPorts();
  const offset = gateOffset(GATES.full);
  const clashes = suitePorts(offset).filter((port) => taken.has(port)).map((port) => port + " (" + taken.get(port) + ")");
  assert.deepEqual(clashes, [], "offset " + offset + " reuses ports");
});

test("no lower tier covers functions/**, so only the full gate carries the suite", () => {
  const { tierOf } = require("./diff-risk");
  assert.equal(tierOf("functions/src/restore.js").tier, "full");
  for (const tier of ["docs", "design"]) assert.ok(!GATES[tier].some((step) => step.includes(SUITE)), tier);
});

test("the release receipts run the emulator suites with the gate's offset after local-build", () => {
  const line = read("scripts/release/release-verify.sh").split("\n").find((l) => l.startsWith("run_gate local_build "));
  assert.ok(line, "release-verify.sh has no local_build gate");
  const command = line.match(/-c '([^']*)'/)[1].split(" && ");
  assert.equal(command[0], "./scripts/local-build.sh");
  assert.equal(gateOffset(command.slice(1)), gateOffset(GATES.full));
});
