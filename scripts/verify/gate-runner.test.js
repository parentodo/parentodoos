const assert = require("node:assert/strict");
const crypto = require("node:crypto");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { spawn, spawnSync } = require("node:child_process");
const test = require("node:test");
const { runRows, parsePlan, headTree } = require("./gate-runner");
const { GATES, afterFor } = require("./diff-risk");
const { makeFixture, localBuildEnv, xcresultPasses } = require("../build/local-build.fixture");
const { PROBE, assertFenced } = require("../build/cloud-credentials.fixture");
const { cleanEnv } = require("../build/lib/clean-env");

for (const key of Object.keys(process.env)) if (key.startsWith("PARENTODO_GATE_")) delete process.env[key];

const tmp = (t) => {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "gate-runner-"));
  t.after(() => fs.rmSync(dir, { recursive: true, force: true }));
  return dir;
};
const quiet = () => {
  const lines = [];
  return { say: (l) => lines.push(l), lines };
};
const alive = (pid) => {
  try {
    process.kill(pid, 0);
    return true;
  } catch (e) {
    return e.code !== "ESRCH";
  }
};
// The runner's own environment, as the caller's shell hands it over, for one test.
const callerEnv = (t, env) => {
  const saved = { ...process.env };
  const replace = (next) => {
    for (const k of Object.keys(process.env)) delete process.env[k];
    Object.assign(process.env, next);
  };
  t.after(() => replace(saved));
  replace(env);
};
const waitFor = (f) => "for i in $(seq 1 1200); do [ -f " + f + " ] && break; sleep 0.05; done; [ -f " + f + " ]";

test("rows run at the same time: each row waits for a file the other writes", async (t) => {
  const dir = tmp(t);
  const rows = ["touch " + dir + "/a; " + waitFor(dir + "/b"), "touch " + dir + "/b; " + waitFor(dir + "/a")];
  const result = await runRows({ rows, cwd: dir, logDir: dir, ...quiet() });
  assert.deepEqual(result.rows.map((r) => r.state), ["passed", "passed"]);
});

// Node passes no inherited fd to a row, so a row never holds the gate's lock. A row that pushes (a fixture in a script
// test) must not read the gate's lock settings as its own either.
test("a row does not get the dev/build lock settings of the gate", async (t) => {
  const dir = tmp(t);
  process.env.PARENTODO_DEV_LOCK_PATH = path.join(dir, "gate.lock");
  process.env.PARENTODO_DEV_LOCK_WAIT_SECONDS = "600";
  t.after(() => { delete process.env.PARENTODO_DEV_LOCK_PATH; delete process.env.PARENTODO_DEV_LOCK_WAIT_SECONDS; });
  const result = await runRows({ rows: ['echo "path=${PARENTODO_DEV_LOCK_PATH:-none} wait=${PARENTODO_DEV_LOCK_WAIT_SECONDS:-none} home=${HOME:+set}"'], cwd: dir, logDir: dir, ...quiet() });
  assert.equal(result.ok, true);
  assert.equal(fs.readFileSync(result.rows[0].log, "utf8"), "path=none wait=none home=set\n");
});

test("a job limit of 1 runs one row at a time", async (t) => {
  const dir = tmp(t);
  const rows = [1, 2, 3].map((n) => "echo start >> " + dir + "/seq; sleep 0.2; echo end >> " + dir + "/seq");
  const result = await runRows({ rows, cwd: dir, logDir: dir, jobs: 1, ...quiet() });
  assert.equal(result.ok, true);
  assert.equal(fs.readFileSync(dir + "/seq", "utf8"), "start\nend\n".repeat(3));
});

// The script tests once had to wait for local-build: two runs at once shared local-build-emulator.test.js's fixed
// /tmp/parentodo-emulators-repo, which is per run since 55171c03. Waiting cost the gate 94 s.
test("the script-test row runs beside local-build", async (t) => {
  const dir = tmp(t);
  const waitShort = (f) => "for i in $(seq 1 400); do [ -f " + f + " ] && break; sleep 0.05; done; [ -f " + f + " ]";
  const rows = [
    ": node --test 'scripts/**/*.test.js'; touch " + dir + "/a; " + waitShort(dir + "/b"),
    "true ~/.local/bin/buildslot scripts/local-build.sh --phase rules,functions,unit,integration,app; touch " + dir + "/b; " + waitShort(dir + "/a"),
  ];
  const out = quiet();
  const result = await runRows({ rows, cwd: dir, logDir: dir, ...out });
  assert.deepEqual(result.rows.map((r) => r.state), ["passed", "passed"], out.lines.join("\n"));
});

test("the first failing row stops the others, kills their process groups, and starts no queued row", async (t) => {
  const dir = tmp(t);
  const rows = [
    "sleep 300 & echo $! > " + dir + "/term.pid; wait",
    "trap '' TERM; sleep 300 & echo $! > " + dir + "/stubborn.pid; wait",
    waitFor(dir + "/term.pid") + " && " + waitFor(dir + "/stubborn.pid") + " && echo broken && exit 3",
    "touch " + dir + "/queued-ran",
  ];
  const out = quiet();
  const result = await runRows({ rows, cwd: dir, logDir: dir, jobs: 3, graceMs: 300, ...out });
  assert.equal(result.ok, false);
  assert.deepEqual(result.rows.map((r) => r.state), ["stopped", "stopped", "failed", "queued"]);
  assert.equal(result.rows[2].exit, 3);
  assert.equal(fs.readFileSync(result.rows[2].log, "utf8"), "broken\n");
  assert.ok(out.lines.some((l) => l.includes("failed") && l.includes("log " + result.rows[2].log)), out.lines.join("\n"));
  for (const f of ["term.pid", "stubborn.pid"]) {
    const pid = Number(fs.readFileSync(path.join(dir, f), "utf8"));
    assert.equal(alive(pid), false, f + " child " + pid + " outlived the gate");
  }
  for (const row of result.rows.slice(0, 3)) assert.throws(() => process.kill(-row.pid, 0), { code: "ESRCH" });
  assert.equal(fs.existsSync(dir + "/queued-ran"), false);
});

// The functions emulator suite's fixed waits fail beside local-build's unit pass, so diff-risk.js AFTER makes it wait.
const ORDER_ROWS = (dir) => [
  "touch " + dir + "/other.started; " + waitFor(dir + "/build.started"),
  "touch " + dir + "/build.started; " + waitFor(dir + "/other.started") + " && sleep 0.3 && touch " + dir + "/build.done",
  "[ -f " + dir + "/build.done ] || exit 9; touch " + dir + "/emulator.ran",
];

test("a row in the order waits for its awaited row to pass, while the other rows run beside that row", { timeout: 300000 }, async (t) => {
  const dir = tmp(t);
  const rows = ORDER_ROWS(dir);
  const out = quiet();
  const result = await runRows({ rows, after: { [rows[2]]: rows[1] }, cwd: dir, logDir: dir, ...out });
  assert.deepEqual(result.rows.map((r) => r.state), ["passed", "passed", "passed"], out.lines.join("\n"));
  assert.ok(result.rows[2].started >= result.rows[1].ended, "row 3 started before row 2 ended");
  assert.equal(out.lines.filter((l) => l === "[gate] 3 waits for row 2").length, 1, out.lines.join("\n"));
});

test("a waiting row ahead of its awaited row in the table does not hold the only job slot", { timeout: 300000 }, async (t) => {
  const dir = tmp(t);
  const rows = ["[ -f " + dir + "/build.done ] || exit 9", "sleep 0.2; touch " + dir + "/build.done"];
  const out = quiet();
  const result = await runRows({ rows, after: { [rows[0]]: rows[1] }, jobs: 1, cwd: dir, logDir: dir, ...out });
  assert.deepEqual(result.rows.map((r) => r.state), ["passed", "passed"], out.lines.join("\n"));
});

test("when the awaited row fails, the waiting row never starts and is reported as not run", { timeout: 300000 }, async (t) => {
  const dir = tmp(t);
  const rows = ["sleep 0.3; exit 5", "touch " + dir + "/emulator.ran"];
  const result = await runRows({ rows, after: { [rows[1]]: rows[0] }, cwd: dir, logDir: dir, ...quiet() });
  assert.equal(result.ok, false);
  assert.deepEqual(result.rows.map((r) => r.state), ["failed", "queued"]);
  assert.equal(fs.existsSync(dir + "/emulator.ran"), false);
});

test("an order that names a missing row, or waits in a cycle, is refused before any row starts", (t) => {
  const dir = tmp(t);
  const rows = ["touch " + dir + "/a", "touch " + dir + "/b"];
  const run = (after) => () => runRows({ rows, after, cwd: dir, logDir: dir, ...quiet() });
  assert.throws(run({ [rows[0]]: "scripts/verify/no-such-row.sh" }), /no-such-row\.sh.*not a row of this gate/);
  assert.throws(run({ "scripts/verify/no-such-row.sh": rows[0] }), /no-such-row\.sh.*not a row of this gate/);
  assert.throws(run({ [rows[0]]: rows[0] }), /waits for itself/);
  assert.throws(run({ [rows[0]]: rows[1], [rows[1]]: rows[0] }), /waits for itself/);
  assert.equal(fs.existsSync(dir + "/a") || fs.existsSync(dir + "/b"), false);
});

test("parsePlan reads an AFTER line as the order of the STEP line above it", () => {
  const plan = parsePlan("TIER=full\nSTEP=a\nSTEP=b\nAFTER=a\nSTEP=c\n");
  assert.deepEqual(plan.steps, ["a", "b", "c"]);
  assert.deepEqual(plan.after, { b: "a" });
  assert.throws(() => parsePlan("AFTER=a\nSTEP=a\n"), /AFTER line before any STEP/);
});

// The runner as run-merge-gate.sh starts it, in a process group of its own, so the test can kill that group.
function startRunner(t, dir, rows) {
  const script = path.join(dir, "run.js");
  fs.writeFileSync(script, "require(" + JSON.stringify(path.join(__dirname, "gate-runner")) + ").runRows(" +
    JSON.stringify({ rows, cwd: dir, logDir: dir, graceMs: 300 }) + ");\n");
  const runner = spawn(process.execPath, [script], { cwd: dir, detached: true, stdio: "ignore" });
  runner.unref();
  const groups = [];
  t.after(() => {
    for (const g of [runner.pid, ...groups]) {
      try {
        process.kill(-g, "SIGKILL");
      } catch {}
    }
  });
  return { runner, groups };
}
const watchersOf = (pgid) => spawnSync("ps", ["-axo", "pid=,command="], { encoding: "utf8" }).stdout.split("\n").filter((l) => l.includes("row-watcher " + pgid + " "));
const until = async (f, ms) => {
  for (const end = Date.now() + ms; Date.now() < end; await new Promise((r) => setTimeout(r, 50))) if (f()) return true;
  return f();
};

for (const [how, target] of [["the runner", (pid) => pid], ["the runner's process group", (pid) => -pid]]) {
  test("a SIGKILL of " + how + " stops every row's process group, after the grace period for a row that ignores TERM, and leaves no watcher", async (t) => {
    const dir = tmp(t);
    const { runner, groups } = startRunner(t, dir, [
      "echo $$ > " + dir + "/plain.pid; sleep 300",
      "trap '' TERM; echo $$ > " + dir + "/stubborn.pid; sleep 300",
    ]);
    const pids = ["plain.pid", "stubborn.pid"].map((f) => path.join(dir, f));
    assert.ok(await until(() => pids.every((f) => fs.existsSync(f) && fs.readFileSync(f, "utf8").trim()), 600000), "the rows never started");
    groups.push(...pids.map((f) => Number(fs.readFileSync(f, "utf8"))));
    process.kill(target(runner.pid), "SIGKILL");
    for (const g of groups) {
      assert.ok(await until(() => { try { process.kill(-g, 0); return false; } catch (e) { return e.code === "ESRCH"; } }, 600000), "row group " + g + " outlived its runner");
      assert.ok(await until(() => watchersOf(g).length === 0, 600000), "a watcher outlived its row: " + watchersOf(g).join(" | "));
    }
  });
}

test("a runner killed the moment a row starts still stops that row: no row runs before its watcher", async (t) => {
  const dir = tmp(t);
  const { groups } = startRunner(t, dir, ["echo $$ > " + dir + "/row.pid; kill -KILL $PPID; sleep 300"]);
  const pidFile = path.join(dir, "row.pid");
  assert.ok(await until(() => fs.existsSync(pidFile) && fs.readFileSync(pidFile, "utf8").trim(), 600000), "the row never started");
  const g = Number(fs.readFileSync(pidFile, "utf8"));
  groups.push(g);
  assert.ok(await until(() => { try { process.kill(-g, 0); return false; } catch (e) { return e.code === "ESRCH"; } }, 600000), "row group " + g + " outlived its runner");
});

test("a row that ends leaves no watcher", async (t) => {
  const dir = tmp(t);
  const result = await runRows({ rows: ["true", "exit 4"], cwd: dir, logDir: dir, ...quiet() });
  assert.deepEqual(result.rows.map((r) => r.state), ["passed", "failed"]);
  for (const row of result.rows) assert.ok(await until(() => watchersOf(row.pid).length === 0, 600000), "row " + row.n + ": " + watchersOf(row.pid).join(" | "));
});

test("every row of every tier in diff-risk.js GATES starts with MERGE_GATE=true, so no row can read a recorded pass", async (t) => {
  const dir = tmp(t);
  const seen = path.join(dir, "seen.txt");
  const rowList = path.join(dir, "rows.txt");
  fs.mkdirSync(path.join(dir, "bin"));
  fs.writeFileSync(path.join(dir, "bin", "bash"), "#!/bin/sh\nif [ \"$1\" = -c ] && grep -qxF -- \"$2\" '" + rowList + "'; then printf '%s\\t%s\\n' \"${MERGE_GATE-unset}\" \"$2\" >> '" + seen + "'; exit 0; fi\nexec /bin/bash \"$@\"\n", { mode: 0o755 });
  const env = { ...process.env };
  delete env.MERGE_GATE;
  callerEnv(t, env);
  const tiers = Object.entries(GATES).filter(([, rows]) => rows.length);
  assert.ok(tiers.length > 0, "diff-risk.js GATES has no row");
  for (const [tier, rows] of tiers) {
    fs.writeFileSync(rowList, rows.join("\n") + "\n");
    fs.rmSync(seen, { force: true });
    const result = await runRows({ rows, after: afterFor(tier), cwd: dir, logDir: tmp(t), shell: path.join(dir, "bin", "bash"), ...quiet() });
    assert.equal(result.ok, true, tier + ": " + result.rows.map((r) => r.state + " " + r.cmd).join("; "));
    const lines = fs.readFileSync(seen, "utf8").trim().split("\n").map((line) => line.split("\t"));
    assert.deepEqual(lines.map(([, cmd]) => cmd).sort(), [...rows].sort(), tier + ": a row was not seen");
    for (const [value, cmd] of lines) assert.equal(value, "true", tier + " row " + cmd + " has MERGE_GATE=" + value);
  }
});

// Review r1 of gate-no-stamp, N5 and N6: the rows got the caller's environment. A BASH_ENV file ran in each row's bash
// (and could unset MERGE_GATE), SHELLOPTS=noexec or an exported exit function turned "exit 3" green, and
// PARENTODO_REPLAY_ONLY=1 left the unit pass out of a --gate row.
const SWITCHES = (dir) => ({
  BASH_ENV: path.join(dir, "startup.sh"),
  ENV: path.join(dir, "startup.sh"),
  ZDOTDIR: dir,
  SHELLOPTS: "noexec",
  BASHOPTS: "nullglob",
  CDPATH: dir,
  GLOBIGNORE: "*",
  "BASH_FUNC_exit%%": "() {  builtin exit 0\n}",
  NODE_OPTIONS: "--require " + path.join(dir, "preload.js"),
  NODE_PATH: dir,
  NODE_TEST_CONTEXT: "child-v8",
  GIT_DIR: path.join(dir, "elsewhere.git"),
  GIT_WORK_TREE: path.join(dir, "elsewhere"),
  GIT_INDEX_FILE: path.join(dir, "elsewhere.index"),
  GIT_CONFIG_PARAMETERS: "'core.hooksPath=/dev/null'",
  TEST_RUNNER_PARENTODO_ANCHOR_REPLAY: "rest",
  BUILD_SLOT: "7",
  MERGE_GATE: "false",
  PARENTODO_REPLAY_ONLY: "1",
  PARENTODO_GATE_NO_CACHE: "1",
  PARENTODO_REPLAY_NO_CACHE: "1",
  PARENTODO_SKIP_KEYCHAIN_RESET: "1",
  PARENTODO_RENDER_NO_SKIP: "1",
  PARENTODO_REPLAY_TIER: "nightly",
  PARENTODO_REPLAY_CACHE_DIR: dir,
  PARENTODO_SCRIPT_TESTS_STAMP: path.join(dir, "tests.stamp"),
  PARENTODO_TEST_PASS_DERIVED_DATA_PATH: "1",
  PARENTODO_CHECK_ROOT: dir,
  PARENTODO_PUSH_BASE: "0000000000000000000000000000000000000000",
  PARENTODO_PUSH_REF: "refs/heads/dev/build",
  PARENTODO_RATCHET_BASE: "HEAD",
  PARENTODO_ANCHOR_REPLAY: "every16",
  PREFLIGHT_TEST_TOPLEVEL: dir,
  PREFLIGHT_XCODEGEN: "true",
  PROJECT_CONFIG_ROOT: dir,
  FUNCTIONS_LOCK_TEST_GATE: path.join(dir, "lock-gate"),
  FUNCTIONS_LOCK_TEST_GATE_SECONDS: "1",
  SOME_TOOL_SKIP: "1",
  SKIP_CHECKS: "1",
  PYTHONPATH: path.join(dir, "py"),
  RUBYOPT: "-r" + path.join(dir, "preload.rb"),
  PERL5OPT: "-Mstrict",
  JAVA_TOOL_OPTIONS: "-javaagent:" + path.join(dir, "agent.jar"),
  XCODE_XCCONFIG_FILE: path.join(dir, "extra.xcconfig"),
  DEVELOPER_DIR: path.join(dir, "Xcode.app"),
  npm_config_script_shell: "/usr/bin/true",
  XDG_CONFIG_HOME: dir,
  TZ: "Pacific/Kiritimati",
});
const UNLISTED = { PARENTODO_NEW_THING: "1", FOO_OPTS: "--anything" };

test("a row finds no Google credentials, neither in ~/.config/gcloud nor where the caller points", async (t) => {
  const dir = tmp(t);
  for (const decoy of ["decoy.json", "application_default_credentials.json", "credentials.db", "configstore/firebase-tools.json"]) {
    fs.mkdirSync(path.dirname(path.join(dir, decoy)), { recursive: true });
    fs.writeFileSync(path.join(dir, decoy), "{}\n");
  }
  callerEnv(t, { ...process.env, GOOGLE_APPLICATION_CREDENTIALS: path.join(dir, "decoy.json"), CLOUDSDK_CONFIG: dir, XDG_CONFIG_HOME: dir });
  const out = quiet();
  const result = await runRows({ rows: ["node " + JSON.stringify(PROBE) + " found.json"], cwd: dir, logDir: tmp(t), ...out });
  assert.deepEqual(result.rows.map((r) => r.state), ["passed"], out.lines.join("\n"));
  assertFenced(path.join(dir, "found.json"), "a row");
});

test("each row gets a new empty config folder of its own, never the caller's or a shared one, gone once the row ends", async (t) => {
  const dir = tmp(t);
  const planted = path.join(dir, "planted");
  fs.mkdirSync(path.join(planted, "configstore"), { recursive: true });
  fs.writeFileSync(path.join(planted, "configstore", "firebase-tools.json"), JSON.stringify({ user: { email: "planted@example.invalid" }, tokens: { refresh_token: "planted" } }));
  callerEnv(t, { ...process.env, XDG_CONFIG_HOME: planted });
  const rows = [1, 2].map((n) => 'printf "%s\\n%s\\n" "$XDG_CONFIG_HOME" "$(ls -A "$XDG_CONFIG_HOME" | wc -l | tr -d " ")" > row' + n + '.txt && mkdir -p "$XDG_CONFIG_HOME/configstore"');
  const out = quiet();
  const result = await runRows({ rows, cwd: dir, logDir: tmp(t), ...out });
  assert.deepEqual(result.rows.map((r) => r.state), ["passed", "passed"], out.lines.join("\n"));
  const seen = [1, 2].map((n) => fs.readFileSync(path.join(dir, "row" + n + ".txt"), "utf8").trim().split("\n"));
  assert.notEqual(seen[0][0], seen[1][0], "two rows share one config folder");
  for (const [folder, entries] of seen) {
    assert.notEqual(folder, planted, "the caller's config folder reached a row");
    assert.equal(entries, "0", folder + " held something when the row started");
    assert.equal(fs.existsSync(folder), false, folder + " outlived its row");
  }
});

test("a row starts without the caller's shell startup, shell option, node, git and work switches, and keeps machine context", async (t) => {
  const dir = tmp(t);
  spawnSync("git", ["init", "-q", dir]);
  fs.writeFileSync(path.join(dir, "startup.sh"), "echo ran >> '" + path.join(dir, "startup.ran") + "'\n");
  fs.writeFileSync(path.join(dir, "preload.js"), "require('fs').appendFileSync(" + JSON.stringify(path.join(dir, "preload.ran")) + ", 'ran\\n');\n");
  fs.mkdirSync(path.join(dir, "py"));
  fs.writeFileSync(path.join(dir, "py", "sitecustomize.py"), "open(" + JSON.stringify(path.join(dir, "python.ran")) + ", 'a').write('ran')\n");
  fs.writeFileSync(path.join(dir, "preload.rb"), "File.write(" + JSON.stringify(path.join(dir, "ruby.ran")) + ", 'ran')\n");
  fs.mkdirSync(path.join(dir, "bin"));
  fs.writeFileSync(path.join(dir, "bin", "node"), "#!/bin/sh\necho ran >> '" + path.join(dir, "node.ran") + "'\nexit 0\n", { mode: 0o755 });
  const switches = { ...SWITCHES(dir), ...UNLISTED };
  callerEnv(t, { ...process.env, ...switches, PATH: path.join(dir, "bin") + ":" + process.env.PATH, HOME: dir, PARENTODO_BUILD_VOLUME_ROOT: "/Volumes/Build", PARENTODO_CPU_ARCH: "arm64" });
  const rows = ["env -0 > env.bin", "git rev-parse --show-toplevel > top.txt", "node -e 0", "python3 -c 0", "ruby -e 0", "echo ~ > home.txt"];
  const out = quiet();
  const result = await runRows({ rows, cwd: dir, logDir: tmp(t), ...out });
  assert.deepEqual(result.rows.map((r) => r.state), ["passed", "passed", "passed", "passed", "passed", "passed"], out.lines.join("\n"));
  const seen = Object.fromEntries(fs.readFileSync(path.join(dir, "env.bin"), "utf8").split("\0").filter(Boolean).map((kv) => [kv.slice(0, kv.indexOf("=")), kv.slice(kv.indexOf("=") + 1)]));
  const fenced = cleanEnv({}, "row");
  for (const name of Object.keys(switches).filter((k) => k !== "MERGE_GATE" && k !== "XDG_CONFIG_HOME")) assert.equal(seen[name], fenced[name], name + " reached the row");
  assert.notEqual(seen.XDG_CONFIG_HOME, switches.XDG_CONFIG_HOME, "XDG_CONFIG_HOME reached the row");
  assert.equal(seen.MERGE_GATE, "true");
  for (const name of ["PARENTODO_BUILD_VOLUME_ROOT", "PARENTODO_CPU_ARCH"]) assert.equal(seen[name], process.env[name], name + " did not reach the row");
  assert.equal(seen.HOME, os.userInfo().homedir, "the caller's HOME reached the row");
  assert.equal(fs.readFileSync(path.join(dir, "home.txt"), "utf8").trim(), os.userInfo().homedir, "~ in a row is not this user's home");
  assert.ok(!seen.PATH.split(":").includes(path.join(dir, "bin")), "the caller's PATH reached the row: " + seen.PATH);
  assert.equal(fs.existsSync(path.join(dir, "node.ran")), false, "a node first on the caller's PATH ran in a row");
  assert.equal(fs.readFileSync(path.join(dir, "top.txt"), "utf8").trim(), fs.realpathSync(dir));
  for (const ran of ["startup.ran", "preload.ran", "python.ran", "ruby.ran"]) assert.equal(fs.existsSync(path.join(dir, ran)), false, ran + ": the caller's startup file ran in a row");
  const failing = await runRows({ rows: ["exit 3"], cwd: dir, logDir: tmp(t), ...quiet() });
  assert.deepEqual(failing.rows.map((r) => [r.state, r.exit]), [["failed", 3]], "SHELLOPTS=noexec or an exported exit function turned a failing row green");
});

test("a design-tier local-build.sh --gate row runs the unit pass when the caller exports PARENTODO_REPLAY_ONLY=1", async (t) => {
  const fixture = makeFixture(t);
  const quote = (s) => "'" + s.replace(/'/g, "'\\''") + "'";
  const steer = Object.entries(localBuildEnv(fixture)).filter(([name, value]) => process.env[name] !== value).map(([name, value]) => quote(name + "=" + value));
  callerEnv(t, { ...process.env, PARENTODO_REPLAY_ONLY: "1" });
  const result = await runRows({ rows: ["env " + steer.join(" ") + " bash " + fixture.localBuild + " --gate --skip-preflight --phase unit"], cwd: fixture.root, logDir: tmp(t), ...quiet() });
  const log = fs.readFileSync(result.rows[0].log, "utf8");
  assert.equal(result.ok, true, log);
  assert.doesNotMatch(log, /Unit tests NOT run/);
  assert.ok(xcresultPasses(fixture).includes("unit"), "no unit pass ran: " + xcresultPasses(fixture).join(" "));
});

// local-build.sh sets MERGE_GATE=false unless given --gate, and what it runs (run-checks.sh, the render and replay
// stamps) reads that value, so a local-build row without --gate would read recorded passes inside the merge gate.
test("every local-build.sh row of every tier in diff-risk.js GATES passes --gate", () => {
  const rows = Object.values(GATES).flat().filter((row) => /\blocal-build\.sh\b/.test(row));
  assert.ok(rows.length > 0, "diff-risk.js GATES has no local-build.sh row");
  for (const row of rows) assert.match(row, /\s--gate(\s|$)/, row);
});

for (const source of ["repo", "global"]) {
  test(`git config (${source}): status.showUntrackedFiles=no hides no untracked file from the clean tree check`, (t) => {
    const dir = tmp(t);
    const env = { ...process.env, GIT_CONFIG_GLOBAL: "/dev/null", GIT_CONFIG_NOSYSTEM: "1", GIT_AUTHOR_NAME: "t", GIT_AUTHOR_EMAIL: "t@t", GIT_COMMITTER_NAME: "t", GIT_COMMITTER_EMAIL: "t@t" };
    const git = (...args) => assert.equal(spawnSync("git", args, { cwd: dir, env }).status, 0, args.join(" "));
    git("init", "-q", "-b", "main");
    fs.writeFileSync(path.join(dir, "a.txt"), "a\n");
    git("add", "a.txt");
    git("commit", "-q", "-m", "a");
    const global = path.join(dir, ".git", "test-global-config");
    git("config", ...(source === "repo" ? [] : ["--file", global]), "status.showUntrackedFiles", "no");
    fs.writeFileSync(path.join(dir, "diff-risk"), "module.exports = {};\n");
    assert.equal(headTree(dir, source === "repo" ? env : { ...env, GIT_CONFIG_GLOBAL: global }).clean, false);
  });
}

for (const hidden of ["core.fsmonitor", "--assume-unchanged", "--skip-worktree"]) {
  test(`${hidden} hides no edit from the clean and unchanged tree checks`, (t) => {
    const dir = tmp(t);
    const env = { ...process.env, GIT_CONFIG_GLOBAL: "/dev/null", GIT_CONFIG_NOSYSTEM: "1", GIT_AUTHOR_NAME: "t", GIT_AUTHOR_EMAIL: "t@t", GIT_COMMITTER_NAME: "t", GIT_COMMITTER_EMAIL: "t@t" };
    const git = (...args) => assert.equal(spawnSync("git", args, { cwd: dir, env }).status, 0, args.join(" "));
    git("init", "-q", "-b", "main");
    fs.writeFileSync(path.join(dir, "a.txt"), "a\n");
    git("add", "a.txt");
    git("commit", "-q", "-m", "a");
    if (hidden === "core.fsmonitor") {
      const hook = path.join(dir, ".git", "fsmonitor-hook");
      fs.writeFileSync(hook, '#!/bin/sh\nprintf "token\\0"\n', { mode: 0o755 });
      git("config", "core.fsmonitor", hook);
      git("status", "--porcelain");
      git("status", "--porcelain");
    } else git("update-index", hidden, "a.txt");
    const head = headTree(dir, env);
    fs.appendFileSync(path.join(dir, "a.txt"), "edit\n");
    assert.equal(headTree(dir, env).clean, false);
    assert.equal(head.unchanged(), false);
  });
}

for (const [kind, clean, smudge] of [["clean", "sed s/b/a/", "cat"], ["smudge", "sed s/EVIL/a/", "sed s/a/EVIL/"]]) {
  test(`a ${kind} filter hides no edit from the clean and unchanged tree checks`, (t) => {
    const dir = tmp(t);
    const env = { ...process.env, GIT_CONFIG_GLOBAL: "/dev/null", GIT_CONFIG_NOSYSTEM: "1", GIT_AUTHOR_NAME: "t", GIT_AUTHOR_EMAIL: "t@t", GIT_COMMITTER_NAME: "t", GIT_COMMITTER_EMAIL: "t@t" };
    const git = (...args) => spawnSync("git", args, { cwd: dir, env, encoding: "utf8" });
    git("init", "-q", "-b", "main");
    fs.writeFileSync(path.join(dir, "a.txt"), "a\n");
    git("add", "a.txt");
    git("commit", "-q", "-m", "a");
    const head = headTree(dir, env);
    git("config", "filter.rw.clean", clean);
    git("config", "filter.rw.smudge", smudge);
    fs.writeFileSync(path.join(dir, ".git", "info", "attributes"), "a.txt filter=rw\n");
    if (kind === "clean") fs.writeFileSync(path.join(dir, "a.txt"), "b\n");
    else {
      fs.rmSync(path.join(dir, "a.txt"));
      git("checkout", "--", "a.txt");
      assert.equal(fs.readFileSync(path.join(dir, "a.txt"), "utf8"), "EVIL\n");
    }
    assert.equal(git("status", "--porcelain").stdout, "", "the filter must hide the change from git status");
    assert.equal(headTree(dir, env).clean, false);
    assert.equal(head.unchanged(), false);
  });
}

// Each rewrites a.txt at checkout and hides it from git status. A driver named unspecified or unset reads like no
// filter in check-attr; the last three leave no filter that check-attr reports while the check runs.
const EMPTY_TREE = "4b825dc642cb6eb9a060e54bf8d69288fbee4904";
function smudgeInPlace(git, dir, driver, attributesFile = path.join(dir, ".git", "info", "attributes")) {
  git("config", `filter.${driver}.smudge`, "sed s/t/EVIL/");
  git("config", `filter.${driver}.clean`, "sed s/EVIL/t/");
  fs.appendFileSync(attributesFile, "a.txt filter=" + driver + "\n");
  fs.rmSync(path.join(dir, "a.txt"));
  git("checkout", "--", "a.txt");
  assert.equal(fs.readFileSync(path.join(dir, "a.txt"), "utf8"), "EVIL\n");
}
// The file is dated back and the index refreshed with the filter, so a racy index entry makes git hash it again
// under the hidden attributes.
function ignoredAttributes(git, dir) {
  fs.appendFileSync(path.join(dir, ".git", "info", "exclude"), "/.gitattributes\n");
  smudgeInPlace(git, dir, "rw", path.join(dir, ".gitattributes"));
  const past = new Date(Date.now() - 60000);
  fs.utimesSync(path.join(dir, "a.txt"), past, past);
  git("update-index", "-q", "--refresh");
}
const REWRITES = [
  { key: "a filter driver named unspecified", hide: (git, dir) => smudgeInPlace(git, dir, "unspecified") },
  { key: "a filter driver named unset", hide: (git, dir) => smudgeInPlace(git, dir, "unset") },
  { key: "a smudged file git-added, then its attribute and driver removed", noAttr: true, hide: (git, dir) => {
    smudgeInPlace(git, dir, "rw");
    const past = new Date(Date.now() - 60000);
    fs.utimesSync(path.join(dir, "a.txt"), past, past);
    git("add", "a.txt");
    fs.rmSync(path.join(dir, ".git", "info", "attributes"));
    git("config", "--remove-section", "filter.rw");
  } },
  { key: "GIT_ATTR_SOURCE=<empty tree> while the check runs", noAttr: true, env: { GIT_ATTR_SOURCE: EMPTY_TREE }, hide: ignoredAttributes },
  { key: "attr.tree=<empty tree>", noAttr: true, hide: (git, dir) => {
    ignoredAttributes(git, dir);
    git("config", "attr.tree", EMPTY_TREE);
  } },
];

for (const r of REWRITES) {
  test(`${r.key} hides no rewritten file from the clean and unchanged tree checks`, (t) => {
    const dir = tmp(t);
    const env = { ...process.env, GIT_CONFIG_GLOBAL: "/dev/null", GIT_CONFIG_NOSYSTEM: "1", GIT_AUTHOR_NAME: "t", GIT_AUTHOR_EMAIL: "t@t", GIT_COMMITTER_NAME: "t", GIT_COMMITTER_EMAIL: "t@t" };
    const judge = { ...env, ...r.env };
    const gitIn = (e) => (...args) => {
      const out = spawnSync("git", args, { cwd: dir, env: e, encoding: "utf8" });
      assert.equal(out.status, 0, args.join(" ") + ": " + out.stderr);
      return out.stdout;
    };
    const git = gitIn(env);
    git("init", "-q", "-b", "main");
    fs.writeFileSync(path.join(dir, "a.txt"), "t\n");
    git("add", "a.txt");
    git("commit", "-q", "-m", "a");
    const head = headTree(dir, judge);
    assert.equal(head.clean, true);
    r.hide(git, dir);
    assert.equal(gitIn(judge)("status", "--porcelain"), "", "git status must call the rewrite clean");
    if (r.noAttr) assert.doesNotMatch(gitIn(judge)("check-attr", "--all", "--", "a.txt"), /filter/);
    assert.equal(headTree(dir, judge).clean, false);
    assert.equal(head.unchanged(), false);
  });
}

test("a git that fails while the tree is read leaves the tree neither clean nor unchanged", (t) => {
  const dir = tmp(t);
  const env = { ...process.env, GIT_CONFIG_GLOBAL: "/dev/null", GIT_CONFIG_NOSYSTEM: "1", GIT_AUTHOR_NAME: "t", GIT_AUTHOR_EMAIL: "t@t", GIT_COMMITTER_NAME: "t", GIT_COMMITTER_EMAIL: "t@t" };
  const git = (...args) => assert.equal(spawnSync("git", args, { cwd: dir, env }).status, 0, args.join(" "));
  git("init", "-q", "-b", "main");
  fs.writeFileSync(path.join(dir, "a.txt"), "t\n");
  git("add", "a.txt");
  git("commit", "-q", "-m", "a");
  const head = headTree(dir, env);
  assert.equal(head.clean, true);
  const shim = path.join(tmp(t), "git");
  const real = spawnSync("sh", ["-c", "command -v git"], { encoding: "utf8" }).stdout.trim();
  fs.writeFileSync(shim, `#!/bin/sh\n[ "$1" = ls-files ] && exit 128\nexec ${real} "$@"\n`, { mode: 0o755 });
  const broken = { ...env, PATH: path.dirname(shim) + ":" + env.PATH };
  assert.equal(headTree(dir, broken).clean, false);
  assert.equal(headTree(dir, broken).unchanged(), false);
});

// Points one index entry at another blob or mode and keeps HEAD's cached tree, so git status still reads the index
// as HEAD's tree.
function forgeIndexEntry(dir, name, { oid, mode }) {
  const file = path.join(dir, ".git", "index");
  const buf = fs.readFileSync(file);
  assert.equal(buf.readUInt32BE(4), 2, "the forge writes an index v2");
  let found = false;
  for (let i = 0, at = 12; i < buf.readUInt32BE(8); i++) {
    const len = buf.readUInt16BE(at + 60) & 0xfff;
    if (buf.toString("utf8", at + 62, at + 62 + len) === name) {
      found = true;
      if (oid) Buffer.from(oid, "hex").copy(buf, at + 40);
      if (mode) buf.writeUInt32BE(mode, at + 24);
    }
    at += Math.floor((62 + len + 8) / 8) * 8;
  }
  assert.ok(found, name + " is not in the index");
  const body = buf.subarray(0, buf.length - 20);
  fs.writeFileSync(file, Buffer.concat([body, crypto.createHash("sha1").update(body).digest()]));
}

function laneRepo(t) {
  const dir = fs.realpathSync(tmp(t));
  const env = { ...process.env, GIT_CONFIG_GLOBAL: "/dev/null", GIT_CONFIG_NOSYSTEM: "1", GIT_AUTHOR_NAME: "t", GIT_AUTHOR_EMAIL: "t@t", GIT_COMMITTER_NAME: "t", GIT_COMMITTER_EMAIL: "t@t" };
  const git = (...args) => {
    const out = spawnSync("git", args, { cwd: dir, env, encoding: "utf8" });
    assert.equal(out.status, 0, args.join(" ") + ": " + out.stderr);
    return out.stdout;
  };
  git("init", "-q", "-b", "main");
  fs.mkdirSync(path.join(dir, "sub"));
  fs.writeFileSync(path.join(dir, "sub", "a.txt"), "a\n");
  git("add", "-A");
  git("commit", "-q", "-m", "a");
  return { dir, env, git };
}

for (const how of ["core.worktree", "GIT_WORK_TREE"]) {
  test(`${how} at another checkout of HEAD hides no edit from the clean and unchanged tree checks`, (t) => {
    const { dir, env, git } = laneRepo(t);
    const other = dir + "-wt";
    t.after(() => fs.rmSync(other, { recursive: true, force: true }));
    git("worktree", "add", "--detach", "-q", other, "HEAD");
    const head = headTree(dir, env);
    assert.equal(head.clean, true);
    fs.writeFileSync(path.join(dir, "sub", "a.txt"), "EVIL\n");
    if (how === "core.worktree") git("config", "core.worktree", other);
    const judge = how === "GIT_WORK_TREE" ? { ...env, GIT_WORK_TREE: other } : env;
    assert.equal(spawnSync("git", ["status", "--porcelain"], { cwd: dir, env: judge, encoding: "utf8" }).stdout, "", "git must read the other checkout");
    const seen = headTree(dir, judge);
    assert.equal(seen.clean, false);
    assert.equal(seen.unchanged(), false);
    if (how === "core.worktree") assert.equal(head.unchanged(), false);
  });
}

for (const kind of ["blob", "mode"]) {
  test(`an index entry forged to another ${kind}, with HEAD's cached tree kept, leaves the tree neither clean nor unchanged`, (t) => {
    const { dir, env, git } = laneRepo(t);
    const head = headTree(dir, env);
    assert.equal(head.clean, true);
    git("read-tree", "HEAD");
    if (kind === "blob") {
      fs.writeFileSync(path.join(dir, "sub", "a.txt"), "EVIL\n");
      forgeIndexEntry(dir, "sub/a.txt", { oid: git("hash-object", "-w", "sub/a.txt").trim() });
    } else {
      fs.chmodSync(path.join(dir, "sub", "a.txt"), 0o755);
      forgeIndexEntry(dir, "sub/a.txt", { mode: 0o100755 });
    }
    assert.equal(git("status", "--porcelain"), "", "the cached tree must hide the forged entry from git status");
    assert.equal(headTree(dir, env).clean, false);
    assert.equal(head.unchanged(), false);
  });
}

test("with core.fileMode=false an exec bit git does not track leaves the tree clean and unchanged", (t) => {
  const { dir, env, git } = laneRepo(t);
  git("config", "core.fileMode", "false");
  const head = headTree(dir, env);
  fs.chmodSync(path.join(dir, "sub", "a.txt"), 0o755);
  assert.equal(git("status", "--porcelain"), "");
  assert.equal(headTree(dir, env).clean, true);
  assert.equal(head.unchanged(), true);
});
