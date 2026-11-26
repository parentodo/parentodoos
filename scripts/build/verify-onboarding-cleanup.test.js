const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const test = require("node:test");

const SCRIPT = path.join(__dirname, "..", "..", ".agents", "skills", "verify-onboarding", "scripts", "verify-onboarding.sh");
const UDID = "AAAAAAAA-1111-2222-3333-444444444444";

// Runs the script's own cleanup_on_exit with a fake repo whose sim-guard.sh logs every call.
function runCleanup(t) {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), "verify-onboarding-cleanup-"));
  t.after(() => fs.rmSync(root, { recursive: true, force: true }));
  const guardLog = path.join(root, "sim-guard.log");
  fs.mkdirSync(path.join(root, "scripts", "build"), { recursive: true });
  fs.writeFileSync(path.join(root, "scripts", "build", "sim-guard.sh"), `echo "$*" >> '${guardLog}'\n`);
  const command = `set -uo pipefail
eval "$(sed -n '/^cleanup_on_exit() {/,/^}/p' '${SCRIPT}')"
log() { echo "LOG $1"; }
stop_recording() { :; }
cleanup_emulators() { :; }
ui_test_lock_release() { :; }
REPO_DIR='${root}' PREPARED_SIMULATOR='${UDID}' UI_LOCK_UDID='' KEEP_EMULATORS=false
cleanup_on_exit`;
  const result = spawnSync("bash", ["-c", command], { encoding: "utf8", timeout: 300000 });
  const calls = fs.existsSync(guardLog) ? fs.readFileSync(guardLog, "utf8") : "";
  return { result, calls };
}

// Review F2: the keep-booted rule. A run's exit shut its simulator down, and the reason it gave ("a simulator
// left Booted blocks the next build-slot lease") stopped being true once acquire prefers booted devices.
test("verify-onboarding keeps its simulator booted when it exits", (t) => {
  const { result, calls } = runCleanup(t);
  assert.equal(result.status, 0, result.stderr);
  assert.doesNotMatch(calls, /shutdown/);
  assert.match(result.stdout, new RegExp(`kept simulator ${UDID} booted`));
});
