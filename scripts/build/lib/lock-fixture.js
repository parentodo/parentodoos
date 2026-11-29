// The lock scripts in a folder of the test's own, where "the dev/build lock of this Mac" is a file in that folder.
// Every check asks the lock of this Mac whatever PARENTODO_DEV_LOCK_PATH says, and no variable moves it. So a test
// that needs a gate on that lock, or needs it free while a merge gate runs the test, cannot use the shipped scripts.
// It runs copies in which the one line that names the file names a scratch file.
const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { spawn } = require("node:child_process");

const SCRIPTS = path.join(__dirname, "..", "..");
const LOCK_OF_THIS_MAC = "/tmp/parentodo-dev-build.lock";
const COPIED = ["build/lib/flock-unit.sh", "build/lib/gate-hold-check.sh", "build/gate-running.sh"];

function asLockOfThisMac(unitCopy, lock) {
  const unit = fs.readFileSync(unitCopy, "utf8");
  assert.equal(unit.split(LOCK_OF_THIS_MAC).length, 2, "flock-unit.sh names the lock of this Mac in one place");
  fs.writeFileSync(unitCopy, unit.replace(LOCK_OF_THIS_MAC, lock));
}

// t: a test, or node:test itself for a tree that lasts the whole file.
function scratchLockScripts(t) {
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

// Every shell script that sources flock-unit.sh, and that file. gate-hold.test.js checks the list against the tree.
const LOCK_SCRIPTS = ["build/lib/flock-unit.sh", "build/lib/gate-hold-check.sh", "build/gate-running.sh", "build/gate-hold.sh", "build/push-std.sh", "build/git-hooks/pre-push", "verify/run-merge-gate.sh"];
// The names in capitals that those scripts read and do not own: what a caller may set, and what bash, git or perl sets.
// Every other name they read is their own, and a value of it that comes in from the environment must change nothing.
const LOCK_INPUTS = new Set([
  "PARENTODO_DEV_LOCK_PATH", "PARENTODO_DEV_LOCK_WAIT_SECONDS", "PARENTODO_DEV_LOCK_POLL_SECONDS", "PARENTODO_GATE_HOLD_WARN_HOURS", "PARENTODO_CHECK_ROOT",
  "GIT_DIR", "GIT_WORK_TREE", "GIT_COMMON_DIR", "GIT_CONFIG", "GIT_EXEC_PATH", "TMPDIR", "PATH",
  "PWD", "PPID", "LINENO", "BASH_SOURCE", "IFS", "LC_ALL", "TZ", "ARGV", "SIG", "ENV",
]);
const LOCK_OWN_CAPITALS = ["DEV_LOCK_OF_THIS_MAC", "ENTRY_POINT", "GATE_HOLD_MEMBER_LOCK", "PARENTODO_PUSH_REF", "PARENTODO_PUSH_BASE"];

// lockScriptNames(files): the variable names those lock scripts read or set that are their own (own), and the names in
// capitals that no list above holds (unlisted), which a test refuses until somebody says whose they are.
function lockScriptNames(files = LOCK_SCRIPTS) {
  const named = new Set();
  for (const file of files) {
    const text = fs.readFileSync(path.join(SCRIPTS, file), "utf8");
    for (const [, name] of text.matchAll(/\$\{?[#!]?([A-Za-z_][A-Za-z0-9_]*)/g)) named.add(name);
    for (const [, name] of text.matchAll(/(?:^|[\s;(&|])([A-Za-z_][A-Za-z0-9_]*)=/gm)) named.add(name);
    for (const [, sum] of text.matchAll(/\$\(\((.*?)\)\)/g)) for (const [name] of sum.matchAll(/[A-Za-z_][A-Za-z0-9_]*/g)) named.add(name);
  }
  named.delete("_");
  const unlisted = [...named].filter((name) => /^[A-Z0-9_]+$/.test(name) && !LOCK_INPUTS.has(name) && !LOCK_OWN_CAPITALS.includes(name));
  const own = [...named].filter((name) => !LOCK_INPUTS.has(name) && !unlisted.includes(name)).sort();
  return { own, unlisted };
}

// An environment that sets each name to the value that would grant the most if a script read it from there: the label
// of the running gate session, unless another value fits the name better. free: a lock file that nobody holds.
function hostileValues(names, { label, free, commit }) {
  const granting = { took: "true", lock_kind: "gate", lead: commit, lead_id: commit, ENTRY_POINT: ".", DEV_LOCK_OF_THIS_MAC: free, GATE_HOLD_MEMBER_LOCK: free, lock: free };
  return Object.fromEntries(names.map((name) => [name, granting[name] ?? label]));
}

// The exit status and the output of a command, for runs that go on side by side.
function ran(cwd, command, args, env) {
  return new Promise((resolve, reject) => {
    const child = spawn(command, args, { cwd, env, stdio: ["ignore", "pipe", "pipe"] });
    const said = { stdout: "", stderr: "" };
    for (const stream of ["stdout", "stderr"]) child[stream].on("data", (chunk) => { said[stream] += chunk; });
    child.on("error", reject);
    child.on("close", (status) => resolve({ status, ...said }));
  });
}

module.exports = { scratchLockScripts, asLockOfThisMac, LOCK_SCRIPTS, lockScriptNames, hostileValues, ran };
