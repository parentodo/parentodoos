// The lock scripts in a folder of the test's own, where "the dev/build lock of this Mac" is a file in that folder.
// Every check asks the lock of this Mac whatever PARENTODO_DEV_LOCK_PATH says, and no variable moves it. So a test
// that needs a gate on that lock, or needs it free while a merge gate runs the test, cannot use the shipped scripts.
// It runs copies in which the one line that names the file names a scratch file.
const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");

const SCRIPTS = path.join(__dirname, "..", "..");
const LOCK_OF_THIS_MAC = "/tmp/parentodo-dev-build.lock";
const COPIED = ["build/lib/flock-unit.sh", "build/lib/gate-hold-check.sh", "build/gate-running.sh"];

// Rewrites a copy of flock-unit.sh so that the lock of this Mac is the given file.
function asLockOfThisMac(unitCopy, lock) {
  const unit = fs.readFileSync(unitCopy, "utf8");
  assert.equal(unit.split(LOCK_OF_THIS_MAC).length, 2, "flock-unit.sh names the lock of this Mac in one place");
  fs.writeFileSync(unitCopy, unit.replace(LOCK_OF_THIS_MAC, lock));
}

// t: a test, or node:test itself for a tree that lasts the whole file.
function lockTree(t) {
  const dir = fs.realpathSync(fs.mkdtempSync(path.join(os.tmpdir(), "parentodo-lock-tree-")));
  t.after(() => fs.rmSync(dir, { recursive: true, force: true }));
  const thisMac = path.join(dir, "this-mac.lock");
  const at = (file) => path.join(dir, "scripts", file);
  for (const file of COPIED) {
    fs.mkdirSync(path.dirname(at(file)), { recursive: true });
    fs.copyFileSync(path.join(SCRIPTS, file), at(file));
  }
  asLockOfThisMac(at(COPIED[0]), thisMac);
  return { dir, thisMac, lib: at(COPIED[0]), check: at(COPIED[1]), gateRunning: at(COPIED[2]) };
}

module.exports = { lockTree, asLockOfThisMac };
