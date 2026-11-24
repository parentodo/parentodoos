// replay-inputs.js must report every file a replay suite reads that its row in replay-suites.txt leaves out: the replay
// cache keys a suite on its row, so a file outside the row could change under a recorded pass. Each case builds a small
// git checkout. local-build.sh runs the same check on the real checkout before it reads or writes the cache
// (gate-coverage.test.js asserts that call), so the real rows are checked on every build that could use them.
const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { execFileSync, spawnSync } = require("node:child_process");
const test = require("node:test");
const { parseTable, covers, problems } = require("./replay-inputs");

const SCRIPT = path.join(__dirname, "replay-inputs.js");
const TESTS = "parentodo-ios/ParentodoTests";
const PACKAGES = "parentodo-ios/Parentodo.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved";

// What the made-up suite reads, each file with the line of Swift that makes the suite read it.
const FILES = {
  "parentodo-ios/Parentodo/Sources/Models/Shift.swift": "struct Shift {}\n",
  "parentodo-ios/Parentodo/Resources/Guides/Table.json": "{}\n",
  "parentodo-ios/project.yml": "name: Parentodo\n",
  "parentodo-ios/Parentodo.xctestplan": "{}\n",
  [PACKAGES]: "{}\n",
  "functions/src/shift.js": "// server twin\n",
  [TESTS + "/GraphReplayTests.swift"]: [
    "import Testing",
    "/// Replays Fixtures/Graph through the app.",
    "@Suite(.serialized)",
    "@MainActor",
    "struct GraphReplayTests {",
    "    let driver = GraphDriver()",
    '    static let census = GraphBundle.folder?.deletingLastPathComponent().appendingPathComponent("GraphCensus.json")',
    "}",
    "",
  ].join("\n"),
  [TESTS + "/GraphDriver.swift"]: [
    "final class GraphDriver {",
    "    let repository = MockRepository()",
    "    let now = fixedNow()",
    "    let state = Shift.replayStart",
    '    let table = Bundle.main.url(forResource: "Table", withExtension: "json")',
    '    let twin = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../functions/src/shift.js")',
    "}",
    "",
  ].join("\n"),
  [TESTS + "/GraphDriver+Steps.swift"]: "extension GraphDriver {\n    func step() {}\n}\n",
  [TESTS + "/GraphBundle.swift"]: [
    "private final class GraphBundleToken {}",
    "enum GraphBundle {",
    "    static var folder: URL? {",
    '        Bundle(for: GraphBundleToken.self).url(forResource: "Fixtures", withExtension: nil)?',
    '            .appendingPathComponent("Graph", isDirectory: true)',
    "    }",
    "}",
    "",
  ].join("\n"),
  [TESTS + "/Mocks/MockRepository.swift"]: "final class MockRepository {}\n",
  [TESTS + "/TimeSupport.swift"]: "func fixedNow() -> Int { 0 }\n",
  [TESTS + "/Shift+Replay.swift"]: "extension Shift {\n    static var replayStart: Shift { Shift() }\n}\n",
  [TESTS + "/Fixtures/Graph/graph.json"]: "{}\n",
  [TESTS + "/Fixtures/Graph/edges.txt"]: "\n",
  [TESTS + "/Fixtures/GraphCensus.json"]: "{}\n",
  // In the tree, and read by no replay suite.
  [TESTS + "/Fixtures/Traces/seed.json"]: "{}\n",
  [TESTS + "/OtherTests.swift"]: "struct OtherTests {\n    private func fixedNow() {}\n}\nprivate func helper() {}\n",
};
const ROW_INPUTS = [
  "parentodo-ios/Parentodo/Sources", "parentodo-ios/Parentodo/Resources/Guides/Table.json", "parentodo-ios/project.yml",
  "parentodo-ios/Parentodo.xctestplan", PACKAGES, "functions/src/shift.js", TESTS + "/GraphReplayTests.swift",
  TESTS + "/GraphDriver.swift", TESTS + "/GraphDriver+Steps.swift", TESTS + "/GraphBundle.swift",
  TESTS + "/Mocks/MockRepository.swift", TESTS + "/TimeSupport.swift", TESTS + "/Shift+Replay.swift",
  TESTS + "/Fixtures/Graph", TESTS + "/Fixtures/GraphCensus.json",
];
const row = (inputs) => "GraphReplayTests seconds=60 " + inputs.map((input) => "in=" + input).join(" ") + "\n";

function makeRepo(t, { inputs = ROW_INPUTS, extra = {} } = {}) {
  const repo = fs.mkdtempSync(path.join(os.tmpdir(), "parentodo-replay-inputs-"));
  t.after(() => fs.rmSync(repo, { recursive: true, force: true }));
  for (const [file, contents] of Object.entries({ ...FILES, "scripts/build/replay-suites.txt": row(inputs), ...extra })) {
    fs.mkdirSync(path.dirname(path.join(repo, file)), { recursive: true });
    fs.writeFileSync(path.join(repo, file), contents);
  }
  execFileSync("git", ["init", "-q"], { cwd: repo });
  return repo;
}

test("a row that lists everything its suite reads has no fault, and files no suite reads need no row", (t) => {
  assert.deepEqual(problems(makeRepo(t)), []);
});

test("each input removed from the row is reported by name", (t) => {
  for (const input of ROW_INPUTS) {
    const found = problems(makeRepo(t, { inputs: ROW_INPUTS.filter((other) => other !== input) }));
    assert.ok(found.length > 0, `removing in=${input} went unreported`);
    for (const line of found) assert.match(line, /^GraphReplayTests: /);
    assert.ok(found.some((line) => line.includes(" " + input)), `removing in=${input}: ${found.join("\n")}`);
  }
});

test("a suite that starts reading a file outside its row is reported, however it names the file", (t) => {
  const suite = TESTS + "/GraphReplayTests.swift";
  const driver = TESTS + "/GraphDriver.swift";
  const fresh = (file) => ({ [file]: "new\n" });
  for (const [why, extra, wanted] of [
    ['a "Fixtures/..." path in a string', { ...fresh(TESTS + "/Fixtures/Anchors/graph.json"), [suite]: FILES[suite] + 'let anchors = "Fixtures/Anchors/graph.json"\n' }, TESTS + "/Fixtures/Anchors/graph.json"],
    ['a "Fixtures/..." path in a comment', { ...fresh(TESTS + "/Fixtures/Anchors/graph.json"), [suite]: "// Also replays Fixtures/Anchors.\n" + FILES[suite] }, TESTS + "/Fixtures/Anchors"],
    ["a folder appended to the Fixtures resource", { ...fresh(TESTS + "/Fixtures/Anchors/graph.json"), [driver]: FILES[driver] + 'let anchors = Bundle.main.url(forResource: "Fixtures", withExtension: nil)?.appendingPathComponent("Anchors")\n' }, TESTS + "/Fixtures/Anchors"],
    ["the whole Fixtures resource", { [driver]: FILES[driver] + 'let all = Bundle.main.url(forResource: "Fixtures", withExtension: nil)\n' }, TESTS + "/Fixtures"],
    ["the name of a fixture file", { ...fresh(TESTS + "/Fixtures/AnchorCensus.json"), [driver]: FILES[driver] + 'let census = folder.appendingPathComponent("AnchorCensus.json")\n' }, TESTS + "/Fixtures/AnchorCensus.json"],
    ["a resource of the app bundle", { ...fresh("parentodo-ios/Parentodo/Resources/Guides/Extra.json"), [driver]: FILES[driver] + 'let extra = Bundle.main.url(forResource: "Extra", withExtension: "json")\n' }, "parentodo-ios/Parentodo/Resources/Guides/Extra.json"],
    ["a path relative to the Swift file", { ...fresh("functions/src/anchors.js"), [driver]: FILES[driver] + 'let other = URL(fileURLWithPath: #filePath).appendingPathComponent("../../functions/src/anchors.js")\n' }, "functions/src/anchors.js"],
    ["a path relative to the repo", { ...fresh("docs/policies/shift.md"), [driver]: FILES[driver] + 'let rules = "docs/policies/shift.md"\n' }, "docs/policies/shift.md"],
    ["a new helper type", { [TESTS + "/AnchorSupport.swift"]: "struct AnchorSupport {}\n", [driver]: FILES[driver] + "let support = AnchorSupport()\n" }, TESTS + "/AnchorSupport.swift"],
    ["a helper type reached through another helper", { [TESTS + "/AnchorSupport.swift"]: "struct AnchorSupport {}\n", [TESTS + "/Mocks/MockRepository.swift"]: "final class MockRepository {\n    let support = AnchorSupport()\n}\n" }, TESTS + "/AnchorSupport.swift"],
    ["a new top-level function", { [TESTS + "/AnchorSupport.swift"]: "@MainActor\nfunc makeAnchor() {}\n", [driver]: FILES[driver] + "let anchor = makeAnchor()\n" }, TESTS + "/AnchorSupport.swift"],
    ["a new extension of a helper type", { [TESTS + "/GraphDriver+Anchors.swift"]: "extension GraphDriver {\n    func anchors() {}\n}\n" }, TESTS + "/GraphDriver+Anchors.swift"],
    ["a member a test file adds to an app type", { [TESTS + "/Shift+Anchors.swift"]: "extension Shift {\n    func anchored() -> Shift { self }\n}\n", [driver]: FILES[driver] + "let moved = Shift().anchored()\n" }, TESTS + "/Shift+Anchors.swift"],
  ]) {
    const found = problems(makeRepo(t, { extra }));
    assert.ok(found.some((line) => line.includes(" " + wanted + " ") || line.includes(" " + wanted + ",")), `${why}: ${found.join("\n") || "no fault"}`);
  }
});

test("a resource name the checker cannot find, a row path that matches nothing and an undeclared suite are faults", (t) => {
  const driver = TESTS + "/GraphDriver.swift";
  assert.match(problems(makeRepo(t, { extra: { [driver]: FILES[driver] + 'let lost = Bundle.main.url(forResource: "Lost", withExtension: "json")\n' } })).join("\n"),
    /GraphDriver\.swift names forResource: "Lost\.json", which is no file or folder/);
  assert.match(problems(makeRepo(t, { inputs: [...ROW_INPUTS, TESTS + "/Renamed.swift"] })).join("\n"), /in=parentodo-ios\/ParentodoTests\/Renamed\.swift matches no file/);
  assert.match(problems(makeRepo(t, { extra: { [TESTS + "/GraphReplayTests.swift"]: "struct RenamedReplayTests {}\n" } })).join("\n"),
    /no file in parentodo-ios\/ParentodoTests declares GraphReplayTests at the top level/);
});

test("a glob covers the files it matches, like the git pathspec the digest uses", (t) => {
  const globbed = ROW_INPUTS.filter((input) => !/Graph(Driver|Bundle|ReplayTests)/.test(input)).concat(TESTS + "/Graph*.swift");
  assert.deepEqual(problems(makeRepo(t, { inputs: globbed })), []);
  assert.ok(covers("a/b", "a/b/c.swift") && covers("a/b/", "a/b/c.swift") && covers("a/*.swift", "a/b/c.swift"));
  assert.ok(!covers("a/b", "a/bc.swift") && !covers("a/*.json", "a/c.swift"));
});

test("check prints one line per fault and exits 1; a complete table exits 0", (t) => {
  const good = spawnSync("node", [SCRIPT, "check", makeRepo(t)], { encoding: "utf8" });
  assert.equal(good.status, 0, good.stderr);
  const bad = spawnSync("node", [SCRIPT, "check", makeRepo(t, { inputs: ROW_INPUTS.slice(0, -1) })], { encoding: "utf8" });
  assert.equal(bad.status, 1);
  assert.match(bad.stderr, /^\[replay-inputs\] GraphReplayTests: .*GraphCensus\.json.*Add an in=<path> column to its row in scripts\/build\/replay-suites\.txt$/m);
  assert.equal(spawnSync("node", [SCRIPT], { encoding: "utf8" }).status, 2);
});

// lib/replay-table.sh reads the table for the build, in bash; this file's parser reads it for the check.
test("the bash reader and the node reader agree on a table, its continuation lines and its faults", () => {
  const table = [
    "# a comment",
    "Alpha seconds=60 in=a  # trailing comment",
    "",
    "beta-rest suite=Alpha unit=keep tier=sample seconds=90 timeout=100/200 \\",
    "  env=TEST_RUNNER_MODE=rest env=TEST_RUNNER_SEED=7 nightly-env=TEST_RUNNER_MODE=full \\",
    "  nightly-part=TEST_RUNNER_PART=1,TEST_RUNNER_OF=2 nightly-part=TEST_RUNNER_PART=2,TEST_RUNNER_OF=2 \\",
    "  nightly-seconds=3000 nightly-timeout=9000 in=a in=b/*.swift",
    "",
  ].join("\n");
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "parentodo-replay-table-"));
  try {
    const bash = (text, tier) => {
      fs.writeFileSync(path.join(dir, "replay-suites.txt"), text);
      const script = [
        'set -euo pipefail; SCRIPT_DIR="$1"; log() { echo "$1"; }; host_cpu_arch() { echo arm64; }',
        'source "$2/lib/replay-table.sh"; replay_load_runs "$3"',
        'for i in "${!REPLAY_RUN_NAMES[@]}"; do echo "${REPLAY_RUN_NAMES[$i]}|${REPLAY_RUN_SUITES[$i]}|${REPLAY_RUN_ENVS[$i]}|${REPLAY_RUN_SECONDS[$i]}|${REPLAY_RUN_LIMITS[$i]}"; done',
        'echo "skip ${REPLAY_SKIP_FLAGS[*]-}"',
      ].join("\n");
      return spawnSync("/bin/bash", ["-c", script, "_", dir, __dirname, tier], { encoding: "utf8" });
    };
    const gate = bash(table, "gate");
    assert.equal(gate.status, 0, gate.stderr);
    assert.deepEqual(gate.stdout.trim().split("\n"), [
      "Alpha|Alpha||60|",
      "beta-rest|Alpha|TEST_RUNNER_MODE=rest TEST_RUNNER_SEED=7 |90|100",
      "skip -skip-testing:ParentodoTests/Alpha",
    ]);
    const nightly = bash(table, "nightly");
    assert.equal(nightly.status, 0, nightly.stderr);
    assert.deepEqual(nightly.stdout.trim().split("\n"), [
      "Alpha|Alpha||60|",
      "beta-rest-part1|Alpha|TEST_RUNNER_MODE=full TEST_RUNNER_PART=1 TEST_RUNNER_OF=2|3000|9000",
      "beta-rest-part2|Alpha|TEST_RUNNER_MODE=full TEST_RUNNER_PART=2 TEST_RUNNER_OF=2|3000|9000",
      "skip -skip-testing:ParentodoTests/Alpha",
    ]);
    const { rows, problems: faults } = parseTable(table);
    assert.deepEqual(faults, []);
    assert.deepEqual(rows.map((r) => [r.id, r.suite, r.fields.env, r.fields.in, r.fields["nightly-part"]]), [
      ["Alpha", "Alpha", [], ["a"], []],
      ["beta-rest", "Alpha", ["TEST_RUNNER_MODE=rest", "TEST_RUNNER_SEED=7"], ["a", "b/*.swift"], ["TEST_RUNNER_PART=1,TEST_RUNNER_OF=2", "TEST_RUNNER_PART=2,TEST_RUNNER_OF=2"]],
    ]);
    for (const [text, fault] of [
      ["Alpha seconds=60 input=a", "Alpha: unknown column input=a"],
      ["Alpha seconds=60 in=a loose", "Alpha: unknown column loose"],
      ["Alpha in=a", "Alpha: seconds=<estimate> is required"],
      ["Alpha seconds=60", "Alpha: no in=<path> column"],
      ["Alpha seconds=60 seconds=70 in=a", "Alpha: more than one seconds= column"],
      ["Alpha seconds=60 in=a env=MODE=rest", "Alpha: MODE=rest is not TEST_RUNNER_<NAME>=<value>, the only form xcodebuild hands to the tests"],
      ["Alpha seconds=60 in=a nightly-part=TEST_RUNNER_PART=1,OF=2", "Alpha: OF=2 is not TEST_RUNNER_<NAME>=<value>, the only form xcodebuild hands to the tests"],
      ["Alpha seconds=60 in=a\nAlpha seconds=60 in=a", "Alpha: two rows have this id"],
      ["9lives seconds=60 in=a", "9lives: a row starts with its id (letters, digits, _ and -)"],
    ]) {
      const refused = bash(text + "\n", "gate");
      assert.equal(refused.status, 1, text);
      assert.ok(refused.stderr.includes(fault), `bash on "${text}": ${refused.stderr}`);
      assert.ok(parseTable(text + "\n").problems.includes(fault), `node on "${text}": ${parseTable(text + "\n").problems}`);
    }
  } finally {
    fs.rmSync(dir, { recursive: true, force: true });
  }
});
