const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { spawnSync, execFileSync } = require("node:child_process");
const test = require("node:test");
const deps = require("./script-test-deps");
const { sourcedBy } = require("./lib/test-deps");

const ROOT = path.resolve(__dirname, "../..");
const REAL = fs.readFileSync(path.join(ROOT, deps.MANIFEST), "utf8");
const GATE_ONLY = fs.readFileSync(path.join(ROOT, deps.GATE_ONLY), "utf8");
const TESTS = deps.listTests(ROOT);
const picked = (...changed) => deps.select(changed, REAL, TESTS, GATE_ONLY);

// sync-s2b (2026-11-26): a replay-suites.txt row broke 6 script tests, and no hook ran one of them.
test("a changed replay-suites.txt row selects the local-build tests that read the table", () => {
  const plan = picked("scripts/build/replay-suites.txt");
  assert.equal(plan.kind, "some", plan.reason);
  for (const name of ["scripts/build/local-build.test.js", "scripts/build/local-build-emulator.test.js"]) assert.ok(plan.tests.includes(name), name + ": " + plan.reason);
  assert.ok(plan.tests.length < TESTS.length / 2, "a table row must not select most script tests: " + plan.reason);
  assert.match(plan.reason, /^SCRIPT_TESTS: \d+ of \d+ test files selected \(.*\), \d+ skipped: they read no changed file$/);
});

test("the gate-only list names at most 6 real script tests, each with a reason, and a change that selects one defers it by name", () => {
  const entries = deps.parseGateOnly(GATE_ONLY);
  assert.ok(entries.size >= 1 && entries.size <= 6, entries.size + " gate-only tests: every one is a test no commit can fail");
  for (const [one, reason] of entries) {
    assert.ok(TESTS.includes(one), one + " is no script test file");
    assert.ok(reason.length >= 10 && !reason.includes("\t"), one + ": a one-line reason");
  }
  const plan = picked("scripts/build/lib/m4-simulator.sh");
  assert.ok(!plan.tests.includes("scripts/build/build-slot.test.js"));
  assert.deepEqual(plan.deferred.map(({ test }) => test).filter((one) => one === "scripts/build/build-slot.test.js"), ["scripts/build/build-slot.test.js"]);
  assert.ok(picked("scripts/build/build-slot.test.js").tests.includes("scripts/build/build-slot.test.js"), "a staged gate-only test still runs");
  for (const one of entries.keys()) assert.ok(!picked(deps.MANIFEST).tests.includes(one), one + " ran in the full set");
  assert.throws(() => deps.parseGateOnly("scripts/a.test.js\n"), /is not a 'test<TAB>reason' line/);
});

test("a changed lib file that a tested script sources selects that script's test", () => {
  for (const lib of sourcedBy("scripts/build/sim-guard.sh", ROOT)) assert.ok(picked(lib).tests.includes("scripts/build/sim-guard.test.js"), lib + ": " + picked(lib).reason);
  for (const lib of sourcedBy("scripts/build/local-build.sh", ROOT)) {
    const plan = picked(lib);
    assert.ok(plan.tests.some((one) => one.startsWith("scripts/build/local-build")), lib + ": " + plan.reason);
  }
});

test("a new docs file selects only the tests that list the top of the repo, and the harness selects all of them", () => {
  const entries = deps.parseManifest(REAL);
  const top = TESTS.filter((one) => entries.get(one).has("*"));
  assert.ok(top.length <= 3, "a test that lists the repo top runs on every commit: " + top.join(", "));
  assert.deepEqual(picked("docs/policies/new-page.md").tests, top);
  for (const file of [deps.MANIFEST, "scripts/verify/lib/test-deps.js", "scripts/verify/functions-test-trace.js", "scripts/verify/checks.d/53-script-tests.sh", "scripts/node_modules/x/index.js", "package.json"]) {
    assert.equal(picked(file).kind, "full", file);
  }
});

test("the recorded list names every script test of today and no test that is gone, in the form --record writes", () => {
  const entries = deps.parseManifest(REAL);
  assert.deepEqual([...entries.keys()].sort(), [...TESTS].sort(), "Fix: node scripts/verify/script-test-deps.js --record && git add " + deps.MANIFEST);
  assert.equal(deps.formatManifest(entries), REAL);
  assert.ok(TESTS.includes("parentodo-ios/scripts/gate-stamp.test.js") && TESTS.includes("scripts/verify/script-test-deps.test.js"));
});

test("sourcedBy reads the literal source forms one level deep and skips computed and missing paths", (t) => {
  const dir = tree(t, {
    "scripts/run.sh": [
      "#!/bin/bash",
      'source "$SCRIPT_DIR/lib/a.sh"',
      '. "$(cd "$(dirname "$0")" && pwd)/lib/b.sh"',
      'source "$(dirname "$0")/lib/c.sh"',
      'source "$REPO_DIR/scripts/lib/d.sh"',
      "source scripts/lib/e.sh",
      'source "$dir/$name.sh"',
      'source "$SCRIPT_DIR/lib/missing.sh"',
      "  # source scripts/lib/f.sh",
    ].join("\n") + "\n",
    "scripts/lib/a.sh": 'source "$SCRIPT_DIR/deeper.sh"\n',
    "scripts/lib/b.sh": "", "scripts/lib/c.sh": "", "scripts/lib/d.sh": "", "scripts/lib/e.sh": "", "scripts/lib/f.sh": "", "scripts/deeper.sh": "",
    "scripts/notes.txt": 'source "$SCRIPT_DIR/lib/a.sh"\n',
  });
  assert.deepEqual(sourcedBy("scripts/run.sh", dir), ["scripts/lib/a.sh", "scripts/lib/b.sh", "scripts/lib/c.sh", "scripts/lib/d.sh", "scripts/lib/e.sh"]);
  assert.deepEqual(sourcedBy("scripts/notes.txt", dir), [], "not a shell script");
});

const COPIES = ["scripts/verify/script-test-gate-only.txt", "scripts/verify/script-test-deps.js", "scripts/verify/lib/test-deps.js", "scripts/verify/functions-test-trace.js", "scripts/verify/checks.d/53-script-tests.sh", "scripts/verify/lib/changed-paths.js"];
const RUNS_SCRIPT = [
  'const { execFileSync } = require("node:child_process");',
  'require("node:test")("runs the script", () => { execFileSync("bash", ["scripts/tool.sh"], { cwd: require("node:path").resolve(__dirname, "..") }); });',
].join("\n") + "\n";
const FILES = {
  "scripts/tool.sh": '#!/bin/bash\nSCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"\nsource "$SCRIPT_DIR/lib/one.sh"\n',
  "scripts/lib/one.sh": 'source "$SCRIPT_DIR/lib/two.sh"\n',
  "scripts/lib/two.sh": "",
  "scripts/tool.test.js": RUNS_SCRIPT,
  "scripts/data.txt": "x\n",
  "scripts/reads.test.js": 'require("node:fs").readFileSync(require("node:path").join(__dirname, "data.txt"));\nrequire("node:test")("reads", () => {});\n',
  "scripts/verify/script-test-gate-only.txt": "# fixture\n",
};

test("--record lists the script a child runs, the files it sources one level deep, and a #child line that selects nothing", (t) => {
  const repo = fakeRepo(t, FILES);
  const recorded = repo.run(["--record"]);
  assert.equal(recorded.status, 0, recorded.stdout + recorded.stderr);
  const entries = deps.parseManifest(repo.read(deps.MANIFEST));
  assert.deepEqual([...entries.get("scripts/tool.test.js")].sort(), ["#child bash scripts/tool.sh", "scripts/lib/one.sh", "scripts/tool.sh", "scripts/tool.test.js"]);
  assert.deepEqual([...entries.get("scripts/reads.test.js")].sort(), ["scripts/data.txt", "scripts/reads.test.js"]);
  assert.equal(repo.run(["--select"], "scripts/lib/one.sh\0").stdout, "some\nscripts/tool.test.js\n");
  assert.equal(repo.run(["--select"], "scripts/data.txt\0").stdout, "some\nscripts/reads.test.js\n");
  assert.equal(repo.run(["--select"], "scripts/lib/two.sh\0").stdout, "none\n", "two levels deep is not followed");
  assert.equal(repo.run(["--select"], "#child bash scripts/tool.sh\0").stdout, "none\n");
  assert.equal(repo.run(["--check"]).status, 0);
});

test("--current fails on a test without an entry and on an entry whose test is gone, and runs no test", (t) => {
  const repo = fakeRepo(t, FILES);
  assert.equal(repo.run(["--record"]).status, 0);
  assert.equal(repo.run(["--current"]).status, 0);
  repo.write("scripts/new.test.js", 'require("node:test")("new", () => { throw new Error("ran"); });\n');
  const added = repo.run(["--current"]);
  assert.equal(added.status, 1);
  assert.match(added.stderr, /SCRIPT_TESTS:DEPS_STALE: 1 test file\(s\) have no entry in scripts\/verify\/script-test-deps\.txt \(scripts\/new\.test\.js\).*Fix: node scripts\/verify\/script-test-deps\.js --record scripts\/new\.test\.js/);
  assert.doesNotMatch(added.stdout + added.stderr, /ran/);
  fs.rmSync(path.join(repo.dir, "scripts/new.test.js"));
  fs.renameSync(path.join(repo.dir, "scripts/reads.test.js"), path.join(repo.dir, "scripts/renamed.test.js"));
  const renamed = repo.run(["--current"]);
  assert.equal(renamed.status, 1);
  assert.match(renamed.stderr, /no entry in .*\(scripts\/renamed\.test\.js\)/);
  assert.match(renamed.stderr, /names 1 test file\(s\) that no longer exist \(scripts\/reads\.test\.js\)/);
});

test("--run fails a test that reads a path its entry lacks, and a failing test", (t) => {
  const repo = fakeRepo(t, FILES);
  assert.equal(repo.run(["--record"]).status, 0);
  repo.write("scripts/other.txt", "y\n");
  repo.write("scripts/reads.test.js", 'require("node:fs").readFileSync(require("node:path").join(__dirname, "other.txt"));\nrequire("node:test")("reads", () => {});\n');
  const stale = repo.run(["--run", "scripts/reads.test.js"]);
  assert.equal(stale.status, 1);
  assert.match(stale.stderr, /SCRIPT_TESTS:DEPS_STALE: scripts\/reads\.test\.js reads 1 path\(s\) .* \(scripts\/other\.txt\)/);
  repo.write("scripts/reads.test.js", 'require("node:fs").readFileSync(require("node:path").join(__dirname, "data.txt"));\nrequire("node:test")("it breaks", () => { throw new Error("no"); });\n');
  const failing = repo.run(["--run", "scripts/reads.test.js"]);
  assert.equal(failing.status, 1);
  assert.match(failing.stderr, /SCRIPT_TESTS:TESTS_FAILED: script tests failed .*Fix: run node --test scripts\/reads\.test\.js/);
});

test("53-script-tests --staged runs only the selected tests, says which in one line, and fails a broken one", (t) => {
  const repo = fakeRepo(t, FILES);
  assert.equal(repo.run(["--record"]).status, 0);
  repo.git("init", "-q");
  repo.git("add", "-A");
  repo.git("-c", "user.name=t", "-c", "user.email=t@example.com", "commit", "-qm", "base");
  const check = () => spawnSync("bash", [path.join(repo.dir, "scripts/verify/checks.d/53-script-tests.sh"), "--staged"], { cwd: repo.dir, encoding: "utf8", env: { ...process.env, PARENTODO_CHECK_ROOT: repo.dir } });

  repo.write("docs/a.md", "a\n");
  repo.git("add", "docs/a.md");
  const docs = check();
  assert.equal(docs.status, 0, docs.stderr);
  assert.match(docs.stderr, /^SCRIPT_TESTS: no script test reads a changed file \(1 changed\), 0 of 2 run$/m);

  repo.write("scripts/lib/one.sh", "# edited\n");
  repo.git("add", "scripts/lib/one.sh");
  const lib = check();
  assert.equal(lib.status, 0, lib.stderr);
  assert.match(lib.stderr, /^SCRIPT_TESTS: 1 of 2 test files selected \(tool\.test\.js reads scripts\/lib\/one\.sh\), 1 skipped/m);

  repo.write("scripts/tool.sh", "#!/bin/bash\nexit 3\n");
  repo.git("add", "scripts/tool.sh");
  const broken = check();
  assert.equal(broken.status, 1, broken.stderr);
  assert.match(broken.stderr, /SCRIPT_TESTS:TESTS_FAILED/);

  repo.git("checkout", "HEAD", "--", "scripts/tool.sh");
  repo.write("scripts/new.test.js", 'require("node:test")("new", () => {});\n');
  repo.git("add", "scripts/new.test.js");
  const unlisted = check();
  assert.equal(unlisted.status, 1, unlisted.stderr);
  assert.match(unlisted.stderr, /SCRIPT_TESTS:DEPS_STALE: 1 test file\(s\) have no entry/);
  repo.git("rm", "-q", "--cached", "scripts/new.test.js");
  fs.rmSync(path.join(repo.dir, "scripts/new.test.js"));

  repo.write("scripts/verify/script-test-gate-only.txt", "scripts/reads.test.js\tfixture: deferred\n");
  repo.git("add", "scripts/verify/script-test-gate-only.txt");
  repo.git("-c", "user.name=t", "-c", "user.email=t@example.com", "commit", "-qm", "gate-only");
  repo.write("scripts/reads.test.js", 'require("node:fs").readFileSync(require("node:path").join(__dirname, "data.txt"));\nrequire("node:test")("reads", () => {});\n');
  repo.write("scripts/data.txt", "changed\n");
  repo.git("add", "scripts/data.txt");
  const deferred = check();
  assert.equal(deferred.status, 0, deferred.stderr);
  assert.match(deferred.stderr, /^SCRIPT_TESTS: no script test outside the gate-only list reads a changed file/m);
  assert.match(deferred.stderr, /^SCRIPT_TESTS: deferred to the gate: scripts\/reads\.test\.js \(fixture: deferred\)$/m);

  repo.write("scripts/build/gate-running.sh", "#!/bin/bash\necho 4242\n");
  fs.chmodSync(path.join(repo.dir, "scripts/build/gate-running.sh"), 0o755);
  repo.write("scripts/lib/one.sh", "# again\n");
  repo.git("add", "scripts/lib/one.sh");
  const quiet = check();
  assert.equal(quiet.status, 0, quiet.stderr);
  assert.match(quiet.stderr, /^SCRIPT_TESTS: a merge gate runs on this Mac .*one at a time\.$/m);

  const all = spawnSync("bash", [path.join(repo.dir, "scripts/verify/checks.d/53-script-tests.sh"), "--all"], { cwd: repo.dir, encoding: "utf8", env: { ...process.env, PARENTODO_CHECK_ROOT: repo.dir } });
  assert.equal(all.status, 0, all.stderr);
  assert.match(all.stderr, /--all checks only that .* names exactly the script test files on disk/);
});

test("53-script-tests runs the tests without PARENTODO_CHECK_ROOT, so a test that runs a check on its own fixture checks that fixture", (t) => {
  const repo = fakeRepo(t, {
    "scripts/data.txt": "x\n",
    "scripts/env.test.js": 'require("node:fs").readFileSync(require("node:path").join(__dirname, "data.txt"));\nrequire("node:test")("env", () => { if (process.env.PARENTODO_CHECK_ROOT) throw new Error("PARENTODO_CHECK_ROOT leaked: " + process.env.PARENTODO_CHECK_ROOT); });\n',
    "scripts/verify/script-test-gate-only.txt": "# fixture\n",
  });
  assert.equal(repo.run(["--record"]).status, 0);
  repo.git("init", "-q");
  repo.git("add", "-A");
  repo.git("-c", "user.name=t", "-c", "user.email=t@example.com", "commit", "-qm", "base");
  repo.write("scripts/data.txt", "y\n");
  repo.git("add", "scripts/data.txt");
  const env = { ...process.env, PARENTODO_CHECK_ROOT: repo.dir };
  delete env.NODE_TEST_CONTEXT;
  const result = spawnSync("bash", [path.join(repo.dir, "scripts/verify/checks.d/53-script-tests.sh"), "--staged"], { cwd: repo.dir, encoding: "utf8", env });
  assert.match(result.stderr, /1 of 1 test files selected \(env\.test\.js reads scripts\/data\.txt\)/);
  assert.equal(result.status, 0, result.stderr);
});

// Review r1: a lister that lists nothing for a real change. Staged, it is a harness file and the full set runs (the
// test below); already committed (a lister broken by an older commit, or by git itself), git still sees the change.
test("a changed-paths.js that lists nothing for a real change fails check 53, never a silent pass", (t) => {
  const repo = fakeRepo(t, {
    "scripts/data.txt": "x\n",
    "scripts/reads.test.js": 'require("node:fs").readFileSync(require("node:path").join(__dirname, "data.txt"));\nrequire("node:test")("reads", () => {});\n',
    "scripts/verify/script-test-gate-only.txt": "# fixture\n",
  });
  assert.equal(repo.run(["--record"]).status, 0);
  const lister = "scripts/verify/lib/changed-paths.js";
  const [shebang, ...body] = repo.read(lister).split("\n");
  repo.write(lister, [shebang, 'if (require.main === module && process.argv.includes("--staged")) process.exit(0);', ...body].join("\n"));
  repo.git("init", "-q");
  repo.git("add", "-A");
  repo.git("-c", "user.name=t", "-c", "user.email=t@example.com", "commit", "-qm", "base");
  const env = { ...process.env, PARENTODO_CHECK_ROOT: repo.dir };
  delete env.NODE_TEST_CONTEXT;
  const check = () => spawnSync("bash", [path.join(repo.dir, "scripts/verify/checks.d/53-script-tests.sh"), "--staged"], { cwd: repo.dir, encoding: "utf8", env });
  assert.equal(check().status, 0, "nothing staged is a pass");
  repo.write("scripts/data.txt", "y\n");
  repo.git("add", "scripts/data.txt");
  const broken = check();
  assert.equal(broken.status, 1, broken.stderr);
  assert.match(broken.stderr, /^SCRIPT_TESTS:NO_CHANGED_PATHS: git diff --cached shows staged changes, but scripts\/verify\/lib\/changed-paths\.js --staged lists no path/m);
});

test("check 53 lists the selector harness itself, the same files as scripts/verify/script-test-deps.js", () => {
  const text = fs.readFileSync(path.join(ROOT, "scripts/verify/checks.d/53-script-tests.sh"), "utf8");
  const listed = /^harness_files=\(([^)]*)\)/m.exec(text);
  assert.ok(listed, "53-script-tests.sh has no harness_files=( ... ) list");
  assert.deepEqual(listed[1].split(/\s+/).filter(Boolean).sort(), [...deps.HARNESS].sort());
});

// Review r2: a staged lister or selector decided whether it is tested. Each probe breaks one harness file the way the
// reviewer did; a fixture test that fails only once guard.flag exists stands in for the harness's own red tests.
test("a staged harness file runs every script test without the lister or the selector, so a broken one cannot pass", (t) => {
  const probes = [
    ["the lister drops its last -z entry", "scripts/verify/lib/changed-paths.js", (text) => text.replace("  if (list.length) process.stdout.write(", "  if (nul) list.pop();\n  if (list.length) process.stdout.write(")],
    ["the lister drops its own path", "scripts/verify/lib/changed-paths.js", (text) => text.replace("  if (list.length) process.stdout.write(", '  list.splice(0, list.length, ...list.filter((one) => !one.includes("changed-paths")));\n  if (list.length) process.stdout.write(')],
    ["the selector answers none", "scripts/verify/lib/test-deps.js", (text) => text.replace("function testDeps(config) {", 'function testDeps(config) {\n  if (process.argv.includes("--select")) { process.stdout.write("none\\n"); process.exit(0); }')],
  ];
  for (const [what, file, breakIt] of probes) {
    const repo = fakeRepo(t, {
      "scripts/data.txt": "x\n",
      "scripts/reads.test.js": 'require("node:fs").readFileSync(require("node:path").join(__dirname, "data.txt"));\nrequire("node:test")("reads", () => {});\n',
      "scripts/guard.test.js": 'const fs = require("node:fs"); const path = require("node:path");\nrequire("node:test")("the harness tests", () => { if (fs.existsSync(path.join(__dirname, "guard.flag"))) throw new Error("harness test red"); });\n',
      "scripts/verify/script-test-gate-only.txt": "# fixture\n",
    });
    assert.equal(repo.run(["--record"]).status, 0, what);
    repo.write("scripts/guard.flag", "red\n");
    repo.git("init", "-q");
    repo.git("add", "-A");
    repo.git("-c", "user.name=t", "-c", "user.email=t@example.com", "commit", "-qm", "base");
    const before = repo.read(file);
    const broken = breakIt(before);
    assert.notEqual(broken, before, what + ": the probe did not change " + file);
    repo.write(file, broken);
    repo.write("scripts/data.txt", "y\n");
    repo.git("add", file, "scripts/data.txt");
    const env = { ...process.env, PARENTODO_CHECK_ROOT: repo.dir };
    delete env.NODE_TEST_CONTEXT;
    const result = spawnSync("bash", [path.join(repo.dir, "scripts/verify/checks.d/53-script-tests.sh"), "--staged"], { cwd: repo.dir, encoding: "utf8", env });
    assert.equal(result.status, 1, what + ": " + result.stderr);
    assert.match(result.stderr, /full set \(2 files, the gate-only ones too\): a file of the selector harness is staged/, what);
    assert.match(result.stderr, /harness tests/, what);
  }
});

test("a change to changed-paths.js, which decides what changed, runs the full set", () => {
  const plan = picked("scripts/verify/lib/changed-paths.js");
  assert.equal(plan.kind, "full", plan.reason);
});

test("beside a merge gate, or when gate-running.sh cannot tell, the selected files run one at a time", (t) => {
  const slow = (name) => 'const fs = require("node:fs"); const path = require("node:path");\nfs.readFileSync(path.join(__dirname, "data.txt"));\nrequire("node:test")("' + name + '", async () => {\n  const log = path.join(__dirname, "..", "order.log");\n  fs.appendFileSync(log, "start ' + name + '\\n");\n  await new Promise((done) => setTimeout(done, 400));\n  fs.appendFileSync(log, "end ' + name + '\\n");\n});\n';
  const repo = fakeRepo(t, {
    ".gitignore": "order.log\n",
    "scripts/data.txt": "x\n",
    "scripts/a.test.js": slow("a"),
    "scripts/b.test.js": slow("b"),
    "scripts/c.test.js": slow("c"),
    "scripts/verify/script-test-gate-only.txt": "# fixture\n",
  });
  repo.git("init", "-q");
  assert.equal(repo.run(["--record"]).status, 0);
  repo.git("add", "-A");
  repo.git("-c", "user.name=t", "-c", "user.email=t@example.com", "commit", "-qm", "base");
  const env = { ...process.env, PARENTODO_CHECK_ROOT: repo.dir };
  delete env.NODE_TEST_CONTEXT;
  const most = (exit) => {
    repo.write("scripts/build/gate-running.sh", "#!/bin/bash\nexit " + exit + "\n");
    fs.chmodSync(path.join(repo.dir, "scripts/build/gate-running.sh"), 0o755);
    repo.write("scripts/data.txt", "x " + exit + "\n");
    repo.git("add", "scripts/data.txt");
    fs.rmSync(path.join(repo.dir, "order.log"), { force: true });
    const result = spawnSync("bash", [path.join(repo.dir, "scripts/verify/checks.d/53-script-tests.sh"), "--staged"], { cwd: repo.dir, encoding: "utf8", env });
    assert.equal(result.status, 0, result.stderr);
    let now = 0;
    let peak = 0;
    for (const line of repo.read("order.log").trim().split("\n")) {
      now += line.startsWith("start ") ? 1 : -1;
      peak = Math.max(peak, now);
    }
    return peak;
  };
  assert.equal(most(0), 1, "a gate runs");
  assert.equal(most(2), 1, "gate-running.sh crashed, so nobody can tell");
  assert.ok(most(1) > 1, "no gate: the files run side by side");
});

test("a read of a file git ignores is not listed: it is never in a commit and differs on each run", (t) => {
  const repo = fakeRepo(t, {
    ".gitignore": "*.run.json\n",
    "scripts/run-file.test.js": 'const fs = require("node:fs"); const path = require("node:path");\nconst at = path.join(__dirname, "..", "x." + process.pid + ".run.json");\nfs.writeFileSync(at, "{}"); fs.readFileSync(at); fs.rmSync(at);\nfs.readFileSync(path.join(__dirname, "data.txt"));\nrequire("node:test")("run file", () => {});\n',
    "scripts/data.txt": "x\n",
    "scripts/verify/script-test-gate-only.txt": "# fixture\n",
  });
  repo.git("init", "-q");
  assert.equal(repo.run(["--record"]).status, 0);
  const list = repo.read("scripts/verify/script-test-deps.txt");
  assert.match(list, /^scripts\/run-file\.test\.js\tscripts\/data\.txt$/m);
  assert.doesNotMatch(list, /run\.json/);
  assert.equal(repo.run(["--check"]).status, 0);
});

test("--run --jobs takes a whole number from 1 to 99 and runs the files", (t) => {
  const repo = fakeRepo(t, FILES);
  assert.equal(repo.run(["--record"]).status, 0);
  assert.equal(repo.run(["--run", "--jobs", "2", "scripts/tool.test.js", "scripts/reads.test.js"]).status, 0);
  for (const bad of ["0", "x", "100"]) assert.equal(repo.run(["--run", "--jobs", bad, "scripts/tool.test.js"]).status, 2, bad);
});

// Pre-review attack of r3, F1: the plain harness run alone passed a staged list that lacks a read its test makes.
test("a staged list that lacks a read its test makes fails check 53 in the harness run, never a silent pass", (t) => {
  const repo = fakeRepo(t, {
    "scripts/data.txt": "x\n",
    "scripts/reads.test.js": 'require("node:fs").readFileSync(require("node:path").join(__dirname, "data.txt"));\nrequire("node:test")("reads", () => {});\n',
    "scripts/verify/script-test-gate-only.txt": "# fixture\n",
  });
  assert.equal(repo.run(["--record"]).status, 0);
  repo.git("init", "-q");
  repo.git("add", "-A");
  repo.git("-c", "user.name=t", "-c", "user.email=t@example.com", "commit", "-qm", "base");
  const list = repo.read(deps.MANIFEST);
  const trimmed = list.split("\n").filter((line) => !/^scripts\/reads\.test\.js\tscripts\/data\.txt$/.test(line)).join("\n");
  assert.notEqual(trimmed, list, "the fixture list has no reads.test.js -> data.txt line");
  repo.write(deps.MANIFEST, trimmed);
  repo.git("add", deps.MANIFEST);
  const env = { ...process.env, PARENTODO_CHECK_ROOT: repo.dir };
  delete env.NODE_TEST_CONTEXT;
  const result = spawnSync("bash", [path.join(repo.dir, "scripts/verify/checks.d/53-script-tests.sh"), "--staged"], { cwd: repo.dir, encoding: "utf8", env });
  assert.equal(result.status, 1, result.stderr);
  assert.match(result.stderr, /SCRIPT_TESTS:DEPS_STALE: scripts\/reads\.test\.js reads 1 path/);
});

// Pre-review attack 2 of r3, A1: a lister that drops a test, staged with a list --record made from it, passed.
test("a staged lister that drops a test file fails check 53 even with a list recorded from it", (t) => {
  const repo = fakeRepo(t, {
    "scripts/reads.test.js": 'require("node:test")("reads", () => {});\n',
    "scripts/tools/dropped.test.js": 'require("node:test")("dropped", () => {});\n',
    "scripts/verify/script-test-gate-only.txt": "# fixture\n",
  });
  assert.equal(repo.run(["--record"]).status, 0);
  repo.git("init", "-q");
  repo.git("add", "-A");
  repo.git("-c", "user.name=t", "-c", "user.email=t@example.com", "commit", "-qm", "base");
  const lister = repo.read("scripts/verify/script-test-deps.js");
  const broken = lister.replace("found.push(child);", 'if (!child.includes("dropped")) found.push(child);');
  assert.notEqual(broken, lister, "the probe did not change listTests");
  repo.write("scripts/verify/script-test-deps.js", broken);
  assert.equal(repo.run(["--record"]).status, 0);
  repo.git("add", "-A");
  const env = { ...process.env, PARENTODO_CHECK_ROOT: repo.dir };
  delete env.NODE_TEST_CONTEXT;
  const result = spawnSync("bash", [path.join(repo.dir, "scripts/verify/checks.d/53-script-tests.sh"), "--staged"], { cwd: repo.dir, encoding: "utf8", env });
  assert.equal(result.status, 1, result.stderr);
  assert.match(result.stderr, /SCRIPT_TESTS:LIST_MISMATCH: .*scripts\/tools\/dropped\.test\.js/);
});

// Pre-review attack 3, F1: in a UTF-8 locale sort -u counted two Hangul names as one, so a dropped one passed.
test("a staged lister that drops one of two Hangul-named test files fails check 53 in a UTF-8 locale", (t) => {
  const repo = fakeRepo(t, {
    "scripts/ko-할일.test.js": 'require("node:test")("할일", () => {});\n',
    "scripts/ko-가족.test.js": 'require("node:test")("가족", () => {});\n',
    "scripts/verify/script-test-gate-only.txt": "# fixture\n",
  });
  assert.equal(repo.run(["--record"]).status, 0);
  repo.git("init", "-q");
  repo.git("add", "-A");
  repo.git("-c", "user.name=t", "-c", "user.email=t@example.com", "commit", "-qm", "base");
  const lister = repo.read("scripts/verify/script-test-deps.js");
  repo.write("scripts/verify/script-test-deps.js", lister.replace("found.push(child);", 'if (!child.includes("가족")) found.push(child);'));
  assert.equal(repo.run(["--record"]).status, 0);
  repo.git("add", "-A");
  const env = { ...process.env, PARENTODO_CHECK_ROOT: repo.dir, LANG: "en_US.UTF-8", LC_ALL: "en_US.UTF-8" };
  delete env.NODE_TEST_CONTEXT;
  const result = spawnSync("bash", [path.join(repo.dir, "scripts/verify/checks.d/53-script-tests.sh"), "--staged"], { cwd: repo.dir, encoding: "utf8", env });
  assert.equal(result.status, 1, result.stderr);
  assert.match(result.stderr, /SCRIPT_TESTS:LIST_MISMATCH: .*가족/);
});

// Review r1 of the delta, B1: a lister that drops a name no test has yet passes its harness commit; a later new test of
// that name was never listed and never ran (0 of 1 run, exit 0).
test("a lister that drops a name no test has yet fails check 53 when a later commit stages a test of that name", (t) => {
  const repo = fakeRepo(t, {
    "scripts/reads.test.js": 'require("node:test")("reads", () => {});\n',
    "scripts/verify/script-test-gate-only.txt": "# fixture\n",
  });
  assert.equal(repo.run(["--record"]).status, 0);
  repo.git("init", "-q");
  repo.git("add", "-A");
  const commit = (message) => repo.git("-c", "user.name=t", "-c", "user.email=t@example.com", "commit", "-qm", message);
  commit("base");
  const lister = repo.read("scripts/verify/script-test-deps.js");
  const broken = lister.replace("found.push(child);", 'if (!child.includes("/new-")) found.push(child);');
  assert.notEqual(broken, lister, "the probe did not change listTests");
  repo.write("scripts/verify/script-test-deps.js", broken);
  assert.equal(repo.run(["--record"]).status, 0);
  repo.git("add", "-A");
  const env = { ...process.env, PARENTODO_CHECK_ROOT: repo.dir };
  delete env.NODE_TEST_CONTEXT;
  const check = () => spawnSync("bash", [path.join(repo.dir, "scripts/verify/checks.d/53-script-tests.sh"), "--staged"], { cwd: repo.dir, encoding: "utf8", env });
  const harness = check();
  assert.equal(harness.status, 0, "the harness commit is right on its own tree: " + harness.stderr);
  commit("lister");
  repo.write("scripts/tools/new-broken.test.js", 'require("node:test")("new", () => { throw new Error("red"); });\n');
  repo.git("add", "scripts/tools/new-broken.test.js");
  const later = check();
  assert.equal(later.status, 1, later.stderr);
  assert.match(later.stderr, /SCRIPT_TESTS:LIST_MISMATCH: .*scripts\/tools\/new-broken\.test\.js/);
});

// A harness run whose find step lists no test file would run a bare node --test, which passes on nothing.
test("a staged harness file in a tree with no script test fails check 53, never a pass on zero files", (t) => {
  const repo = fakeRepo(t, { "scripts/data.txt": "x\n", "scripts/verify/script-test-gate-only.txt": "# fixture\n" });
  assert.equal(repo.run(["--record"]).status, 0);
  repo.git("init", "-q");
  repo.git("add", "-A");
  repo.git("-c", "user.name=t", "-c", "user.email=t@example.com", "commit", "-qm", "base");
  repo.write("scripts/verify/lib/changed-paths.js", repo.read("scripts/verify/lib/changed-paths.js") + "\n");
  repo.git("add", "scripts/verify/lib/changed-paths.js");
  const env = { ...process.env, PARENTODO_CHECK_ROOT: repo.dir };
  delete env.NODE_TEST_CONTEXT;
  const result = spawnSync("bash", [path.join(repo.dir, "scripts/verify/checks.d/53-script-tests.sh"), "--staged"], { cwd: repo.dir, encoding: "utf8", env });
  assert.equal(result.status, 1, result.stderr);
  assert.match(result.stderr, /SCRIPT_TESTS:NO_TESTS_FOUND/);
});

function tree(t, files) {
  const dir = fs.realpathSync(fs.mkdtempSync(path.join(os.tmpdir(), "parentodo-script-deps-")));
  t.after(() => fs.rmSync(dir, { recursive: true, force: true }));
  for (const [file, content] of Object.entries(files)) {
    fs.mkdirSync(path.dirname(path.join(dir, file)), { recursive: true });
    fs.writeFileSync(path.join(dir, file), content);
  }
  return dir;
}

function fakeRepo(t, files) {
  const dir = tree(t, Object.fromEntries(COPIES.map((file) => [file, fs.readFileSync(path.join(ROOT, file))])));
  fs.chmodSync(path.join(dir, "scripts/verify/checks.d/53-script-tests.sh"), 0o755);
  const write = (file, content) => {
    fs.mkdirSync(path.dirname(path.join(dir, file)), { recursive: true });
    fs.writeFileSync(path.join(dir, file), content);
  };
  for (const [file, content] of Object.entries(files)) write(file, content);
  const env = { ...process.env };
  delete env.NODE_TEST_CONTEXT;
  const run = (args, input = "") => spawnSync(process.execPath, [path.join(dir, "scripts/verify/script-test-deps.js"), ...args], { cwd: dir, encoding: "utf8", input, env });
  const git = (...args) => execFileSync("git", args, { cwd: dir, encoding: "utf8" });
  return { dir, run, write, git, read: (file) => fs.readFileSync(path.join(dir, file), "utf8") };
}
