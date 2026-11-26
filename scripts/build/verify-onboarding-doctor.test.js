const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const test = require("node:test");

const REPO = path.join(__dirname, "..", "..");
const SCRIPT = path.join(REPO, ".agents", "skills", "verify-onboarding", "scripts", "verify-onboarding.sh");

// Runs the script's own doctor (with its own sourced libraries) against a fake repo. Machine probes that need a Mac
// (simulator, derived data, emulator ports) are stubbed; only the functions dependencies row is asserted.
function runDoctor(t, prepareModules) {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), "verify-onboarding-doctor-"));
  t.after(() => fs.rmSync(root, { recursive: true, force: true }));
  fs.mkdirSync(path.join(root, "parentodo-ios"), { recursive: true });
  fs.mkdirSync(path.join(root, "functions"), { recursive: true });
  prepareModules(path.join(root, "functions", "node_modules"));
  const command = `set -uo pipefail
REPO_DIR='${REPO}' LOG_PREFIX='[verify-onboarding]' REFUSALS=0 WARNINGS=0
eval "$(sed -n '/^log() {/,/^refuse() {/p' '${SCRIPT}')"
eval "$(grep -E '^source ' '${SCRIPT}')"
eval "$(sed -n '/^doctor() {/,/^}/p' '${SCRIPT}')"
emulators_running() { return 1; }
lsof() { :; }
derived_data_path() { echo '${root}/dd'; }
dd_holder() { :; }
resolve_simulator() { return 1; }
REPO_DIR='${root}' IOS_DIR='${root}/parentodo-ios' EMU_PORT_OFFSET=0 MIN_FREE_GB=8
doctor`;
  return spawnSync("bash", ["-c", command], { encoding: "utf8", timeout: 300000 });
}

function installFirebaseAdmin(dir) {
  fs.mkdirSync(path.join(dir, "firebase-admin"), { recursive: true });
  fs.writeFileSync(path.join(dir, "firebase-admin", "package.json"), "{}\n");
  fs.writeFileSync(path.join(dir, ".package-lock.json"), "{}\n");
}

// The M4 release (2026-11-21) failed because functions/node_modules existed but was empty, and a directory test
// called that present. Installed means npm finished and firebase-admin resolves (scripts/build/lib/functions-deps.sh).
test("doctor does not call an empty functions/node_modules present", (t) => {
  const result = runDoctor(t, (modules) => fs.mkdirSync(modules));
  assert.doesNotMatch(result.stdout, /ok\s+functions\/node_modules/);
  assert.match(result.stdout, /warn\s+functions\/node_modules .*firebase-admin/);
});

test("doctor does not call a link to an empty folder present", (t) => {
  const result = runDoctor(t, (modules) => {
    const empty = path.join(path.dirname(modules), "empty-target");
    fs.mkdirSync(empty);
    fs.symlinkSync(empty, modules);
  });
  assert.doesNotMatch(result.stdout, /ok\s+functions\/node_modules/);
  assert.match(result.stdout, /warn\s+functions\/node_modules .*firebase-admin/);
});

test("doctor accepts a functions/node_modules where firebase-admin resolves", (t) => {
  const result = runDoctor(t, installFirebaseAdmin);
  assert.match(result.stdout, /ok\s+functions\/node_modules is installed/);
});

test("doctor does not call firebase-admin without npm's .package-lock.json installed", (t) => {
  const result = runDoctor(t, (modules) => {
    installFirebaseAdmin(modules);
    fs.unlinkSync(path.join(modules, ".package-lock.json"));
  });
  assert.doesNotMatch(result.stdout, /ok\s+functions\/node_modules/);
  assert.match(result.stdout, /warn\s+functions\/node_modules .*no finished npm install with firebase-admin/);
});
