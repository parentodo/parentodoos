// The replay table, cache and simulator spread of local-build.sh (lib/replay-table.sh, replay-cache.sh,
// replay-pass.sh), proven on made-up suites: each fixture is a git checkout with its own table and cache folder.
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const { execFileSync } = require("node:child_process");
const nodeTest = require("node:test");
const { parallelCases } = require("./lib/parallel-cases");
const {
  makeFixture, runLocalBuild, xcodebuildCalls, xcresultPasses, SECOND_SIM, THIRD_SIM, FOURTH_SIM, PRIMARY_SIM,
  stubReplaySlot, slotCalls, callFor, replayTable, writeReplaySuite,
} = require("./local-build.fixture");

const { test, run: runCases } = parallelCases(nodeTest, "local-build.sh replay runs", 4);

const [A, B, C, D] = ["AlphaReplayTests", "BravoReplayTests", "CharlieReplayTests", "DeltaReplayTests"];
const HIT = (name) => new RegExp(`replay cache hit: ${name} \\(digest [0-9a-f]{40,}, commit [0-9a-f]{40}(\\+changes)?, run \\S+, passed \\d{4}-\\d\\d-\\d\\d \\d\\d:\\d\\d:\\d\\d, in \\S+\\)`);
const replayed = (fixture) => xcresultPasses(fixture).filter((pass) => pass.startsWith("replay-")).map((pass) => pass.slice(7)).sort();
const simulatorOf = (fixture, name) => /id=([0-9A-F-]{36})/i.exec(callFor(fixture, "replay-" + name))[1];
const envByBundle = (envLog) => Object.fromEntries(fs.readFileSync(envLog, "utf8").trim().split("\n")
  .map((line) => [line.split(" ")[0], line.split(" ").slice(1).join(" ").trim()]));

// A git checkout with one row and one Swift file per suite. Each build starts with empty xcodebuild and slot logs.
function replayFixture(t, suites, columns = {}) {
  const fixture = makeFixture(t);
  fs.writeFileSync(path.join(fixture.root, "scripts", "build", "replay-suites.txt"), replayTable(suites, columns));
  for (const suite of suites) writeReplaySuite(fixture.root, suite);
  fs.writeFileSync(path.join(fixture.root, ".gitignore"), "/bin/\n/tmp/\n*.log\n/parentodo-ios/build/\n/parentodo-ios/.derivedData/\n/shared-cache/\n");
  execFileSync("git", ["init", "-q"], { cwd: fixture.root });
  // A stamp names the commit its pass ran on, so the checkout has one.
  execFileSync("git", ["add", "-A"], { cwd: fixture.root });
  execFileSync("git", ["-c", "user.name=t", "-c", "user.email=t@example.invalid", "commit", "-q", "--no-verify", "-m", "fixture"], { cwd: fixture.root });
  const argvLog = stubReplaySlot(fixture);
  const cache = path.join(fixture.root, ".git", "parentodo-replay-cache");
  const recorded = () => (fs.existsSync(cache) ? fs.readdirSync(cache) : [])
    .filter((entry) => /^replay-.*\.[0-9a-f]{40}$/.test(entry)).map((entry) => entry.slice(7, -41)).sort();
  const build = async (environment = {}, args = ["--skip-preflight", "--phase", "unit,integration"]) => {
    fs.rmSync(fixture.xcodebuildLog, { force: true });
    fs.rmSync(argvLog, { force: true });
    return runLocalBuild(fixture, { args, environment: { PARENTODO_REPLAY_NO_CACHE: "", BUILD_SLOT_ARGV_LOG: argvLog, ...environment } });
  };
  return { ...fixture, argvLog, cache, recorded, build };
}

test("a replay run with a recorded pass for its inputs is a cache hit: printed, not run, and its stored coverage still joins", async (t) => {
  const fixture = replayFixture(t, [A, B]);
  const first = await fixture.build({ FAKE_COVERAGE_MODE: "split" });
  assert.equal(first.status, 0, first.stdout + first.stderr);
  assert.deepEqual(replayed(fixture), [A, B]);
  assert.deepEqual(fixture.recorded(), [A, B], "the passes are recorded in <git common dir>/parentodo-replay-cache");
  assert.match(first.stdout, /Coverage: 80\.0% /);

  const second = await fixture.build({ FAKE_COVERAGE_MODE: "split" });
  assert.equal(second.status, 0, second.stdout + second.stderr);
  for (const suite of [A, B]) assert.match(second.stdout, HIT(suite));
  assert.deepEqual(xcresultPasses(fixture), ["unit", "integration"]);
  for (const suite of [A, B]) assert.ok(callFor(fixture, "unit").includes(`-skip-testing:ParentodoTests/${suite}`), "the unit pass still skips a cached suite");
  assert.deepEqual(slotCalls(fixture.argvLog), [], "no simulator is leased when no replay runs");
  // The unit pass covers one function (40 of 100 lines); only the stored replay coverage adds the other 40.
  assert.match(second.stdout, /Coverage: 80\.0% /);
});

test("an edit to a file of one row runs that row alone, an edit to the app runs every row, and a file in no row runs none", async (t) => {
  const fixture = replayFixture(t, [A, B]);
  assert.equal((await fixture.build()).status, 0);

  fs.appendFileSync(path.join(fixture.root, "docs", "replay", B + ".json"), "\n");
  const afterSuiteEdit = await fixture.build();
  assert.equal(afterSuiteEdit.status, 0, afterSuiteEdit.stdout + afterSuiteEdit.stderr);
  assert.deepEqual(replayed(fixture), [B]);
  assert.match(afterSuiteEdit.stdout, HIT(A));

  fs.mkdirSync(path.join(fixture.root, "scripts", "tools"), { recursive: true });
  fs.writeFileSync(path.join(fixture.root, "scripts", "tools", "unrelated.js"), "// in no row\n");
  assert.equal((await fixture.build()).status, 0);
  assert.deepEqual(replayed(fixture), []);

  fs.appendFileSync(path.join(fixture.root, "parentodo-ios", "Parentodo", "Sources", "Models", "Shift.swift"), "// edit\n");
  assert.equal((await fixture.build()).status, 0);
  assert.deepEqual(replayed(fixture), [A, B]);

  // Swift links every file of the test module into each replay binary (review B1).
  fs.writeFileSync(path.join(fixture.root, "parentodo-ios", "ParentodoTests", "OtherTests.swift"), "struct OtherTests {}\n");
  assert.equal((await fixture.build()).status, 0);
  assert.deepEqual(replayed(fixture), [A, B], "a new file of the test module");
});

test("a change of Xcode, of the simulator runtime or of a harness script runs every row", async (t) => {
  const fixture = replayFixture(t, [A]);
  assert.equal((await fixture.build()).status, 0);
  for (const [why, environment] of [["Xcode", { XCODE_STUB_VERSION: "26.2" }], ["runtime", { SIM_RUNTIME_STUB: "iOS 26.2" }]]) {
    assert.equal((await fixture.build(environment)).status, 0, why);
    assert.deepEqual(replayed(fixture), [A], why);
  }
  assert.equal((await fixture.build()).status, 0);
  assert.deepEqual(replayed(fixture), [], "the first toolchain's pass is still recorded");
  fs.appendFileSync(path.join(fixture.root, "scripts", "build", "lib", "test-pass.sh"), "# edit\n");
  assert.equal((await fixture.build()).status, 0);
  assert.deepEqual(replayed(fixture), [A], "harness script");
});

test("PARENTODO_REPLAY_NO_CACHE=1 runs every row over its recorded pass", async (t) => {
  const fixture = replayFixture(t, [A, B]);
  assert.equal((await fixture.build()).status, 0);
  const forced = await fixture.build({ PARENTODO_REPLAY_NO_CACHE: "1" });
  assert.equal(forced.status, 0, forced.stdout + forced.stderr);
  assert.deepEqual(replayed(fixture), [A, B]);
  assert.match(forced.stdout, /replay cache not read: PARENTODO_REPLAY_NO_CACHE=1/);
  assert.doesNotMatch(forced.stdout, /replay cache hit/);
});

test("a failed replay suite fails the build and records no pass", async (t) => {
  const fixture = replayFixture(t, [A, B]);
  const failed = await fixture.build({ XCODEBUILD_FAIL_BUNDLE: "replay-" + B });
  assert.equal(failed.status, 1, failed.stdout + failed.stderr);
  assert.match(failed.stdout, new RegExp(`replay-${B} tests FAILED`));
  assert.deepEqual(fixture.recorded(), [A], "only the suite that passed is recorded");

  const fixed = await fixture.build();
  assert.equal(fixed.status, 0, fixed.stdout + fixed.stderr);
  assert.deepEqual(replayed(fixture), [B], "the failed suite runs again; the passed one is a hit");
});

test("a failed replay suite on a leased simulator fails the build, with its log tail, and records no pass", async (t) => {
  const fixture = replayFixture(t, [A]);
  const failed = await fixture.build({ XCODEBUILD_FAIL_BUNDLE: "replay-" + A, PARENTODO_REPLAY_SIMULATOR_IDS: SECOND_SIM, SIM_EXTRA_UDIDS: SECOND_SIM });
  assert.equal(failed.status, 1, failed.stdout + failed.stderr);
  assert.match(failed.stderr, new RegExp(`replay pass on ${SECOND_SIM} FAILED`));
  assert.match(failed.stderr, /stub: this pass fails/);
  assert.deepEqual(fixture.recorded(), []);
  assert.deepEqual(slotCalls(fixture.argvLog).filter((call) => call.startsWith("release")), ["release --slot 7 --keep-derived-data"]);
});

test("a replay suite that executes no test fails the build and records no pass", async (t) => {
  const fixture = replayFixture(t, [A]);
  const empty = await fixture.build({ XCODEBUILD_STUB_EXECUTED: "0", PARENTODO_REPLAY_ONLY: "1" }, ["--skip-preflight", "--phase", "unit"]);
  assert.equal(empty.status, 1, empty.stdout + empty.stderr);
  assert.match(empty.stdout, new RegExp(`replay-${A} tests executed 0 tests`));
  assert.deepEqual(fixture.recorded(), []);
});

test("an input edited while the build runs leaves no recorded pass: the key is taken before the build", async (t) => {
  const fixture = replayFixture(t, [A]);
  const edited = await fixture.build({ BUILD_EDIT_FILE: path.join(fixture.root, "parentodo-ios", "Parentodo", "Sources", "Models", "Shift.swift") });
  assert.equal(edited.status, 0, edited.stdout + edited.stderr);
  assert.match(edited.stdout, new RegExp(`the inputs of ${A} changed during its run; no pass recorded`));
  assert.deepEqual(fixture.recorded(), []);
});

test("an input edited while its suite runs leaves no recorded pass, so the next build runs the suite", async (t) => {
  const fixture = replayFixture(t, [A]);
  const edited = await fixture.build({
    XCODEBUILD_EDIT_BUNDLE: "replay-" + A,
    XCODEBUILD_EDIT_FILE: path.join(fixture.root, "parentodo-ios", "Parentodo", "Sources", "Models", "Shift.swift"),
  });
  assert.equal(edited.status, 0, edited.stdout + edited.stderr);
  assert.match(edited.stdout, new RegExp(`the inputs of ${A} changed during its run; no pass recorded`));
  assert.deepEqual(fixture.recorded(), []);
  assert.equal((await fixture.build()).status, 0);
  assert.deepEqual(replayed(fixture), [A]);
});

test("four runs spread over three leased simulators and the run's own: longest first onto the least-loaded", async (t) => {
  const fixture = replayFixture(t, [A, B, C, D], { [A]: ["seconds=900"], [B]: ["seconds=600"], [C]: ["seconds=350"], [D]: ["seconds=200"] });
  const leased = [SECOND_SIM, THIRD_SIM, FOURTH_SIM];
  const result = await fixture.build({ PARENTODO_REPLAY_SIMULATOR_IDS: [PRIMARY_SIM, ...leased].join(" "), SIM_EXTRA_UDIDS: leased.join(" ") });
  assert.equal(result.status, 0, result.stdout + result.stderr);
  // The run's own simulator starts 300 s behind (unit and integration): A, B and C take the three empty ones, and D
  // goes to the own simulator (300 s) before the least-loaded leased one (350 s).
  assert.deepEqual([A, B, C, D].map((suite) => simulatorOf(fixture, suite)), [SECOND_SIM, THIRD_SIM, FOURTH_SIM, PRIMARY_SIM]);
  const calls = slotCalls(fixture.argvLog);
  assert.deepEqual(calls.filter((call) => !call.startsWith("hold ")).sort(), [
    ...leased.map((udid) => `acquire --simulator ${udid}`),
    ...[7, 8, 9].map((slot) => `release --slot ${slot} --keep-derived-data`),
  ].sort());
  // Each lease is held for the lane that drives its simulator, so a SIGKILL of the build does not free it (review N0).
  assert.deepEqual(calls.filter((call) => call.startsWith("hold ")).map((call) => call.replace(/--pid [1-9][0-9]*$/, "--pid <lane>")).sort(),
    [7, 8, 9].map((slot) => `hold --slot ${slot} --pid <lane>`));
  assert.deepEqual(fixture.recorded(), [A, B, C, D]);
  for (const suite of [A, B, C, D]) {
    const own = fs.readFileSync(fixture.buildLog.replace(/\.log$/, `-replay-${suite}.log`), "utf8");
    assert.equal((own.match(/test-pass:/g) ?? []).length, 1, `the log of ${suite} holds another run's output`);
    assert.match(own, new RegExp(`Parentodo-replay-${suite}\\.xcresult`));
  }

  assert.equal((await fixture.build({ PARENTODO_REPLAY_SIMULATOR_IDS: leased.join(" "), SIM_EXTRA_UDIDS: leased.join(" ") })).status, 0);
  assert.deepEqual(slotCalls(fixture.argvLog), [], "with every pass recorded no simulator is leased");
});

test("the seconds a run took the last time it passed replace the table's estimate", async (t) => {
  const fixture = replayFixture(t, [A, B], { [A]: ["seconds=900"], [B]: ["seconds=100"] });
  fs.mkdirSync(fixture.cache, { recursive: true });
  fs.writeFileSync(path.join(fixture.cache, `replay-${B}.seconds`), "2000\n");
  const result = await fixture.build({ PARENTODO_REPLAY_SIMULATOR_IDS: SECOND_SIM, SIM_EXTRA_UDIDS: SECOND_SIM });
  assert.equal(result.status, 0, result.stdout + result.stderr);
  // By the table A (900 s) would take the leased simulator; B's recorded 2000 s makes B the longest.
  assert.deepEqual([A, B].map((suite) => simulatorOf(fixture, suite)), [PRIMARY_SIM, SECOND_SIM]);
});

test("with fewer simulators free the runs fall back, with a printed line, down to the run's own simulator", async (t) => {
  const columns = { [A]: ["seconds=900"], [B]: ["seconds=600"], [C]: ["seconds=350"] };
  const none = /Replay pass fallback: no second simulator is free, so it runs after the unit pass on 0{8}-/;
  for (const [why, environment, line, simulators, releases] of [
    ["one of two leases refused", { REFUSE_SIMS: THIRD_SIM }, /Replay pass fallback: 1 of 2 more simulators are free; the suites share them and 0{8}-/, [SECOND_SIM, PRIMARY_SIM, PRIMARY_SIM], [7]],
    ["one of two is unknown to simctl", { SIM_EXTRA_UDIDS: SECOND_SIM }, /Simulator 3{8}-\S+ does not have the runtime and device type of 0{8}-\S+; releasing slot 8/, [SECOND_SIM, PRIMARY_SIM, PRIMARY_SIM], [7, 8]],
    ["both are another device type", { SIM_EXTRA_MODEL: "iPhone 12" }, none, [PRIMARY_SIM, PRIMARY_SIM, PRIMARY_SIM], [7, 8]],
    ["sim-guard refused both", { SIM_PREPARE_FAIL_UDID: SECOND_SIM, REFUSE_SIMS: THIRD_SIM }, none, [PRIMARY_SIM, PRIMARY_SIM, PRIMARY_SIM], [7]],
    ["every lease refused", { REFUSE_SIMS: `${SECOND_SIM} ${THIRD_SIM}` }, none, [PRIMARY_SIM, PRIMARY_SIM, PRIMARY_SIM], []],
    ["no other simulator", { PARENTODO_REPLAY_SIMULATOR_IDS: "" }, none, [PRIMARY_SIM, PRIMARY_SIM, PRIMARY_SIM], []],
  ]) {
    const fixture = replayFixture(t, [A, B, C], columns);
    const both = `${SECOND_SIM} ${THIRD_SIM}`;
    const result = await fixture.build({ PARENTODO_REPLAY_SIMULATOR_IDS: both, SIM_EXTRA_UDIDS: both, ...environment });
    assert.equal(result.status, 0, `${why}: ${result.stdout}${result.stderr}`);
    assert.match(result.stdout, line, why);
    assert.deepEqual([A, B, C].map((suite) => simulatorOf(fixture, suite)), simulators, why);
    assert.deepEqual(slotCalls(fixture.argvLog).filter((call) => call.startsWith("release")).sort(),
      releases.map((slot) => `release --slot ${slot} --keep-derived-data`), why);
  }
});

test("a row's env reaches its own run alone, is part of its key, and a row may run a type under another id", async (t) => {
  const fixture = replayFixture(t, [A, B], { [A]: ["tier=sample", "env=TEST_RUNNER_FORMAL_SYNC_GRAPH_REPLAY=sample"] });
  const table = path.join(fixture.root, "scripts", "build", "replay-suites.txt");
  fs.appendFileSync(table, replayTable([A], { [A]: ["suite=" + A, "env=TEST_RUNNER_PARENTODO_ANCHOR_REPLAY=rest"] }).replace(A, "alpha-rest"));
  const envLog = path.join(fixture.root, "xcodebuild-env.log");
  const first = await fixture.build({ XCODEBUILD_ENV_LOG: envLog });
  assert.equal(first.status, 0, first.stdout + first.stderr);
  // Only the unit pass gets the reconciler graph shard choice; its rotation is the first hex digit of the fixture's HEAD.
  const rotation = parseInt(execFileSync("git", ["rev-parse", "HEAD"], { cwd: fixture.root, encoding: "utf8" })[0], 16);
  assert.deepEqual(envByBundle(envLog), {
    "Parentodo-unit.xcresult": `TEST_RUNNER_FSCHED_GRAPH_ROTATION=${rotation} TEST_RUNNER_FSCHED_GRAPH_SHARDS=`,
    "Parentodo-integration.xcresult": "",
    [`Parentodo-replay-${A}.xcresult`]: "TEST_RUNNER_FORMAL_SYNC_GRAPH_REPLAY=sample",
    [`Parentodo-replay-${B}.xcresult`]: "",
    "Parentodo-replay-alpha-rest.xcresult": "TEST_RUNNER_PARENTODO_ANCHOR_REPLAY=rest",
  });
  assert.ok(callFor(fixture, "replay-alpha-rest").includes(`-only-testing:ParentodoTests/${A}`));
  assert.equal((callFor(fixture, "unit").match(new RegExp(`-skip-testing:ParentodoTests/${A}`, "g")) ?? []).length, 1, "one skip flag per type");

  fs.writeFileSync(table, fs.readFileSync(table, "utf8").replace("GRAPH_REPLAY=sample", "GRAPH_REPLAY=full"));
  assert.equal((await fixture.build()).status, 0);
  assert.deepEqual(replayed(fixture), [A], "only the row whose env changed runs again");

  const ambient = await fixture.build({ TEST_RUNNER_EXTRA: "1" });
  assert.equal(ambient.status, 0, ambient.stdout + ambient.stderr);
  assert.deepEqual(replayed(fixture), [A, B, "alpha-rest"], "a TEST_RUNNER_ variable of the caller reaches every test process, so it is in every key");

  fs.writeFileSync(table, replayTable([A], { [A]: ["unit=keep"] }));
  assert.equal((await fixture.build()).status, 0);
  assert.doesNotMatch(callFor(fixture, "unit"), new RegExp(`-skip-testing:ParentodoTests/${A}`), "unit=keep leaves the type in the unit pass");
});

test("a row's @digest env value becomes the run's input digest, so a tree with other inputs gets another seed", async (t) => {
  const seed = "TEST_RUNNER_FORMAL_SYNC_REPLAY_SEED";
  const fixture = replayFixture(t, [A], { [A]: ["tier=sample", "env=TEST_RUNNER_FORMAL_SYNC_GRAPH_REPLAY=sample", seed + "=@digest"].map((c, i) => (i === 2 ? "env=" + c : c)) });
  const envLog = path.join(fixture.root, "xcodebuild-env.log");
  const seedOf = () => /TEST_RUNNER_FORMAL_SYNC_REPLAY_SEED=(\S+)/.exec(envByBundle(envLog)[`Parentodo-replay-${A}.xcresult`])?.[1];
  const first = await fixture.build({ XCODEBUILD_ENV_LOG: envLog, PARENTODO_REPLAY_NO_CACHE: "1" });
  assert.equal(first.status, 0, first.stdout + first.stderr);
  const one = seedOf();
  assert.match(one ?? "", /^[0-9a-f]{40}$/, "the seed is the run's input digest");
  assert.match(first.stdout, new RegExp(`replay-${A} seed ${one.slice(0, 12)}`));
  fs.rmSync(envLog, { force: true });
  fs.appendFileSync(path.join(fixture.root, "parentodo-ios", "ParentodoTests", A + ".swift"), "// another tree\n");
  assert.equal((await fixture.build({ XCODEBUILD_ENV_LOG: envLog, PARENTODO_REPLAY_NO_CACHE: "1" })).status, 0);
  assert.notEqual(seedOf(), one, "an input edit gives another seed");
  const failed = await fixture.build({ XCODEBUILD_FAIL_BUNDLE: "replay-" + A, PARENTODO_REPLAY_NO_CACHE: "1" });
  assert.equal(failed.status, 1, "a failing shard of the seeded row fails the build: " + failed.stdout);
  assert.match(failed.stdout, new RegExp(`replay-${A} tests FAILED`));
});

test("the repo's table runs the sync graph replay at a seeded sample tier: a 20-minute budget with a wide timeout", () => {
  const table = fs.readFileSync(path.join(__dirname, "replay-suites.txt"), "utf8").replace(/#.*$/gm, "").replace(/\\\n/g, " ");
  const row = table.split("\n").find((line) => /^FormalSyncGraphReplayTests\s/.test(line));
  assert.ok(row, "a FormalSyncGraphReplayTests row");
  const columns = row.trim().split(/\s+/);
  assert.ok(columns.includes("env=TEST_RUNNER_FORMAL_SYNC_GRAPH_REPLAY=sample"), row);
  assert.ok(columns.includes("env=TEST_RUNNER_FORMAL_SYNC_REPLAY_SEED=@digest"), row);
  assert.ok(!columns.includes("unit=keep"), "the sample run replaces the unit tier");
  const seconds = Number((columns.find((c) => c.startsWith("seconds=")) ?? "").slice(8));
  const limit = Number((columns.find((c) => c.startsWith("timeout=")) ?? "").slice(8).split("/")[0]);
  assert.ok(seconds > 0 && seconds <= 1200, "the sample's estimate fits the 20-minute budget: " + seconds);
  assert.ok(limit >= 3 * seconds, "the timeout is several times the estimate (owner order 2026-11-26): " + limit);
});

test("the full gate's FSCHED_GRAPH_SHARDS=all reaches the unit pass alone and moves no replay key", async (t) => {
  const fixture = replayFixture(t, [A, B]);
  const envLog = path.join(fixture.root, "xcodebuild-env.log");
  assert.equal((await fixture.build()).status, 0);
  const gate = await fixture.build({ XCODEBUILD_ENV_LOG: envLog, FSCHED_GRAPH_SHARDS: "all" });
  assert.equal(gate.status, 0, gate.stdout + gate.stderr);
  const rotation = parseInt(execFileSync("git", ["rev-parse", "HEAD"], { cwd: fixture.root, encoding: "utf8" })[0], 16);
  assert.deepEqual(envByBundle(envLog), {
    "Parentodo-unit.xcresult": `TEST_RUNNER_FSCHED_GRAPH_ROTATION=${rotation} TEST_RUNNER_FSCHED_GRAPH_SHARDS=all`,
    "Parentodo-integration.xcresult": "",
  });
  assert.deepEqual(replayed(fixture), [], "FSCHED_GRAPH_SHARDS is no part of a replay key");
});

test("a row's timeout column limits its run, per CPU, and TEST_TIMEOUT still overrides it", async (t) => {
  const fixture = replayFixture(t, [A, B], { [A]: ["timeout=77/99"] });
  for (const [environment, a, b] of [
    [{ TEST_TIMEOUT: "", PARENTODO_CPU_ARCH: "arm64" }, 77, 9000],
    [{ TEST_TIMEOUT: "", PARENTODO_CPU_ARCH: "x86_64" }, 99, 18000],
    [{ TEST_TIMEOUT: "41" }, 41, 41],
  ]) {
    const result = await fixture.build({ PARENTODO_REPLAY_NO_CACHE: "1", ...environment });
    assert.equal(result.status, 0, result.stdout + result.stderr);
    assert.match(result.stdout, new RegExp(`Running replay-${A} tests on \\S+ \\(timeout: ${a}s,`));
    assert.match(result.stdout, new RegExp(`Running replay-${B} tests on \\S+ \\(timeout: ${b}s,`));
  }
});

test("the nightly tier runs each row's full tier, one run per part, without the unit pass", async (t) => {
  const part = "TEST_RUNNER_FORMAL_SYNC_REPLAY_PART";
  const fixture = replayFixture(t, [A, B], { [A]: [
    "tier=sample", "env=TEST_RUNNER_FORMAL_SYNC_GRAPH_REPLAY=sample", "nightly-env=TEST_RUNNER_FORMAL_SYNC_GRAPH_REPLAY=full",
    `nightly-part=${part}=1of2`, `nightly-part=${part}=2of2`, "nightly-seconds=21600", "nightly-timeout=50000", // bound-ok: fixture text of a replay-suites row
  ] });
  const envLog = path.join(fixture.root, "xcodebuild-env.log");
  const result = await fixture.build({
    PARENTODO_REPLAY_TIER: "nightly", PARENTODO_REPLAY_ONLY: "1", PARENTODO_REPLAY_NO_CACHE: "1", TEST_TIMEOUT: "",
    XCODEBUILD_ENV_LOG: envLog, PARENTODO_REPLAY_SIMULATOR_IDS: SECOND_SIM, SIM_EXTRA_UDIDS: SECOND_SIM,
  }, ["--skip-preflight", "--phase", "unit"]);
  assert.equal(result.status, 0, result.stdout + result.stderr);
  assert.match(result.stdout, /Unit tests NOT run: PARENTODO_REPLAY_ONLY=1/);
  assert.deepEqual(envByBundle(envLog), {
    [`Parentodo-replay-${A}-part1.xcresult`]: `TEST_RUNNER_FORMAL_SYNC_GRAPH_REPLAY=full ${part}=1of2`,
    [`Parentodo-replay-${A}-part2.xcresult`]: `TEST_RUNNER_FORMAL_SYNC_GRAPH_REPLAY=full ${part}=2of2`,
    [`Parentodo-replay-${B}.xcresult`]: "",
  });
  assert.notEqual(simulatorOf(fixture, A + "-part1"), simulatorOf(fixture, A + "-part2"), "the two parts run on two simulators");
  const lane = fs.readFileSync(fixture.buildLog.replace(/\.log$/, "-replay-lane-1.log"), "utf8");
  assert.match(result.stdout + lane, new RegExp(`Running replay-${A}-part1 tests on \\S+ \\(timeout: 50000s,`));
});

test("PARENTODO_REPLAY_ONLY=1 cannot pass a build that gates coverage", async (t) => {
  const fixture = replayFixture(t, [A]);
  const result = await fixture.build({ PARENTODO_REPLAY_ONLY: "1" });
  assert.equal(result.status, 1, result.stdout + result.stderr);
  assert.match(result.stdout, /Unit and integration xcresult bundles are both required for coverage/);
});

test("a hit keeps its coverage when another lane's pass prunes the stored report before the coverage gate reads it", async (t) => {
  const fixture = replayFixture(t, [A]);
  assert.equal((await fixture.build({ FAKE_COVERAGE_MODE: "split" })).status, 0);
  // The integration pass is the last one before the gate; there the stored files of every recorded pass go away.
  const result = await fixture.build({ FAKE_COVERAGE_MODE: "split", XCODEBUILD_EDIT_BUNDLE: "Parentodo-integration", XCODEBUILD_EDIT_FILE: path.join(fixture.root, "tmp", "unused"), XCODEBUILD_PRUNE_DIR: fixture.cache });
  assert.equal(result.status, 0, result.stdout + result.stderr);
  assert.match(result.stdout, HIT(A));
  assert.deepEqual(fixture.recorded(), [], "the stub pruned the cache during the build");
  assert.match(result.stdout, /Coverage: 80\.0% /);
});

test("a pass recorded in one worktree is a hit in another, and its coverage joins by path inside the repo", async (t) => {
  const first = replayFixture(t, [A]);
  const second = replayFixture(t, [A]);
  const shared = { PARENTODO_REPLAY_CACHE_DIR: path.join(first.root, "shared-cache"), FAKE_COVERAGE_MODE: "split" };
  assert.equal((await first.build({ ...shared, FAKE_COVERAGE_ROOT: fs.realpathSync(first.root) })).status, 0);
  const result = await second.build({ ...shared, FAKE_COVERAGE_ROOT: fs.realpathSync(second.root) });
  assert.equal(result.status, 0, result.stdout + result.stderr);
  assert.match(result.stdout, HIT(A));
  assert.deepEqual(replayed(second), []);
  // Joined by absolute path, the stored file would be a second file: 80 of 200 lines, under the minimum.
  assert.match(result.stdout, /Coverage: 80\.0% /);
});

test("a hit names the commit, the full key and the folder of the pass it reuses", async (t) => {
  const fixture = replayFixture(t, [A]);
  assert.equal((await fixture.build({ FAKE_COVERAGE_MODE: "split" })).status, 0);
  const result = await fixture.build({ FAKE_COVERAGE_MODE: "split" });
  assert.equal(result.status, 0, result.stdout + result.stderr);
  const head = execFileSync("git", ["rev-parse", "HEAD"], { cwd: fixture.root, encoding: "utf8" }).trim();
  const [, digest, commit, run, folder] = /replay cache hit: \S+ \(digest (\S+), commit (\S+), run (\S+), passed [^,]+, in (\S+)\)/.exec(result.stdout);
  assert.match(run, /^build-/);
  assert.equal(fs.readFileSync(path.join(folder, `replay-${A}.${digest}`), "utf8").trim().split(" ").slice(4).join(" "), `${commit} ${run}`);
  assert.equal(commit.replace("+changes", ""), head);
  assert.equal(fs.realpathSync(folder), fs.realpathSync(fixture.cache));
  assert.ok(fs.existsSync(path.join(fixture.cache, `replay-${A}.${digest}`)), "the printed key is the stamp's full name");
});

test("a stamp that names no commit is no hit: the suite runs", async (t) => {
  const fixture = replayFixture(t, [A]);
  assert.equal((await fixture.build({ FAKE_COVERAGE_MODE: "split" })).status, 0);
  const stamp = fs.readdirSync(fixture.cache).find((entry) => /^replay-.*\.[0-9a-f]{40,}$/.test(entry));
  const file = path.join(fixture.cache, stamp);
  fs.writeFileSync(file, fs.readFileSync(file, "utf8").trim().split(" ").slice(0, 4).join(" ") + "\n");
  const result = await fixture.build({ FAKE_COVERAGE_MODE: "split" });
  assert.equal(result.status, 0, result.stdout + result.stderr);
  assert.doesNotMatch(result.stdout, HIT(A));
  assert.match(result.stdout, /the stamp of \S+ is no hit, so it runs: it names no commit/);
  assert.deepEqual(replayed(fixture), [A]);
});

test("the merge gate ignores PARENTODO_REPLAY_CACHE_DIR: a pass recorded in that folder is no hit there", async (t) => {
  const fixture = replayFixture(t, [A]);
  const elsewhere = { PARENTODO_REPLAY_CACHE_DIR: path.join(fixture.root, "shared-cache"), FAKE_COVERAGE_MODE: "split" };
  assert.equal((await fixture.build(elsewhere)).status, 0, "a lane build may use another folder");
  assert.match((await fixture.build(elsewhere)).stdout, HIT(A));
  const gate = await fixture.build(elsewhere, ["--skip-preflight", "--gate", "--phase", "unit,integration"]);
  assert.equal(gate.status, 0, gate.stdout + gate.stderr);
  assert.match(gate.stdout + gate.stderr, /PARENTODO_REPLAY_CACHE_DIR=\S+ is ignored in the merge gate and the nightly/);
  assert.doesNotMatch(gate.stdout, HIT(A));
  assert.deepEqual(replayed(fixture), [A], "the gate ran the suite");
});

const GATE_ARGS = ["--skip-preflight", "--gate", "--phase", "unit,integration"];
const stampOf = (fixture, name) => fs.readdirSync(fixture.cache).find((entry) => new RegExp(`^replay-${name}\\.[0-9a-f]{40,}$`).test(entry));

test("the merge gate takes no replay cache hit: with a valid recorded pass the row still runs, and its pass is recorded", async (t) => {
  const fixture = replayFixture(t, [A]);
  assert.equal((await fixture.build({ FAKE_COVERAGE_MODE: "split" })).status, 0);
  assert.match((await fixture.build({ FAKE_COVERAGE_MODE: "split" })).stdout, HIT(A), "the recorded pass is valid: a lane build hits it");
  const gate = await fixture.build({ FAKE_COVERAGE_MODE: "split" }, GATE_ARGS);
  assert.equal(gate.status, 0, gate.stdout + gate.stderr);
  assert.match(gate.stdout, /replay cache not read in the merge gate: every replay row it loads runs, and its passes are still recorded/);
  assert.doesNotMatch(gate.stdout, /replay cache hit/);
  assert.deepEqual(replayed(fixture), [A]);
  assert.match(gate.stdout, new RegExp(`replay cache: recorded the pass of ${A} \\(digest [0-9a-f]{40,}, commit [0-9a-f]{40}(\\+changes)?, run merge-gate-`));
  assert.match((await fixture.build({ FAKE_COVERAGE_MODE: "split" })).stdout, HIT(A), "a lane build hits the gate's pass");
});

test("the nightly tier takes no replay cache hit: with a valid recorded pass the row still runs, and its pass is recorded", async (t) => {
  const fixture = replayFixture(t, [A]);
  assert.equal((await fixture.build({ FAKE_COVERAGE_MODE: "split" })).status, 0);
  assert.match((await fixture.build({ FAKE_COVERAGE_MODE: "split" })).stdout, HIT(A), "the recorded pass is valid: a lane build hits it");
  const nightly = await fixture.build({ FAKE_COVERAGE_MODE: "split", PARENTODO_REPLAY_TIER: "nightly" });
  assert.equal(nightly.status, 0, nightly.stdout + nightly.stderr);
  assert.match(nightly.stdout, /replay cache not read in the nightly: every replay suite runs, and its passes are still recorded/);
  assert.doesNotMatch(nightly.stdout, /replay cache hit/);
  assert.deepEqual(replayed(fixture), [A]);
  assert.match(nightly.stdout, new RegExp(`replay cache: recorded the pass of ${A} \\(digest [0-9a-f]{40,}, commit [0-9a-f]{40}(\\+changes)?, run nightly-`));
});

test("the nightly tier ignores PARENTODO_REPLAY_CACHE_DIR: it records its pass in the checkout's own folder", async (t) => {
  const fixture = replayFixture(t, [A]);
  const elsewhere = { PARENTODO_REPLAY_CACHE_DIR: path.join(fixture.root, "shared-cache"), FAKE_COVERAGE_MODE: "split" };
  const nightly = await fixture.build({ ...elsewhere, PARENTODO_REPLAY_TIER: "nightly" });
  assert.equal(nightly.status, 0, nightly.stdout + nightly.stderr);
  assert.match(nightly.stdout + nightly.stderr, /PARENTODO_REPLAY_CACHE_DIR=\S+ is ignored in the merge gate and the nightly/);
  assert.deepEqual(replayed(fixture), [A]);
  assert.match((await fixture.build({ FAKE_COVERAGE_MODE: "split" })).stdout, HIT(A), "a lane build on the checkout's folder hits the nightly's pass");
  assert.doesNotMatch((await fixture.build(elsewhere)).stdout, HIT(A), "the nightly recorded into PARENTODO_REPLAY_CACHE_DIR");
});

test("GIT_COMMON_DIR and GIT_DIR do not move the cache folder: a stamp in a symlink farm of .git is no hit", async (t) => {
  const fixture = replayFixture(t, [A]);
  assert.equal((await fixture.build({ FAKE_COVERAGE_MODE: "split" })).status, 0);
  const farm = path.join(fixture.root, "tmp", "farm");
  fs.mkdirSync(farm, { recursive: true });
  const git = path.join(fixture.root, ".git");
  for (const entry of fs.readdirSync(git)) if (entry !== "parentodo-replay-cache") fs.symlinkSync(path.join(git, entry), path.join(farm, entry));
  fs.cpSync(fixture.cache, path.join(farm, "parentodo-replay-cache"), { recursive: true });
  fs.rmSync(fixture.cache, { recursive: true });
  const result = await fixture.build({ FAKE_COVERAGE_MODE: "split", GIT_COMMON_DIR: farm });
  assert.equal(result.status, 0, result.stdout + result.stderr);
  assert.match(result.stdout + result.stderr, /GIT_DIR\/GIT_COMMON_DIR are ignored/);
  assert.doesNotMatch(result.stdout, /replay cache hit/);
  assert.deepEqual(replayed(fixture), [A]);
  assert.deepEqual(fixture.recorded(), [A], "the pass is recorded in the checkout's own folder");
});

test("a symlinked stamp file is no hit", async (t) => {
  const fixture = replayFixture(t, [A]);
  assert.equal((await fixture.build({ FAKE_COVERAGE_MODE: "split" })).status, 0);
  const stamp = path.join(fixture.cache, stampOf(fixture, A));
  const away = path.join(fixture.root, "tmp", "coverage.json");
  fs.mkdirSync(path.dirname(away), { recursive: true });
  fs.renameSync(stamp + ".coverage.json", away);
  fs.symlinkSync(away, stamp + ".coverage.json");
  const result = await fixture.build({ FAKE_COVERAGE_MODE: "split" });
  assert.match(result.stdout, /is no hit, so it runs: a file of it is a symlink/);
  assert.deepEqual(replayed(fixture), [A]);
});

test("a row that leaves out a file its suite reads fails the build before any test pass", async (t) => {
  const fixture = replayFixture(t, [A]);
  fs.mkdirSync(path.join(fixture.root, "docs", "policies"), { recursive: true });
  fs.writeFileSync(path.join(fixture.root, "docs", "policies", "shift.md"), "rules\n");
  fs.appendFileSync(path.join(fixture.root, "parentodo-ios", "ParentodoTests", A + ".swift"), 'let rules = "docs/policies/shift.md"\n');
  const result = await fixture.build();
  assert.equal(result.status, 1, result.stdout + result.stderr);
  assert.match(result.stderr, new RegExp(`${A}: parentodo-ios/ParentodoTests/${A}\\.swift names docs/policies/shift\\.md`));
  assert.match(result.stderr, /ERROR: a replay suite reads a file its row in \S+replay-suites\.txt does not list/);
  assert.deepEqual(xcodebuildCalls(fixture).filter((call) => call.startsWith("test-without-building")), []);
});

test("a row that cannot be read as written fails the build instead of dropping its suite", async (t) => {
  for (const [row, fault] of [
    [`${A} seconds=60 input=parentodo-ios`, /unknown column input=parentodo-ios/],
    [`${A} in=parentodo-ios`, /seconds=<estimate> is required/],
    [`${A} seconds=60`, /no in=<path> column/],
    [`${A} seconds=60 seconds=900 in=parentodo-ios`, /more than one seconds= column/],
    [`${A} seconds=60 in=parentodo-ios env=FORMAL_REPLAY=sample`, /FORMAL_REPLAY=sample is not TEST_RUNNER_<NAME>=<value>/],
    [`${A} seconds=60 in=parentodo-ios\n${A} seconds=60 in=parentodo-ios`, /two rows have this id/],
  ]) {
    const fixture = makeFixture(t);
    fs.writeFileSync(path.join(fixture.root, "scripts", "build", "replay-suites.txt"), row + "\n");
    const result = await runLocalBuild(fixture, { args: ["--skip-preflight", "--phase", "unit"] });
    assert.equal(result.status, 1, row + result.stdout + result.stderr);
    assert.match(result.stderr, fault, row);
    assert.deepEqual(xcodebuildCalls(fixture).filter((call) => call.startsWith("test-without-building")), [], row);
  }
});

test("outside a git checkout nothing is skipped or recorded", async (t) => {
  const fixture = makeFixture(t);
  for (const round of [1, 2]) {
    fs.rmSync(fixture.xcodebuildLog, { force: true });
    const result = await runLocalBuild(fixture, { args: ["--skip-preflight", "--phase", "unit"], environment: { PARENTODO_REPLAY_NO_CACHE: "" } });
    assert.equal(result.status, 0, round + result.stdout + result.stderr);
    assert.match(result.stdout, /replay cache off: \S+ is not a git checkout; every replay suite runs/);
    assert.deepEqual(replayed(fixture), ["FormalStateGraphReplayTests"]);
  }
});

runCases();
