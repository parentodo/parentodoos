const assert = require("node:assert/strict");
const path = require("node:path");
const { execFileSync, spawnSync } = require("node:child_process");
const fs = require("node:fs");
const test = require("node:test");
const { SEALED, SEALED_PREFIX, sealedEnv } = require("./test-env");

const REPO = path.join(__dirname, "..", "..", "..");

// Variables a script reads that are machine or slot context, not a skip or cache switch: a test child keeps them.
const CONTEXT = [
  "PARENTODO_BG_STOP_SECONDS", "PARENTODO_BUILD_SLOT_MIN_FREE_GB", "PARENTODO_CHECK_ROOT", "PARENTODO_RATCHET_BASE", "PARENTODO_BUILD_SLOT_STATE_DIR", "PARENTODO_BUILD_SLOTS",
  "PARENTODO_BUILD_VOLUME_ROOT", "PARENTODO_CONFIG_DIR", "PARENTODO_EMULATOR_LEASE_DIR", "PARENTODO_EMULATOR_LEASE_POLL_SECONDS",
  "PARENTODO_EMULATOR_LEASE_WAIT_SECONDS", "PARENTODO_GATE_BASE", "PARENTODO_GATE_HOLD_WARN_HOURS", "PARENTODO_EMULATOR_WARMUP_SECONDS", "PARENTODO_EMULATOR_WARM_WORKERS", "PARENTODO_EMULATOR_PORT_OFFSET", "PARENTODO_EMULATOR_STALL_SECONDS",
  "PARENTODO_HOOK_SLOTS_LONG", "PARENTODO_HOOK_SLOTS_SHORT", "PARENTODO_HOOK_SLOT_DIR", "PARENTODO_HOOK_WAIT", "PARENTODO_NIGHTLY_BRANCH", "PARENTODO_NIGHTLY_BUILDSLOT",
  "PARENTODO_NIGHTLY_DIR", "PARENTODO_NIGHTLY_WORKTREE", "PARENTODO_RECORD_ROOT", "PARENTODO_REPLAY_SIMULATOR_IDS",
  "PARENTODO_SOURCE_REPO", "PARENTODO_WORKTREE_ROOT",
  "PARENTODO_RULES_PROJECT", "PARENTODO_SIM_DEVICES_DIR", "PARENTODO_SIMULATOR_GUI",
  "PARENTODO_SIMULATOR_ID", "PARENTODO_SIMULATOR_MENU_CALL_SECONDS", "PARENTODO_SIMULATOR_WINDOW_SECONDS",
  "PARENTODO_UI_TEST_MAX_CONCURRENT", "PARENTODO_UI_TEST_WAIT_POLL_SECONDS", "PARENTODO_UI_TEST_WAIT_SECONDS", "PARENTODO_VIEWER_POLL_MS",
];

// Each sealed switch at the value that turns a skip or a cache off (or points somewhere a test does not own).
const switchedOn = () => Object.fromEntries(SEALED.filter((name) => name !== "NODE_TEST_CONTEXT").map((name) => [name,
  { PARENTODO_REPLAY_TIER: "nightly", PARENTODO_SCRIPT_TESTS_STAMP: "/nonexistent/stamp", PARENTODO_BUILD_LOG: "/nonexistent/build.log",
    PARENTODO_PUSH_REF: "refs/heads/dev/build", PARENTODO_PUSH_BASE: "0000000000000000000000000000000000000000",
    PARENTODO_FIGMA_NODE: "1:2", PARENTODO_CPU_ARCH: "x86_64", PARENTODO_AXIOM_GATE: "off",
    PARENTODO_REPLAY_CACHE_DIR: "/nonexistent/cache", BUILD_SLOT: "caller-slot" }[name] ?? "1"]));

test("sealedEnv drops every sealed switch, keeps context, lets extra set any of them, and leaves process.env alone", (t) => {
  const saved = { ...process.env };
  t.after(() => { for (const name of Object.keys(process.env)) if (!(name in saved)) delete process.env[name]; Object.assign(process.env, saved); });
  Object.assign(process.env, switchedOn(), { NODE_TEST_CONTEXT: "child-v8", PARENTODO_SIMULATOR_ID: "caller-sim", PARENTODO_DEV_LOCK_WAIT_SECONDS: "1", PARENTODO_DEV_LOCK_PATH: "/tmp/parentodo-dev-build.lock" });

  const env = sealedEnv({ PARENTODO_FELT_SCROLL: "1", EXTRA: "x" });
  for (const name of SEALED.filter((name) => name !== "PARENTODO_FELT_SCROLL")) assert.equal(env[name], undefined, name);
  assert.equal(env.PARENTODO_FELT_SCROLL, "1");
  assert.equal(env.PARENTODO_DEV_LOCK_WAIT_SECONDS, undefined);
  assert.match(env.PARENTODO_DEV_LOCK_PATH ?? "", /^\/.+/, "a child with no lock path takes the lock of this Mac, which a merge gate holds");
  assert.notEqual(env.PARENTODO_DEV_LOCK_PATH, "/tmp/parentodo-dev-build.lock");
  assert.equal(fs.existsSync(env.PARENTODO_DEV_LOCK_PATH), false, "a child takes a lock of its own that nobody holds");
  assert.equal(sealedEnv({ PARENTODO_DEV_LOCK_PATH: "/own/lock" }).PARENTODO_DEV_LOCK_PATH, "/own/lock");
  assert.equal(env.EXTRA, "x");
  assert.equal(env.PARENTODO_SIMULATOR_ID, "caller-sim");
  assert.equal(env.PATH, process.env.PATH);
  assert.equal(process.env.PARENTODO_RENDER_NO_SKIP, "1", "sealedEnv changed the caller's own environment");
});

// push-std.sh refuses every GIT_CONFIG_* name, so a caller's GIT_CONFIG_NOSYSTEM=1 turned the
// --push row of run-merge-gate.test.js red.
test("sealedEnv drops every git config variable of the caller and lets extra set one", (t) => {
  const saved = { ...process.env };
  t.after(() => { for (const name of Object.keys(process.env)) if (!(name in saved)) delete process.env[name]; Object.assign(process.env, saved); });
  const names = ["GIT_CONFIG", "GIT_CONFIG_COUNT", "GIT_CONFIG_KEY_0", "GIT_CONFIG_VALUE_0", "GIT_CONFIG_KEY_12", "GIT_CONFIG_VALUE_12",
    "GIT_CONFIG_PARAMETERS", "GIT_CONFIG_GLOBAL", "GIT_CONFIG_SYSTEM", "GIT_CONFIG_NOSYSTEM"];
  for (const name of names) process.env[name] = "1";
  process.env.GIT_CONFIG_EMPTY = "";

  const env = sealedEnv({ GIT_CONFIG_GLOBAL: "/dev/null" });
  assert.deepEqual(Object.keys(env).filter((name) => name.startsWith("GIT_CONFIG")), ["GIT_CONFIG_GLOBAL"]);
  assert.equal(env.GIT_CONFIG_GLOBAL, "/dev/null");
  assert.equal(process.env.GIT_CONFIG_NOSYSTEM, "1", "sealedEnv changed the caller's own environment");
});

test("sealedEnv drops the caller's autopilot repo, order, claim ttl and hold", (t) => {
  const saved = { ...process.env };
  t.after(() => { for (const name of Object.keys(process.env)) if (!(name in saved)) delete process.env[name]; Object.assign(process.env, saved); });
  Object.assign(process.env, { AUTOPILOT_REPO: "attacker/other-repo", AUTOPILOT_ORDER: "newest", AUTOPILOT_CLAIM_TTL: "99", AUTOPILOT_HOLD: "1" });

  const env = sealedEnv();
  for (const name of ["AUTOPILOT_REPO", "AUTOPILOT_ORDER", "AUTOPILOT_CLAIM_TTL", "AUTOPILOT_HOLD"]) assert.equal(env[name], undefined, name);
  assert.equal(process.env.AUTOPILOT_REPO, "attacker/other-repo", "sealedEnv changed the caller's own environment");
});

test("sealedEnv drops the caller's review receipts dir so a child reads its own store", (t) => {
  const saved = { ...process.env };
  t.after(() => { for (const name of Object.keys(process.env)) if (!(name in saved)) delete process.env[name]; Object.assign(process.env, saved); });
  process.env.PARENTODO_REVIEW_RECEIPTS_DIR = "/caller/receipts";

  const env = sealedEnv();
  assert.equal(env.PARENTODO_REVIEW_RECEIPTS_DIR, undefined);
  assert.equal(sealedEnv({ PARENTODO_REVIEW_RECEIPTS_DIR: "/own/receipts" }).PARENTODO_REVIEW_RECEIPTS_DIR, "/own/receipts");
  assert.equal(process.env.PARENTODO_REVIEW_RECEIPTS_DIR, "/caller/receipts", "sealedEnv changed the caller's own environment");
});

// The script files both completeness scans read. Data files are not scripts: a rename that records an old test title,
// or a baseline, names no variable it reads.
function scriptFiles() {
  return execFileSync("git", ["ls-files", "scripts", "parentodo-ios/scripts"], { cwd: REPO, encoding: "utf8" }).split("\n")
    .filter((file) => file && !/\.(test|fixture)\.js$/.test(file) && !file.includes("/fixtures/") && !/\.json$/.test(file) && fs.existsSync(path.join(REPO, file)));
}

test("every PARENTODO_ variable a script reads is either sealed from test children or named as context", () => {
  const read = new Set(scriptFiles().flatMap((file) => fs.readFileSync(path.join(REPO, file), "utf8").match(/PARENTODO_[A-Z0-9_]*[A-Z0-9]/g) ?? []));
  // A TEST_RUNNER_<NAME> switch is sealed under its full name; the scan also sees <NAME> inside it.
  const sealed = (name) => SEALED.includes(name) || SEALED.includes("TEST_RUNNER_" + name) || name.startsWith(SEALED_PREFIX);
  const unclassified = [...read].filter((name) => !sealed(name) && !CONTEXT.includes(name)).sort();
  assert.deepEqual(unclassified, [], "add each to SEALED in scripts/build/lib/test-env.js when it changes what a run skips, caches or owns, else to CONTEXT here");
  assert.deepEqual(CONTEXT.filter((name) => !read.has(name)), [], "CONTEXT names a variable no script reads any more; delete it");
});

test("every AUTOPILOT_ variable a script reads is sealed from test children", () => {
  // Only at the start of a name, so PARENTODO_AUTOPILOT_DIR does not also read as the unprefixed AUTOPILOT_DIR.
  const read = new Set(scriptFiles().flatMap((file) => fs.readFileSync(path.join(REPO, file), "utf8").match(/(?<![A-Z0-9_])AUTOPILOT_[A-Z0-9_]*[A-Z0-9]/g) ?? []));
  assert.ok(read.size > 0, "the scan found no AUTOPILOT_ variable");
  // An AUTOPILOT_ switch has no machine or slot meaning, so CONTEXT is not an escape: it must be sealed.
  const unclassified = [...read].filter((name) => !SEALED.includes(name)).sort();
  assert.deepEqual(unclassified, [], "add each to SEALED in scripts/build/lib/test-env.js when a caller's value would reach the autopilot loop");
});

// The gate of 2026-11-24 ran preflight's script tests with these switches set; the render-stamp cases failed.
test("the render-stamp cases of local-build.test.js pass with every sealed switch set in the caller", () => {
  const env = { ...process.env, ...switchedOn() };
  delete env.NODE_TEST_CONTEXT;
  const run = spawnSync(process.execPath, ["--test", "--test-reporter=tap",
    "--test-name-pattern=an unchanged render input set skips exactly the manifest suites|--no-skip and PARENTODO_RENDER_NO_SKIP=1 run the render suites",
    path.join(__dirname, "..", "local-build.test.js")], { cwd: REPO, env, encoding: "utf8", timeout: 1800000 });
  const count = (key) => Number((run.stdout.match(new RegExp(`^# ${key} (\\d+)$`, "m")) ?? [])[1]);
  assert.equal(run.status, 0, run.stdout.slice(-4000) + run.stderr);
  assert.equal(count("pass"), 2, run.stdout.slice(-2000));
  assert.equal(count("fail"), 0, run.stdout.slice(-2000));
});
