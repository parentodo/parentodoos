// The lock scripts in a folder of the test's own, where "the dev/build lock of this Mac" is a file in that folder.
// Every check asks the lock of this Mac whatever PARENTODO_DEV_LOCK_PATH says, and no variable moves it. So a test
// that needs a gate on that lock, or needs it free while a merge gate runs the test, cannot use the shipped scripts.
// It runs copies in which the line that names the file names a scratch file.
//
// The lock is not the only way the Mac reaches a test. gate-hold-check.sh also lets a job that started before a gate
// keep starting its steps, and it finds that job by walking the process ancestors for an entry point. A merge gate row
// that runs the script tests is such an ancestor, so a test that holds a gate of its own would be let through by the
// real gate's row. A world is also anchored to its own root for that: a copy counts only the entry points under its
// root, and the real row is outside it.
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

// The same for a copy that already names another file.
function setLockOfThisMac(unitCopy, lock) {
  const unit = fs.readFileSync(unitCopy, "utf8");
  const line = /^DEV_LOCK_OF_THIS_MAC=.*$/gm;
  assert.equal((unit.match(line) || []).length, 1, "flock-unit.sh names the lock of this Mac in one place");
  fs.writeFileSync(unitCopy, unit.replace(line, () => "DEV_LOCK_OF_THIS_MAC=" + JSON.stringify(lock)));
}

// A copied gate-hold-check.sh counts as an entry point only a script under root, so the real gate row that runs the
// tests grants nothing in the copy's world. The shipped pattern's script folders and names are kept as they are; only
// the path before its scripts folder is anchored. A shipped pattern of another shape fails here, not in a test that
// would then pass whatever the product says.
const SCRIPT_FOLDERS = "([^ ]*/)?scripts/";
function anchorEntryPoint(checkCopy, root) {
  const shipped = [...fs.readFileSync(path.join(SCRIPTS, "build/lib/gate-hold-check.sh"), "utf8").matchAll(/^ENTRY_POINT='(.*)'$/gm)];
  assert.equal(shipped.length, 1, "the shipped gate-hold-check.sh names its entry points in one line");
  assert.ok(shipped[0][1].includes(SCRIPT_FOLDERS), "the shipped gate-hold-check.sh names the scripts folder of an entry point as '" + SCRIPT_FOLDERS + "', so a copy can anchor it");
  const escaped = root.replace(/[.*+?^${}()|[\]\\]/g, "\\$&");
  const anchored = shipped[0][1].replace(SCRIPT_FOLDERS, escaped + "/[^ ]*scripts/");
  const check = fs.readFileSync(checkCopy, "utf8");
  const line = /^ENTRY_POINT='.*'$/gm;
  assert.equal((check.match(line) || []).length, 1, "gate-hold-check.sh names its entry points in one line");
  fs.writeFileSync(checkCopy, check.replace(line, () => "ENTRY_POINT='" + anchored + "'"));
}

// A copy of the whole scripts folder in which the lock of this Mac is a file of the world and the entry points are the
// world's own. A case that runs a product script by path runs the copy, so no part of it reads the real lock or counts
// the real gate.
function scratchWorld(t) {
  const dir = fs.realpathSync(fs.mkdtempSync(path.join(os.tmpdir(), "parentodo-script-world-")));
  t.after(() => fs.rmSync(dir, { recursive: true, force: true }));
  fs.cpSync(SCRIPTS, path.join(dir, "scripts"), { recursive: true, verbatimSymlinks: true });
  const at = (file) => path.join(dir, "scripts", file);
  const thisMac = path.join(dir, "this-mac.lock");
  setLockOfThisMac(at("build/lib/flock-unit.sh"), thisMac);
  anchorEntryPoint(at("build/lib/gate-hold-check.sh"), dir);
  return { dir, thisMac, at, lib: at("build/lib/flock-unit.sh"), check: at("build/lib/gate-hold-check.sh"), gateRunning: at("build/gate-running.sh") };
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

const LOCK_SCRIPTS = ["build/lib/flock-unit.sh", "build/lib/gate-hold-check.sh", "build/gate-running.sh", "build/gate-hold.sh", "build/push-std.sh", "build/git-hooks/pre-push", "verify/run-merge-gate.sh"];
const NAMES_FROM_OUTSIDE = new Set([
  "PARENTODO_DEV_LOCK_PATH", "PARENTODO_DEV_LOCK_WAIT_SECONDS", "PARENTODO_DEV_LOCK_POLL_SECONDS", "PARENTODO_GATE_HOLD_WARN_HOURS", "PARENTODO_CHECK_ROOT",
  "PARENTODO_RELEASE", "PARENTODO_RELEASE_TAG",
  "GIT_DIR", "GIT_WORK_TREE", "GIT_COMMON_DIR", "GIT_CONFIG", "GIT_CONFIG_PARAMETERS", "GIT_CONFIG_COUNT", "GIT_EXEC_PATH",
  "GIT_NO_REPLACE_OBJECTS", "GIT_SHALLOW_FILE", "TMPDIR", "PATH", "CDPATH", "BASH_REMATCH",
  "PWD", "PPID", "LINENO", "BASH_SOURCE", "IFS", "LC_ALL", "TZ", "ARGV", "SIG", "ENV",
]);
const LOCK_OWN_CAPITALS = ["DEV_LOCK_OF_THIS_MAC", "ENTRY_POINT", "GATE_HOLD_MEMBER_LOCK", "PARENTODO_PUSH_REF", "PARENTODO_PUSH_BASE", "PARENTODO_HOOK", "PARENTODO_HOOK_WAIT", "HOOK_SLOT_WAITED", "JUDGE_SCRIPTS", "BASH_REMATCH"];

function lockScriptNames(files = LOCK_SCRIPTS) {
  const named = new Set();
  for (const file of files) {
    const text = fs.readFileSync(path.join(SCRIPTS, file), "utf8");
    for (const [, name] of text.matchAll(/\$\{?[#!]?([A-Za-z_][A-Za-z0-9_]*)/g)) named.add(name);
    for (const [, name] of text.matchAll(/(?:^|[\s;(&|])([A-Za-z_][A-Za-z0-9_]*)=/gm)) named.add(name);
    for (const [, sum] of text.matchAll(/\$\(\((.*?)\)\)/g)) for (const [name] of sum.matchAll(/[A-Za-z_][A-Za-z0-9_]*/g)) named.add(name);
  }
  named.delete("_");
  const unclassified = [...named].filter((name) => /^[A-Z0-9_]+$/.test(name) && !NAMES_FROM_OUTSIDE.has(name) && !LOCK_OWN_CAPITALS.includes(name));
  const own = [...named].filter((name) => !NAMES_FROM_OUTSIDE.has(name) && !unclassified.includes(name)).sort();
  return { own, unclassified };
}

function hostileValues(names, { label, unheldLock, commit }) {
  const granting = { took: "true", lock_kind: "gate", lead: commit, lead_id: commit, ENTRY_POINT: ".", DEV_LOCK_OF_THIS_MAC: unheldLock, GATE_HOLD_MEMBER_LOCK: unheldLock, lock: unheldLock };
  return Object.fromEntries(names.map((name) => [name, granting[name] ?? label]));
}

function outputOf(cwd, command, args, env) {
  return new Promise((resolve, reject) => {
    const child = spawn(command, args, { cwd, env, stdio: ["ignore", "pipe", "pipe"] });
    const said = { stdout: "", stderr: "" };
    for (const stream of ["stdout", "stderr"]) child[stream].on("data", (chunk) => { said[stream] += chunk; });
    child.on("error", reject);
    child.on("close", (status) => resolve({ status, ...said }));
  });
}

module.exports = { scratchLockScripts, scratchWorld, asLockOfThisMac, setLockOfThisMac, anchorEntryPoint, LOCK_SCRIPTS, lockScriptNames, hostileValues, outputOf };
