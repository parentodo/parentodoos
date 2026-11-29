// functions-test-deps.js picks the Cloud Functions unit tests a change can affect, from a list recorded by running the
// tests under functions-test-trace.js. These tests hold the two promises of that scheme: a change selects every test
// that reads it, and nothing fails toward "no test".
const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const test = require("node:test");
const deps = require("./functions-test-deps");

const ROOT = path.resolve(__dirname, "../..");
const REAL = fs.readFileSync(path.join(ROOT, deps.MANIFEST), "utf8");
const TESTS = deps.unitTests();
const T = (name) => "functions/test/" + name;
const picked = (...changed) => deps.select(changed, REAL, TESTS, REAL);
// The tests below name fixture paths as the recorded list has them and read none of those files, so the fixtures are
// no input of this file (preflight-doctor.test.js asks that for every path a script test reads from the checkout).
const FIXTURES = ["parentodo-ios", "ParentodoTests", "Fixtures"].join("/") + "/";
// The one line a commit prints for the graph replays it leaves to the merge gate, before their names.
const SKIP = "FUNCTIONS: graph replays left to the merge gate, which runs every test (node scripts/verify/functions-test-deps.js --check): ";

// --- the recorded list of this repo ---

test("a changed functions/src module selects the tests that load it, the formal replays among them, and no other", () => {
  const plan = picked("functions/src/lifecycle-dates.js");
  assert.equal(plan.kind, "some");
  for (const name of ["lifecycle.test.js", "shift-parity-vectors.test.js", "formal-trace-replay.test.js", "check-functions.test.js"]) {
    assert.ok(plan.tests.includes(T(name)), name + " loads lifecycle-dates.js and was not selected: " + plan.reason);
  }
  // The graph replays load it too; they are left to the merge gate, and the plan says so.
  assert.deepEqual(plan.deferred, [T("formal-anchor-graph-replay.test.js"), T("formal-state-graph-replay.test.js"), T("formal-sync-graph-replay.test.js")]);
  assert.ok(!plan.tests.some(deps.isGraphReplay), plan.reason);
  for (const name of ["telemetry.test.js", "callable-logging.test.js"]) assert.ok(!plan.tests.includes(T(name)), name + " does not load it");
  assert.match(plan.reason, /^FUNCTIONS: \d+ of \d+ test files selected \(.* reads functions\/src\/lifecycle-dates\.js.*\), \d+ skipped: they read no changed file, 3 graph replays left to the merge gate$/);
  assert.ok(!plan.reason.includes("\n"), "one line");
});

test("a changed replay input selects its replay: the state graph, a trace, an anchor graph, the parity vectors and their generator", () => {
  const fixtures = FIXTURES;
  // The graph replays read theirs, and they are left to the merge gate: the commit runs none and prints the skip.
  const state = picked(fixtures + "FormalStateGraph/graph.json");
  assert.deepEqual([state.kind, state.tests, state.deferred], ["none", [], [T("formal-state-graph-replay.test.js")]]);
  assert.equal(state.skip, SKIP + "formal-state-graph-replay.test.js");
  // The replay lists these two folders, so any trace in them, a new one too, selects it.
  for (const dir of ["seed", "tlc"]) assert.deepEqual(picked(fixtures + "FormalTraces/" + dir + "/any-trace.json").tests, [T("formal-trace-replay.test.js")]);
  // The Swift replay alone reads this one; no functions test does.
  assert.equal(picked(fixtures + "FormalTraces/known-failures.json").kind, "none");
  assert.deepEqual(picked(fixtures + "FormalAnchorGraph/shift/graph.json").deferred, [T("formal-anchor-graph-replay.test.js")]);
  assert.deepEqual(picked(fixtures + "ShiftParity/vectors.json").tests, [T("shift-parity-vectors.test.js")]);
  assert.ok(picked("scripts/tools/generate-shift-parity-vectors.js").tests.includes(T("shift-parity-vectors.test.js")));
  // The trace replay reads the text of functions/index.js; no require names it.
  assert.ok(picked("functions/index.js").tests.includes(T("formal-trace-replay.test.js")));
});

test("a change that no functions test reads selects none, and says so in one line", () => {
  const plan = picked("docs/INDEX.md", "parentodo-ios/project.yml", "scripts/verify/run-checks.sh");
  assert.deepEqual([plan.kind, plan.tests, plan.deferred, plan.skip], ["none", [], [], null]);
  assert.equal(plan.reason, "FUNCTIONS: no functions test reads a changed file (3 changed), 0 of " + TESTS.length + " run");
});

test("a changed or new test file is selected itself; a deleted one is never passed on", () => {
  assert.deepEqual(picked(T("telemetry.test.js")).tests, [T("check-functions.test.js"), T("telemetry.test.js")]);
  const added = deps.select([T("brand-new.test.js")], REAL, [...TESTS, T("brand-new.test.js")]);
  assert.ok(added.tests.includes(T("brand-new.test.js")));
  const unlisted = deps.select(["docs/a.md"], REAL, [...TESTS, T("brand-new.test.js")]);
  assert.deepEqual(unlisted.tests, [T("brand-new.test.js")], "a test with no entry always runs");
  assert.match(unlisted.reason, /brand-new\.test\.js has no entry in functions-test-deps\.txt/);
  const gone = deps.select([T("telemetry.test.js")], REAL, TESTS.filter((one) => one !== T("telemetry.test.js")));
  assert.ok(!gone.tests.includes(T("telemetry.test.js")));
});

// Node reads the nearest package.json ("type", "exports", "imports") and walks node_modules itself, where the tracer
// cannot see it. Review of 890989d9: a staged functions/src/package.json {"type":"module"} selected 1 of 25 tests and
// committed green while 5 failed.
test("a file that changes how node finds or reads a module selects the full set: a package.json, .npmrc, node version or node_modules path", () => {
  for (const file of ["functions/src/package.json", "functions/test/package.json", "functions/test/fixtures/any/package.json", "functions/.npmrc", ".npmrc", "functions/.nvmrc", ".node-version", "functions/src/node_modules/firebase-admin/index.js", "node_modules/x/index.js"]) {
    const plan = picked("docs/a.md", file);
    assert.deepEqual([plan.kind, plan.tests], ["full", TESTS], file);
    assert.equal(plan.reason, "FUNCTIONS: full set (" + TESTS.length + "): " + file + " changed, and it can change how node finds or reads every module");
  }
});

// On a case-insensitive disk (macOS) require("./lifecycle-dates") finds a new LIFECYCLE-DATES first: review r2, finding 2.
test("a changed path selects as every case variant of it would", () => {
  assert.deepEqual(picked("functions/src/LIFECYCLE-DATES").tests, picked("functions/src/lifecycle-dates").tests);
  assert.ok(picked("functions/src/LIFECYCLE-DATES").tests.length > 20);
  assert.equal(picked("functions/src/Package.json").kind, "full");
  assert.equal(picked("Functions/Package-Lock.json").kind, "full");
});

test("a change to the test harness selects the full set", () => {
  for (const file of ["functions/package.json", "functions/package-lock.json", "scripts/verify/functions-test-trace.js", "scripts/verify/functions-test-deps.js", "scripts/verify/checks.d/50-functions-tests.sh", "scripts/build/lib/functions-deps.sh"]) {
    assert.ok(deps.HARNESS.includes(file), file);
  }
  for (const file of [...deps.HARNESS, "functions/tools/unit-tests.js", "functions/tools/check-functions.js"]) {
    const plan = picked("docs/a.md", file);
    assert.deepEqual([plan.kind, plan.tests], ["full", TESTS], file);
    assert.equal(plan.reason, "FUNCTIONS: full set (" + TESTS.length + "): " + file + " changed, and it can change what every test does");
  }
});

test("a change to the list selects the tests whose entries changed", () => {
  const telemetry = T("telemetry.test.js");
  const dropped = REAL.split("\n").filter((line) => !(line.startsWith(telemetry + "\t") && line !== telemetry + "\t" + telemetry)).join("\n");
  const plan = deps.select(["docs/a.md", deps.MANIFEST], dropped, TESTS, REAL);
  assert.deepEqual([plan.kind, plan.tests], ["some", [telemetry]], plan.reason);
  assert.equal(picked(deps.MANIFEST).kind, "none", "the list compared with itself changed no entry");
});

// --- graph replays: the merge gate runs them, a commit or a push prints that it left them ---

test("a graph replay is a unit test whose name ends in -graph-replay.test.js, and the trace replay is not one", () => {
  assert.deepEqual(TESTS.filter(deps.isGraphReplay), ["formal-anchor-graph-replay", "formal-state-graph-replay", "formal-sync-graph-replay"].map((name) => T(name + ".test.js")));
  assert.ok(!deps.isGraphReplay(T("formal-trace-replay.test.js")));
  assert.ok(picked("functions/index.js").tests.includes(T("formal-trace-replay.test.js")), "the trace replay stays selectable");
});

test("a changed functions/src module runs its readers and leaves the graph replays that read it to the merge gate, in one printed line", () => {
  const plan = picked("functions/src/custom-todos.js");
  assert.equal(plan.kind, "some");
  assert.deepEqual(plan.tests, ["anchor-discovery", "callable-wiring", "check-functions", "client-civil-today", "commit-chain-shift-errors", "custom-todos", "lifecycle", "shift-time-zone", "sync-defect-pins"].map((name) => T(name + ".test.js")), plan.reason);
  assert.deepEqual(plan.deferred, [T("formal-anchor-graph-replay.test.js"), T("formal-sync-graph-replay.test.js")]);
  assert.equal(plan.skip, "FUNCTIONS: graph replays left to the merge gate, which runs every test (node scripts/verify/functions-test-deps.js --check): formal-anchor-graph-replay.test.js, formal-sync-graph-replay.test.js");
  assert.equal(plan.reason, "FUNCTIONS: 9 of " + TESTS.length + " test files selected (anchor-discovery.test.js reads functions/src/custom-todos.js; callable-wiring.test.js reads functions/src/custom-todos.js; check-functions.test.js reads functions/src/custom-todos.js; and 6 more), " + (TESTS.length - 11) + " skipped: they read no changed file, 2 graph replays left to the merge gate");
});

test("a change only graph replays read runs none and prints the skip line", () => {
  const plan = picked(FIXTURES + "FormalStateGraph/graph.json", "docs/a.md");
  assert.deepEqual([plan.kind, plan.tests], ["none", []]);
  assert.equal(plan.reason, "FUNCTIONS: only graph replays read a changed file (2 changed), 0 of " + TESTS.length + " run");
  assert.equal(plan.skip, SKIP + "formal-state-graph-replay.test.js");
});

test("a changed graph replay test file is left to the merge gate too, and printed", () => {
  // check-functions.test.js lists functions/test/, so it reads every test file and runs.
  const plan = picked(T("formal-sync-graph-replay.test.js"));
  assert.deepEqual([plan.kind, plan.tests, plan.deferred], ["some", [T("check-functions.test.js")], [T("formal-sync-graph-replay.test.js")]]);
  assert.equal(plan.skip, SKIP + "formal-sync-graph-replay.test.js");
  const both = picked(T("formal-sync-graph-replay.test.js"), T("telemetry.test.js"));
  assert.deepEqual([both.kind, both.tests, both.deferred], ["some", [T("check-functions.test.js"), T("telemetry.test.js")], [T("formal-sync-graph-replay.test.js")]]);
});

test("the full set still runs the graph replays: a harness change, a resolution change, an unreadable list at HEAD, a selector error", (t) => {
  for (const plan of [picked("functions/src/custom-todos.js", "scripts/verify/functions-test-trace.js"), picked("functions/.npmrc"), deps.select([deps.MANIFEST], REAL, TESTS, null)]) {
    assert.deepEqual([plan.kind, plan.tests], ["full", TESTS], plan.reason);
    assert.ok(plan.tests.filter(deps.isGraphReplay).length === 3 && !plan.skip && !(plan.deferred || []).length, plan.reason);
  }
  const broken = fakeRepo(t, { "functions/test/x-graph-replay.test.js": "", [deps.MANIFEST]: "<<<<<<< HEAD\n" });
  const error = deps.selectOrFull(["docs/a.md"], broken.dir);
  assert.deepEqual([error.kind, error.tests, error.skip || null], ["full", [T("x-graph-replay.test.js")], null]);
});

test("the command line prints the skip line after the reason, answers none when only graph replays are selected, and --check still runs them", (t) => {
  const [replay, plain] = [T("x-graph-replay.test.js"), T("plain.test.js")];
  const repo = fakeRepo(t, {
    [replay]: 'require("node:test")("the replay ran", () => { require("../src/graph.js"); throw new Error("replay boom"); });\n',
    [plain]: 'require("node:test")("plain", () => { require("../src/plain.js"); });\n',
    "functions/src/graph.js": "",
    "functions/src/plain.js": "",
    [deps.MANIFEST]: [replay + "\t" + replay, replay + "\tfunctions/src/graph.js", plain + "\t" + plain, plain + "\tfunctions/src/plain.js", ""].join("\n"),
  });
  const only = repo.run(["--select"], "functions/src/graph.js\0");
  assert.equal(only.status, 0, only.stderr);
  assert.equal(only.stdout, "none\n");
  assert.equal(only.stderr, "FUNCTIONS: only graph replays read a changed file (1 changed), 0 of 2 run\n" + SKIP + "x-graph-replay.test.js\n");
  const some = repo.run(["--select"], "functions/src/graph.js\0functions/src/plain.js\0");
  assert.equal(some.stdout, "some\n" + plain + "\n");
  assert.equal(some.stderr, "FUNCTIONS: 1 of 2 test files selected (plain.test.js reads functions/src/plain.js), 0 skipped: they read no changed file, 1 graph replay left to the merge gate\n" + SKIP + "x-graph-replay.test.js\n");
  assert.equal(repo.run(["--select"], "functions/src/plain.js\0").stderr, "FUNCTIONS: 1 of 2 test files selected (plain.test.js reads functions/src/plain.js), 1 skipped: they read no changed file\n", "no skip line without a graph replay");
  const check = repo.run(["--check"]);
  assert.equal(check.status, 1, check.stdout + check.stderr);
  assert.match(check.stdout, /^(not ok \d+ - the replay ran|✖ the replay ran)/m);
});

// --- a change to the list ---

const [A, B, C, GONE] = [T("a.test.js"), T("b.test.js"), T("c.test.js"), T("gone.test.js")];
const listOf = (...lines) => "# header\n" + lines.join("\n") + "\n";
const BASE = listOf(A + "\t" + A, A + "\tfunctions/src/a.js", B + "\t" + B, B + "\tfunctions/src/b.js", C + "\t" + C, C + "\tfunctions/src/x.js");
const onList = (staged, changed = [deps.MANIFEST], base = BASE) => deps.select(changed, staged, [A, B, C], base);

test("a list change that adds a line to one entry selects that test and no other", () => {
  const plan = onList(BASE + A + "\tfunctions/src/new.js\n");
  assert.deepEqual([plan.kind, plan.tests], ["some", [A]]);
  assert.equal(plan.reason, "FUNCTIONS: 1 of 3 test files selected (a.test.js its entry in functions-test-deps.txt changed), 2 skipped: they read no changed file");
});

// A test whose entry changed runs under the tracer, so a dropped line that it still reads fails DEPS_STALE.
test("a line removed from an entry selects that test", () => {
  const plan = onList(BASE.split("\n").filter((line) => line !== B + "\tfunctions/src/b.js").join("\n"));
  assert.deepEqual([plan.kind, plan.tests], ["some", [B]]);
});

test("a new entry and a removed entry select their tests when they are on disk, and an entry of a test not on disk selects none", () => {
  const withoutC = BASE.split("\n").filter((line) => !line.startsWith(C + "\t")).join("\n");
  assert.deepEqual(deps.select([deps.MANIFEST], BASE, [A, B, C], withoutC).tests, [C], "a new entry");
  assert.deepEqual(onList(withoutC).tests, [C], "a removed entry");
  assert.equal(onList(BASE + GONE + "\t" + GONE + "\n").kind, "none", "an entry added for a test not on disk");
  assert.equal(deps.select([deps.MANIFEST], BASE, [A, B, C], BASE + GONE + "\t" + GONE + "\n").kind, "none", "an entry removed for a test not on disk");
});

test("a list change of comments or line order alone selects none", () => {
  assert.equal(onList(BASE.replace("# header", "# another header\n# and more")).kind, "none");
  assert.equal(onList(listOf(...BASE.split("\n").filter((line) => line && !line.startsWith("#")).reverse())).kind, "none");
});

test("the list changed with a source file selects the union of both", () => {
  const plan = onList(BASE + A + "\tfunctions/src/new.js\n", [deps.MANIFEST, "functions/src/x.js"]);
  assert.deepEqual([plan.kind, plan.tests], ["some", [A, C]]);
  assert.equal(onList(BASE + C + "\tfunctions/src/b.js\n", [deps.MANIFEST, "functions/src/b.js"]).tests.join(), [B, C].join(), "the staged list decides who reads a changed file");
  assert.deepEqual(onList(BASE, ["Scripts/Verify/Functions-Test-Deps.TXT"], BASE + A + "\tfunctions/src/new.js\n").tests, [A], "compared without case");
});

test("a list change to a graph replay's entry alone runs none and leaves the replay to the merge gate", () => {
  const replay = T("x-graph-replay.test.js");
  const base = BASE + replay + "\t" + replay + "\n";
  const plan = deps.select([deps.MANIFEST], base + replay + "\tfunctions/src/new.js\n", [A, B, C, replay], base);
  assert.deepEqual([plan.kind, plan.tests, plan.deferred], ["none", [], [replay]], plan.reason);
  assert.equal(plan.skip, SKIP + "x-graph-replay.test.js");
});

test("a list change with no readable list at HEAD selects the full set", () => {
  const unknown = onList(BASE, [deps.MANIFEST], null);
  assert.deepEqual([unknown.kind, unknown.tests], ["full", [A, B, C]]);
  assert.match(unknown.reason, /^FUNCTIONS: full set \(3\): scripts\/verify\/functions-test-deps\.txt changed, and HEAD's list could not be read/);
  assert.equal(onList(BASE, ["docs/a.md"], null).kind, "none", "without a list change the list at HEAD is not needed");
  assert.throws(() => onList(BASE, [deps.MANIFEST], "<<<<<<< HEAD\n"), /functions-test-deps\.txt:1 is not a 'test<TAB>path' line/);
});

test("selectOrFull compares the list with the one at HEAD of the repo, and gives the full set when git cannot show it", (t) => {
  const files = { [A]: "", [B]: "", [C]: "" };
  const staged = BASE + A + "\tfunctions/src/new.js\n";
  const full = (repo, why) => {
    const plan = deps.selectOrFull([deps.MANIFEST], repo.dir);
    assert.deepEqual([plan.kind, plan.tests], ["full", [A, B, C]], why + ": " + plan.reason);
  };

  const committed = fakeRepo(t, { ...files, [deps.MANIFEST]: BASE });
  committed.git("init", "-q");
  committed.git("add", "-A");
  committed.git("commit", "-qm", "base");
  committed.write(deps.MANIFEST, staged);
  const plan = deps.selectOrFull([deps.MANIFEST], committed.dir);
  assert.deepEqual([plan.kind, plan.tests], ["some", [A]], plan.reason);

  committed.write(deps.MANIFEST, "<<<<<<< HEAD\n");
  committed.git("commit", "-qam", "a half-merged list");
  committed.write(deps.MANIFEST, staged);
  full(committed, "a list at HEAD that does not parse");

  full(fakeRepo(t, { ...files, [deps.MANIFEST]: staged }), "no git repo");
  const unborn = fakeRepo(t, { ...files, [deps.MANIFEST]: staged });
  unborn.git("init", "-q");
  full(unborn, "no HEAD");
  const absent = fakeRepo(t, files);
  absent.git("init", "-q");
  absent.git("add", "-A");
  absent.git("commit", "-qm", "no list");
  absent.write(deps.MANIFEST, staged);
  full(absent, "no list at HEAD");
});

test("the recorded list names every unit test of today and no test that is gone, in the form --record writes", () => {
  const entries = deps.parseManifest(REAL);
  assert.deepEqual([...entries.keys()].sort(), [...TESTS].sort(), "Fix: node scripts/verify/functions-test-deps.js --record && git add " + deps.MANIFEST);
  for (const one of TESTS) assert.ok(entries.get(one).has(one), one + " has no line for itself");
  assert.equal(deps.formatManifest(entries), REAL, "the file is not what --record writes (sorted, one line per pair)");
  assert.deepEqual([...entries].filter(([, paths]) => paths.has("*")).map(([one]) => one), [], "no test of today starts a command the tracer cannot follow");
});

// diff-risk.js sends a docs or design change to a gate that does not run check 50, so a path that defers a graph replay
// has to select a gate that holds every full-gate row: the full local-build row runs check 50 --all, and with it the replay.
test("every path a graph replay reads is a full-tier change, so the merge gate that runs the replay sees it", () => {
  const { tierOf, GATES } = require("./diff-risk");
  const outside = [];
  for (const [one, paths] of deps.parseManifest(REAL)) {
    if (!deps.isGraphReplay(one)) continue;
    for (const entry of paths) {
      const probe = entry === "*" ? "docs/any.md" : entry.endsWith("/") ? entry + "any.json" : entry;
      const { tier } = tierOf(probe);
      if (!GATES.full.every((row) => GATES[tier].includes(row))) outside.push(one + " reads " + entry + " (" + tier + ")");
    }
  }
  assert.deepEqual(outside, [], "a change to these paths would leave a graph replay to a gate that does not run it");
});

// --- no silent green ---

test("a selector error gives the full set, never none: a missing list, a half-merged list, a broken line, a thrown error", (t) => {
  const repo = fakeRepo(t, { "functions/test/a.test.js": "", "functions/test/b.test.js": "" });
  const both = [T("a.test.js"), T("b.test.js")];
  const missing = deps.selectOrFull(["docs/a.md"], repo.dir);
  assert.deepEqual([missing.kind, missing.tests], ["full", both]);
  assert.match(missing.reason, /^FUNCTIONS: full set \(2\): selector error: ENOENT/);
  for (const text of ["<<<<<<< HEAD\n" + T("a.test.js") + "\tx\n", T("a.test.js") + " functions/src/a.js\n", T("a.test.js") + "\t\n", "a\tb\tc\n"]) {
    fs.writeFileSync(path.join(repo.dir, deps.MANIFEST), text);
    const plan = deps.selectOrFull(["docs/a.md"], repo.dir);
    assert.deepEqual([plan.kind, plan.tests], ["full", both], JSON.stringify(text));
    assert.match(plan.reason, /selector error: scripts\/verify\/functions-test-deps\.txt:\d+ is not a 'test<TAB>path' line/);
  }
  fs.rmSync(path.join(repo.dir, "functions/test"), { recursive: true });
  assert.equal(deps.selectOrFull(["docs/a.md"], repo.dir).kind, "full");
  const cli = repo.run(["--select"], "docs/a.md\0");
  assert.equal(cli.stdout, "full\n");
  assert.match(cli.stderr, /^FUNCTIONS: full set \(every test\): selector error: /);
});

test("the command line answers none, some and full, with the reason on stderr", (t) => {
  const repo = fakeRepo(t, {
    "functions/test/a.test.js": "",
    "functions/test/b.test.js": "",
    [deps.MANIFEST]: [T("a.test.js") + "\t" + T("a.test.js"), T("a.test.js") + "\tfunctions/src/a.js", T("b.test.js") + "\t" + T("b.test.js"), T("b.test.js") + "\tdata/list/", ""].join("\n"),
  });
  assert.equal(repo.run(["--select"], "docs/a.md\0").stdout, "none\n");
  assert.equal(repo.run(["--select"], "").stdout, "none\n");
  const some = repo.run(["--select"], "docs/a.md\0functions/src/a.js\0");
  assert.equal(some.stdout, "some\n" + T("a.test.js") + "\n");
  assert.equal(some.stderr, "FUNCTIONS: 1 of 2 test files selected (a.test.js reads functions/src/a.js), 1 skipped: they read no changed file\n");
  assert.equal(repo.run(["--select"], "data/list/deep/new.json\0").stdout, "some\n" + T("b.test.js") + "\n");
  assert.equal(repo.run(["--select"], "functions/package-lock.json\0").stdout, "full\n");
});

// --- the tracer, on a small repo ---

const TRACED_TEST = [
  'const test = require("node:test"); const fs = require("node:fs"); const path = require("node:path");',
  'const { spawnSync } = require("node:child_process"); const { Worker } = require("node:worker_threads");',
  'const at = (...parts) => path.join(__dirname, "../..", ...parts);',
  'test("reads", async () => {',
  // Loaded, then dropped from require.cache, as formal-replay-harness.js does.
  '  require("../src/a"); delete require.cache[require.resolve("../src/a")];',
  '  fs.readdirSync(at("data/list")); fs.existsSync(at("data/absent/x.json")); fs.existsSync(at("data/nodir"));',
  '  await fs.promises.readFile(at("data/async.txt"));',
  // A child with an env of its own, like the correlation probe of functions/test/telemetry.test.js.
  '  const child = spawnSync(process.execPath, ["-e", "require(process.argv[1])", at("functions/src/child.js")], { env: { PATH: process.env.PATH } });',
  '  if (child.status !== 0) throw new Error(String(child.stderr));',
  '  await new Promise((done, fail) => { const w = new Worker("require(require(\\"node:worker_threads\\").workerData)", { eval: true, workerData: at("functions/src/worker.js") }); w.on("exit", done); w.on("error", fail); });',
  "});",
  "",
].join("\n");
const TRACED_FILES = {
  "functions/test/one.test.js": TRACED_TEST,
  "functions/test/git.test.js": 'require("node:test")("git", () => { require("node:child_process").spawnSync("git", ["--version"]); });\n',
  "functions/src/a.js": 'require("./c");\nmodule.exports = require("./b.json");\n',
  "functions/src/c.js": "",
  "functions/src/b.json": "{}\n",
  "functions/src/child.js": "",
  "functions/src/worker.js": "",
  "data/list/f.txt": "",
  "data/async.txt": "",
};
// "functions/src/a" and "functions/src/c": the resolver tried them before a.js and c.js, so a file added there would win.
const ONE = [T("one.test.js"), "data/absent/x.json", "data/async.txt", "data/list/", "data/nodir", "functions/src/a", "functions/src/a.js", "functions/src/b.json", "functions/src/c", "functions/src/c.js", "functions/src/child.js", "functions/src/worker.js"];

test("--record lists what a test loads or reads: a module dropped from require.cache, JSON, a child with its own env, a worker thread, a listed folder, a probe of a missing path, a name the resolver tried first", (t) => {
  const repo = fakeRepo(t, TRACED_FILES);
  const recorded = repo.run(["--record"]);
  assert.equal(recorded.status, 0, recorded.stdout + recorded.stderr);
  const entries = deps.parseManifest(repo.read(deps.MANIFEST));
  assert.deepEqual([...entries.get(T("one.test.js"))].sort(), [...ONE].sort());
  // git is not node: its reads are unknown, so the test is always selected.
  assert.deepEqual([...entries.get(T("git.test.js"))].sort(), ["*", T("git.test.js")]);
  assert.equal(repo.run(["--select"], "docs/a.md\0").stdout, "some\n" + T("git.test.js") + "\n");
  assert.equal(repo.run(["--select"], "data/nodir/first.json\0").stdout, "some\n" + T("git.test.js") + "\n" + T("one.test.js") + "\n");
  // Review of 890989d9: an extension-less functions/src/telemetry takes the place of telemetry.js for require("./telemetry").
  assert.equal(repo.run(["--select"], "functions/src/c\0").stdout, "some\n" + T("git.test.js") + "\n" + T("one.test.js") + "\n");
  const check = repo.run(["--check"]);
  assert.equal(check.status, 0, check.stdout + check.stderr);
});

test("--check and --run fail when a test reads a path its entry lacks, has no entry, or the list names a test that is gone", (t) => {
  const repo = fakeRepo(t, TRACED_FILES);
  assert.equal(repo.run(["--record"]).status, 0);
  const full = repo.read(deps.MANIFEST);
  const fix = "Fix: node scripts/verify/functions-test-deps.js --record";

  for (const dropped of ONE.slice(1)) {
    repo.write(deps.MANIFEST, full.split("\n").filter((line) => line !== T("one.test.js") + "\t" + dropped).join("\n"));
    const check = repo.run(["--check"]);
    assert.equal(check.status, 1, dropped);
    assert.ok(check.stderr.includes("FUNCTIONS:DEPS_STALE: functions/test/one.test.js reads 1 path(s) that scripts/verify/functions-test-deps.txt does not list for it (" + dropped + ")"), dropped + ": " + check.stderr);
    assert.ok(check.stderr.includes("FUNCTIONS:DEPS_STALE: " + fix + " && git add scripts/verify/functions-test-deps.txt"));
  }
  const run = repo.run(["--run", T("one.test.js")]);
  assert.equal(run.status, 1);
  assert.ok(run.stderr.includes(fix + " functions/test/one.test.js && git add scripts/verify/functions-test-deps.txt"), run.stderr);

  repo.write(deps.MANIFEST, full.split("\n").filter((line) => !line.startsWith(T("git.test.js"))).join("\n"));
  assert.match(repo.run(["--check"]).stderr, /FUNCTIONS:DEPS_STALE: functions\/test\/git\.test\.js reads 2 path\(s\)/);
  repo.write(deps.MANIFEST, full.split("\n").filter((line) => line !== T("git.test.js") + "\t*").join("\n"));
  assert.match(repo.run(["--check"]).stderr, /FUNCTIONS:DEPS_STALE: functions\/test\/git\.test\.js reads 1 path\(s\) .* \(\*\)/);

  repo.write(deps.MANIFEST, full + T("gone.test.js") + "\t" + T("gone.test.js") + "\n");
  const gone = repo.run(["--check"]);
  assert.equal(gone.status, 1);
  assert.match(gone.stderr, /FUNCTIONS:DEPS_STALE: scripts\/verify\/functions-test-deps\.txt names 1 test file\(s\) that no longer exist \(functions\/test\/gone\.test\.js\)/);
  assert.equal(repo.run(["--run", T("one.test.js")]).status, 0, "--run judges only the tests it ran");

  fs.rmSync(path.join(repo.dir, deps.MANIFEST));
  assert.equal(repo.run(["--check"]).status, 1, "no list at all");

  // A line more than the test reads is no finding: two lanes that both record can merge by keeping every line.
  repo.write(deps.MANIFEST, full + T("one.test.js") + "\tfunctions/src/extra.js\n");
  assert.equal(repo.run(["--check"]).status, 0);
});

test("a run whose tracer did not load, or failed, is a failure and writes no list", (t) => {
  const repo = fakeRepo(t, TRACED_FILES);
  assert.equal(repo.run(["--record"]).status, 0);
  const full = repo.read(deps.MANIFEST);
  const tracer = repo.read("scripts/verify/functions-test-trace.js");

  repo.write("scripts/verify/functions-test-trace.js", "");
  const check = repo.run(["--check"]);
  assert.equal(check.status, 1);
  assert.match(check.stderr, /FUNCTIONS:DEPS_UNTRACED: functions\/test\/git\.test\.js ran without the read tracer/);
  assert.match(check.stderr, /FUNCTIONS:DEPS_UNTRACED: functions\/test\/one\.test\.js ran without the read tracer/);
  assert.equal(repo.run(["--run", T("one.test.js")]).status, 1);
  const record = repo.run(["--record"]);
  assert.equal(record.status, 1);
  assert.match(record.stderr, /FUNCTIONS:DEPS_UNTRACED: no trace for .*, so nothing was written/);
  assert.equal(repo.read(deps.MANIFEST), full);

  // A node without Module._extensions: the tracer says so, and the run fails.
  repo.write("scripts/verify/functions-test-trace.js", 'require("node:module")._extensions = null;\n' + tracer);
  const blind = repo.run(["--check"]);
  assert.equal(blind.status, 1);
  assert.match(blind.stderr, /FUNCTIONS:DEPS_TRACER: the read tracer failed \(this node \(v[\d.]+\) has no Module\._extensions to wrap/);
});

test("a failing test fails --run and --check, and its name is shown", (t) => {
  const repo = fakeRepo(t, { "functions/test/bad.test.js": 'require("node:test")("it breaks", () => { throw new Error("boom"); });\n' });
  repo.run(["--record"]);
  for (const args of [["--check"], ["--run", T("bad.test.js")]]) {
    const result = repo.run(args);
    assert.equal(result.status, 1);
    assert.match(result.stdout, /^(not ok 1 - it breaks|✖ it breaks)/m);
    assert.match(result.stderr, /FUNCTIONS:TESTS_FAILED: Cloud Functions unit tests failed/);
  }
});

// The tracer cannot see these, so they must stay out of the functions code and tests (scripts/verify/checks.d/README).
test("functions/ has no dynamic import(), no ES module and no test that replaces an fs function", () => {
  const files = ["index.js", ...["src", "test", "tools"].flatMap((dir) => fs.readdirSync(path.join(ROOT, "functions", dir), { recursive: true }).map((name) => path.join(dir, name)))];
  assert.deepEqual(files.filter((name) => /\.(mjs|cjs)$/.test(name)), []);
  const found = [];
  for (const name of files.filter((one) => one.endsWith(".js") && !one.startsWith(path.join("test", "fixtures")))) {
    fs.readFileSync(path.join(ROOT, "functions", name), "utf8").split("\n").forEach((line, index) => {
      if (/^\s*\/\//.test(line)) return;
      if (/(^|[^.\w])import\s*\(/.test(line) || /\bfs(\.promises)?\.\w+\s*=[^=]/.test(line) || /mock\.(method|fn)\(\s*fs\b/.test(line)) found.push("functions/" + name + ":" + (index + 1));
    });
  }
  assert.deepEqual(found, []);
});

// A small repo with copies of the selector, the tracer and the unit-test glob. files: path -> content.
function fakeRepo(t, files) {
  const dir = fs.realpathSync(fs.mkdtempSync(path.join(os.tmpdir(), "parentodo-functions-deps-")));
  t.after(() => fs.rmSync(dir, { recursive: true, force: true }));
  const write = (file, content) => {
    fs.mkdirSync(path.dirname(path.join(dir, file)), { recursive: true });
    fs.writeFileSync(path.join(dir, file), content);
  };
  for (const file of ["scripts/verify/functions-test-deps.js", "scripts/verify/functions-test-trace.js", "functions/tools/unit-tests.js"]) write(file, fs.readFileSync(path.join(ROOT, file)));
  for (const [file, content] of Object.entries(files)) write(file, content);
  const run = (args, input = "") => spawnSync(process.execPath, [path.join(dir, "scripts/verify/functions-test-deps.js"), ...args], { cwd: dir, encoding: "utf8", input });
  const git = (...args) => {
    const env = { ...process.env, GIT_AUTHOR_NAME: "t", GIT_AUTHOR_EMAIL: "t@localhost", GIT_COMMITTER_NAME: "t", GIT_COMMITTER_EMAIL: "t@localhost", GIT_CONFIG_NOSYSTEM: "1", GIT_CONFIG_GLOBAL: "/dev/null" };
    for (const name of ["GIT_DIR", "GIT_INDEX_FILE", "GIT_WORK_TREE", "GIT_PREFIX"]) delete env[name];
    const result = spawnSync("git", args, { cwd: dir, encoding: "utf8", env });
    assert.equal(result.status, 0, "git " + args.join(" ") + ": " + result.stderr);
  };
  return { dir, run, write, git, read: (file) => fs.readFileSync(path.join(dir, file), "utf8") };
}
