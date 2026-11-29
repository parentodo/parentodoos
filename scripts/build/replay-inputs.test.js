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
const { parseTable, covers, problems, MODULE_INPUTS, MODULE_INPUTS_WHEN_PRESENT } = require("./replay-inputs");

const SCRIPT = path.join(__dirname, "replay-inputs.js");
const TESTS = "parentodo-ios/ParentodoTests";
const PACKAGES = "parentodo-ios/Parentodo.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved";

// A made-up app and test module. The row lists the module inputs and the one file outside them that a test file names.
const FILES = {
  "parentodo-ios/Parentodo/Sources/Models/Shift.swift": "struct Shift {}\n",
  "parentodo-ios/Parentodo/Resources/Guides/Table.json": "{}\n",
  "parentodo-ios/project.yml": "name: Parentodo\n",
  "parentodo-ios/Parentodo.xctestplan": "{}\n",
  [PACKAGES]: "{}\n",
  "parentodo-ios/GoogleService-Info-dev.plist": "{}\n",
  "functions/src/shift.js": "// server twin\n",
  "docs/notes.md": "named by no test file\n",
  [TESTS + "/GraphReplayTests.swift"]: [
    "import Testing",
    "/// Replays Fixtures/Graph through the app.",
    "@Suite(.serialized)",
    "@MainActor",
    "struct GraphReplayTests {",
    "    let driver = GraphDriver()",
    "}",
    "",
  ].join("\n"),
  [TESTS + "/GraphDriver.swift"]: [
    "final class GraphDriver {",
    '    let table = Bundle.main.url(forResource: "Table", withExtension: "json")',
    '    let graph = Bundle(for: GraphDriver.self).url(forResource: "Fixtures", withExtension: nil)?.appendingPathComponent("Graph")',
    '    let ja = Bundle.main.path(forResource: "Guides", ofType: nil)',
    '    private let twin = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../functions/src/shift.js")',
    "}",
    "",
  ].join("\n"),
  [TESTS + "/Mocks/MockRepository.swift"]: "final class MockRepository {}\n",
  [TESTS + "/Fixtures/Graph/graph.json"]: "{}\n",
  [TESTS + "/OtherTests.swift"]: "struct OtherTests {\n    private func fixedNow() {}\n}\n",
};
const ROW_INPUTS = [
  "parentodo-ios/Parentodo", TESTS, "parentodo-ios/project.yml", "parentodo-ios/Parentodo.xctestplan",
  PACKAGES, "parentodo-ios/GoogleService-Info-dev.plist", "functions/src/shift.js",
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
  const driver = TESTS + "/GraphDriver.swift";
  const other = TESTS + "/OtherTests.swift";
  const fresh = (file) => ({ [file]: "new\n" });
  for (const [why, extra, wanted] of [
    ["a path relative to the Swift file", { ...fresh("functions/src/anchors.js"), [driver]: FILES[driver] + 'let other = URL(fileURLWithPath: #filePath).appendingPathComponent("../../functions/src/anchors.js")\n' }, "functions/src/anchors.js"],
    ["a path relative to the repo", { ...fresh("docs/policies/shift.md"), [driver]: FILES[driver] + 'let rules = "docs/policies/shift.md"\n' }, "docs/policies/shift.md"],
    ["a path with a space", { ...fresh("docs/release notes.md"), [driver]: FILES[driver] + 'let notes = "docs/release notes.md"\n' }, "docs/release notes.md"],
    ["a path with Korean letters", { ...fresh("docs/정책.md"), [driver]: FILES[driver] + 'let policy = "docs/정책.md"\n' }, "docs/정책.md"],
    ["a path relative to parentodo-ios", { ...fresh("parentodo-ios/fastlane/Fastfile"), [driver]: FILES[driver] + 'let lane = "fastlane/Fastfile"\n' }, "parentodo-ios/fastlane/Fastfile"],
    // The suite does not run OtherTests, but Swift links it into the same binary: the key covers what the module names.
    ["a path in another file of the test module", { ...fresh("docs/policies/shift.md"), [other]: FILES[other] + 'let rules = "docs/policies/shift.md"\n' }, "docs/policies/shift.md"],
    // Review of 72b4ed60, finding 5: the Mac file system ignores letter case, so a path in another case reads the file.
    ["a path in another Unicode normalization", { ...fresh("docs/정책.md"), [driver]: FILES[driver] + 'let policy = "' + "docs/정책.md".normalize("NFD") + '"\n' }, "docs/정책.md"],
    ["a path in another letter case", { ...fresh("functions/src/anchors.js"), [driver]: FILES[driver] + 'let other = URL(fileURLWithPath: #filePath).appendingPathComponent("../../Functions/src/Anchors.js")\n' }, "functions/src/anchors.js"],
  ]) {
    const found = problems(makeRepo(t, { extra }));
    assert.ok(found.some((line) => line.includes(" " + wanted + " ")), `${why}: ${found.join("\n") || "no fault"}`);
  }
});

// Ledger 171: a test that walks up from #filePath for a bare name (no "/") reads parentodo-ios/firestore.rules or a
// folder like parentodo-ios/ParentodoUITests; the checker took only strings with a "/", so a rules edit kept the recorded pass.
test("a bare file or folder name that a test walks up to is reported, and a bare name no folder above holds is not", (t) => {
  const walkUp = (name) => [
    "    var dir = URL(fileURLWithPath: #filePath).deletingLastPathComponent()",
    "    for _ in 0..<6 {",
    `        let candidate = dir.appendingPathComponent("${name}")`,
    "        dir = dir.deletingLastPathComponent()",
    "    }",
  ].join("\n");
  for (const [why, extra, wanted] of [
    ["a file name walked up from the test module", { "parentodo-ios/firestore.rules": "rules\n",
      [TESTS + "/RulesContractTests.swift"]: "struct RulesContractTests {\n" + walkUp("firestore.rules") + "\n}\n" }, "parentodo-ios/firestore.rules"],
    ["a folder name walked up from the test module", { "parentodo-ios/ParentodoUITests/HomeUITests.swift": "struct HomeUITests {}\n",
      [TESTS + "/ForbiddenTests.swift"]: "struct ForbiddenTests {\n" + walkUp("ParentodoUITests") + "\n}\n" }, "parentodo-ios/ParentodoUITests"],
    ["a name walked up from a nested folder to the repo", { "firebase.json": "{}\n",
      [TESTS + "/Integration/EmulatorTests.swift"]: "struct EmulatorTests {\n" + walkUp("firebase.json") + "\n}\n" }, "firebase.json"],
    ["a relative path that only a middle folder resolves", { "parentodo-ios/firestore.rules": "rules\n",
      [TESTS + "/Replay/Graph/RulesReplayTests.swift"]: "struct RulesReplayTests {\n" + walkUp("../../firestore.rules") + "\n}\n" }, "parentodo-ios/firestore.rules"],
    ["a name held in a constant", { "parentodo-ios/firestore.rules": "rules\n",
      [TESTS + "/RulesContractTests.swift"]: 'struct RulesContractTests {\n    static let rulesName = "firestore.rules"\n' + walkUp("\\(rulesName)") + "\n}\n" }, "parentodo-ios/firestore.rules"],
  ]) {
    const found = problems(makeRepo(t, { extra }));
    assert.ok(found.some((line) => line.includes(" " + wanted + " ")), `${why}: ${found.join("\n") || "no fault"}`);
  }
  const driver = TESTS + "/GraphDriver.swift";
  assert.deepEqual(problems(makeRepo(t, { extra: { [driver]: FILES[driver] + 'let note = "notes.md"\nlet folder = "Graph"\n' } })), [],
    "docs/notes.md and Fixtures/Graph are in no folder above the Swift file");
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
  const globbed = ROW_INPUTS.filter((input) => input !== TESTS).concat(TESTS + "/*.swift", TESTS + "/Fixtures");
  assert.deepEqual(problems(makeRepo(t, { inputs: globbed })), []);
  assert.ok(covers("a/b", "a/b/c.swift") && covers("a/b/", "a/b/c.swift") && covers("a/*.swift", "a/b/c.swift"));
  assert.ok(!covers("a/b", "a/bc.swift") && !covers("a/*.json", "a/c.swift"));
});

test("check prints one line per fault and exits 1; a complete table exits 0", (t) => {
  const good = spawnSync("node", [SCRIPT, "check", makeRepo(t)], { encoding: "utf8" });
  assert.equal(good.status, 0, good.stderr);
  const bad = spawnSync("node", [SCRIPT, "check", makeRepo(t, { inputs: ROW_INPUTS.slice(0, -1) })], { encoding: "utf8" });
  assert.equal(bad.status, 1);
  assert.match(bad.stderr, /^\[replay-inputs\] GraphReplayTests: .*functions\/src\/shift\.js.*Add an in=<path> column to its row in scripts\/build\/replay-suites\.txt$/m);
  assert.equal(spawnSync("node", [SCRIPT], { encoding: "utf8" }).status, 2);
});

// A path a test builds at run time names no file the check can follow, so the check cannot say what the row must
// list. In a file that reaches the repo through #filePath, each such form is a fault until the line names its file as
// one literal or the exemption file says why it reads no repo file.
const DRIVER = TESTS + "/GraphDriver.swift";
const DRIVER_NEXT_LINE = FILES[DRIVER].split("\n").length;
const RUN_TIME_FORMS = [
  ["interpolation", 'let rules = dir.appendingPathComponent("\\(Self.stem).rules")'],
  ["interpolation with a quote inside the hole", 'let f = dir.appendingPathComponent("\\(flag ? "a" : "b").json")'],
  ["a raw string with interpolation", 'let f = dir.appendingPathComponent(#"\\#(name).json"#)'],
  ["String(format:)", 'let f = dir.appendingPathComponent(String(format: "%@.json", name))'],
  ["+", 'let f = dir.appendingPathComponent("guide-window-fixture" + ".json")'],
  ["+=", 'name += ".json"'],
  ["String.appending", 'let f = dir.appendingPathComponent(name.appending(".json"))'],
  ["appendingPathExtension", 'let f = dir.appendingPathComponent("guide-window-fixture").appendingPathExtension("json")'],
  ['joined(separator: ".")', 'let f = dir.appendingPathComponent(["guide-window-fixture", "json"].joined(separator: "."))'],
  ["joined()", 'let f = dir.appendingPathComponent(["guide-window-fixture", ".json"].joined())'],
  ["a #filePath helper that takes a name", 'func load(_ name: String, from testFile: String = #filePath) -> URL { URL(fileURLWithPath: testFile).appendingPathComponent(name) }'],
  // Attack pass on d22611be, findings S1-S5.
  ["two holes around a dot", 'let f = dir.appendingPathComponent("\\(Self.stem).\\(Self.ext)")'],
  ['String(format: "%@.%@")', 'let f = dir.appendingPathComponent(String(format: "%@.%@", stem, ext))'],
  ['stem + "." + ext', 'let f = dir.appendingPathComponent(stem + "." + ext)'],
  ["an extension held in a constant", 'static let ext = ".rules"'],
  ["String.append", 'name.append(".rules")'],
  ["String.append(contentsOf:)", 'name.append(contentsOf: "/rules.json")'],
  // Attack pass on 5d00a62d.
  ["appendingPathComponent(_:conformingTo:)", 'let f = dir.appendingPathComponent("guide-window-fixture", conformingTo: .json)'],
  ['a "/" string after +', 'let f = URL(fileURLWithPath: dir.path + "/\\(Self.stem).rules")'],
  ["a folder listing", 'let all = FileManager.default.enumerator(at: dir, includingPropertiesForKeys: nil)'],
  // Review of 72b4ed60, findings 4 and 6.
  ["a space after a hole", 'let f = URL(fileURLWithPath: "\\(dir.path)/designs/Screen Design.fig")'],
  // Attack pass on 3794ec32, S7 and S10: a path API appends a holed component, whatever its fixed text holds.
  ["a holed component that starts with \"/\"", 'let f = dir.appendingPathComponent("/functions/\\(name).json")'],
  ["appending(path:) with a holed component that starts with \"/\"", 'let f = dir.appending(path: "/functions/\\(name).json")'],
  ["a holed file name with no extension", 'let f = dir.appendingPathComponent("\\(tool)file")'],
  ["an extension inside the fixed text", 'let name = "\\(stem).json backup"'],
  ["Korean letters after a hole", 'let f = URL(fileURLWithPath: "\\(dir.path)/문서/가이드.md")'],
  ['more ".." than any folder of the repo holds', 'let f = dir.appendingPathComponent("../../../../../../../functions/src/shift.js")'],
];

test("a path a #filePath file builds at run time is a fault, whatever form builds it", (t) => {
  const silent = [];
  for (const [form, line] of RUN_TIME_FORMS) {
    const found = problems(makeRepo(t, { extra: { [DRIVER]: FILES[DRIVER] + line + "\n" } }));
    const wanted = new RegExp("^" + DRIVER + ":" + DRIVER_NEXT_LINE + " builds a repo path at run time \\(.+\\), which the replay key cannot follow");
    if (!found.some((fault) => wanted.test(fault))) silent.push(form + ": " + (found.join(" | ") || "no fault"));
  }
  assert.deepEqual(silent, []);
});

test("the fixed folder before a hole is a path the row must cover", (t) => {
  const line = 'private let f = URL(fileURLWithPath: #filePath).appendingPathComponent("../../functions/test/\\(name).json")\n';
  const extra = { "functions/test/a.json": "{}\n", [DRIVER]: FILES[DRIVER] + line };
  assert.match(problems(makeRepo(t, { extra })).join("\n"), /GraphDriver\.swift names functions\/test \(.*\), which the row does not cover/);
  assert.deepEqual(problems(makeRepo(t, { extra, inputs: [...ROW_INPUTS, "functions/test"] })), []);
  const inModule = 'private let f = URL(fileURLWithPath: #filePath).appendingPathComponent("Fixtures/Graph/\\(name).json")\n';
  assert.deepEqual(problems(makeRepo(t, { extra: { [DRIVER]: FILES[DRIVER] + inModule } })), []);
});

test("run-time strings that are no repo path, or sit in a file without #filePath, are no fault", (t) => {
  const other = TESTS + "/OtherTests.swift";
  for (const [where, file, line] of [
    ["a Firestore path", other, 'let doc = "families/\\(id)/todos/\\(todo)"'],
    ["an export name", other, 'let png = out.appendingPathComponent("\\(name).png")'],
    ["+ without #filePath", other, 'let png = name + ".png"'],
    ["joined without #filePath", other, 'let key = parts.joined(separator: "/")'],
    ["appendingPathExtension without #filePath", other, 'let png = out.appendingPathComponent(name).appendingPathExtension("png")'],
    ["an absolute path", DRIVER, 'let tmp = URL(fileURLWithPath: "/tmp/parentodo-\\(UUID().uuidString)/Sources")'],
    ["a message", DRIVER, 'let why = "searched \\(dirs.count) folders: \\(dirs.joined(separator: ", "))"'],
    ["a hex digest", DRIVER, 'let hex = bytes.map { String(format: "%02x", $0) }.joined(separator: "\\n")'],
    ["a private #filePath helper", DRIVER, 'private func root(from testFile: String = #filePath, depth: Int) -> URL { URL(fileURLWithPath: testFile) }'],
    ["a #filePath helper that returns Bool", DRIVER, 'func twinExists(from testFile: String = #filePath) -> Bool { FileManager.default.fileExists(atPath: testFile) }'],
    ["a #filePath helper that returns nothing", DRIVER, 'func touchTwin(from testFile: String = #filePath) throws { _ = try Data(contentsOf: URL(fileURLWithPath: testFile)) }'],
    ["a #filePath helper in a private type", DRIVER, 'private enum Root {\n    static func url(from testFile: String = #filePath) -> URL { URL(fileURLWithPath: testFile) }\n}'],
    ["a test whose #filePath root stays local", DRIVER, 'func readsTwin() throws {\n    let root = URL(fileURLWithPath: #filePath)\n    _ = try Data(contentsOf: root.appendingPathComponent("../../functions/src/shift.js"))\n}'],
    ["a helper that returns what it read, not the path", DRIVER, 'enum Twin {\n    static func text(from testFile: String = #filePath) throws -> Data { try Data(contentsOf: URL(fileURLWithPath: testFile)) }\n    static let copy = try? text()\n}'],
    ["a parameter, a local or a label that shares a #filePath member's name", DRIVER, 'enum Days {\n    private static func json(file: String = #filePath) -> URL { URL(fileURLWithPath: file) }\n    static func offset(_ json: Any?) -> [String: Int] { json as? [String: Int] ?? [:] }\n    struct Row { func json() -> [String] { [] } }\n    static let full: [String] = { var out: [String] = []; for json in [1] { out.append(String(json)) }; return out }()\n    static let sizes = [1].map { json in json + 1 }\n    static func call() -> [String: Int] { offset(json: 1) }\n}'],
    ["an XCTest-style helper whose #filePath is a StaticString", DRIVER, 'func expectRows(_ rows: [Int], _ count: Int?, file: StaticString = #filePath, line: UInt = #line) {}'],
  ]) {
    const found = problems(makeRepo(t, { extra: { [file]: FILES[file] + line + "\n" } }));
    assert.deepEqual(found, [], where);
  }
});

// Attack passes on d22611be (S6) and 5d00a62d (S1-S6): a #filePath root that leaves its file lets another file build
// the path where no rule looks, so the member that hands it out is the fault.
test("a #filePath root that code outside its file can reach is a fault", (t) => {
  const missed = [];
  for (const [why, root] of [
    ["a stored root", "extension GraphDriver {\n    static let here = URL(fileURLWithPath: #filePath) // root\n}\n"],
    ["a global root func", "func repoRoot(_ file: String = #filePath) -> URL { // root\n    URL(fileURLWithPath: file)\n}\n"],
    ["a root over two lines", "enum RepoRoot {\n    static func url( // root\n        from testFile: String = #filePath\n    ) -> URL { URL(fileURLWithPath: testFile) }\n}\n"],
    ["a computed root on XCTestCase", "extension XCTestCase {\n    var iosRoot: URL { // root\n        URL(fileURLWithPath: #filePath).deletingLastPathComponent()\n    }\n}\n"],
    ["a private base behind an accessor", "enum RepoRoot {\n    private static let base = URL(fileURLWithPath: #filePath)\n    static var url: URL { base } // root\n}\n"],
    ["a private(set) root", "final class RepoRoot {\n    private(set) var url = URL(fileURLWithPath: #filePath) // root\n}\n"],
    ["an init that stores the root", "struct RepoRoot {\n    let url: URL\n    init(file: String = #filePath) { url = URL(fileURLWithPath: file) } // root\n}\n"],
    ["a stored root whose value holds a closure", "extension GraphDriver {\n    static let base = [1].map { // root\n        let unused = $0; return unused\n    }.isEmpty ? nil : URL(fileURLWithPath: #filePath)\n}\n"],
    // Attack pass on fd91f794, findings S4-S6.
    ["a root in a custom struct", "struct Paths {\n    let root: URL\n}\nfunc paths(_ file: String = #filePath) -> Paths { // root\n    Paths(root: URL(fileURLWithPath: file))\n}\n"],
    ["a root behind a typealias", "typealias RepoURL = URL\nfunc repoRoot(_ file: String = #filePath) -> RepoURL { // root\n    URL(fileURLWithPath: file)\n}\n"],
    ["a root as Optional<String>", "func repoRoot(_ file: String = #filePath) -> Optional<String> { // root\n    file\n}\n"],
    ["a result type on the next line", "func repoRoot( // root\n    _ file: String = #filePath\n)\n    -> URL {\n    URL(fileURLWithPath: file)\n}\n"],
    ["a factory that returns Self", "struct RepoRoot {\n    let url: URL\n    static func here(_ file: String = #filePath) -> Self { Self(url: URL(fileURLWithPath: file)) } // root\n}\n"],
    ["a subscript", "struct Repo {\n    subscript(name: String, file: String = #filePath) -> URL { URL(fileURLWithPath: file) } // root\n}\n"],
    ["a private base made with .init", "enum RepoRoot {\n    private static let base: URL = .init(fileURLWithPath: #filePath)\n    static var url: URL { base } // root\n}\n"],
    ["a root that follows another declaration on its line", "extension GraphDriver {\n    static let seed = 1; static let here = URL(fileURLWithPath: #filePath) // root\n}\n"],
    // Review of 72b4ed60, finding 3: a result type carries a path unless it is one that cannot hold one.
    ["a root in a struct that holds a String", "struct RepoPath {\n    let path: String\n}\nfunc repo(file: String = #filePath) -> RepoPath { // root\n    RepoPath(path: file)\n}\n"],
    ["a root in a tuple", "func repo(file: String = #filePath) -> (URL, Int) { // root\n    (URL(fileURLWithPath: file), 1)\n}\n"],
    ["a root as URLComponents", "func repo(file: String = #filePath) -> URLComponents? { // root\n    URLComponents(string: file)\n}\n"],
    ["a root in a type of another file", "func repo(file: String = #filePath) -> SharedPaths { // root\n    SharedPaths(file)\n}\n"],
    ["a stored root of a type of another file", "extension GraphDriver {\n    static let paths: SharedPaths = SharedPaths(#filePath) // root\n}\n"],
    ["a root as a String", "func repoPath(_ file: String = #filePath) -> String { // root\n    file\n}\n"],
    ["a root read through Self while a parameter shares its name", "enum RepoRoot {\n    private static let base = URL(fileURLWithPath: #filePath)\n    static func url(base: Int) -> URL { Self.base } // root\n}\n"],
    // Attack pass on 3794ec32, S4-S6, S8 and S9.
    ["a closure parameter that shares the root's name elsewhere in the member", "enum RepoRoot {\n    private static let root = URL(fileURLWithPath: #filePath)\n    static func folder(named names: [String]) -> URL { // root\n        let picked = names.map { root in root.uppercased() }\n        _ = picked\n        return root\n    }\n}\n"],
    ["a root helper that takes a path in and returns Data", "enum RepoFile {\n    private static let root = URL(fileURLWithPath: #filePath)\n    static func data(_ relativePath: String) throws -> Data { // root\n        try Data(contentsOf: root.appendingPathComponent(relativePath))\n    }\n}\n"],
    ["a root helper that takes a path in and returns Bool", "enum RepoFile {\n    private static let root = URL(fileURLWithPath: #filePath)\n    static func exists(_ relativePath: String) -> Bool { // root\n        FileManager.default.fileExists(atPath: root.appendingPathComponent(relativePath).path)\n    }\n}\n"],
    ["an enum case whose associated value defaults to #filePath", "enum CaseRoot {\n    case here(file: String = #filePath) // root\n}\n"],
    ["an enum case after another member", "enum CaseRoot {\n    static let seed = 1\n    case here(file: String = #filePath) // root\n}\n"],
    ["a backticked name after a private member", "enum TickRoot {\n    private static let seed = 1\n    static let `ios` = URL(fileURLWithPath: #filePath) // root\n}\n"],
    ["a root in an attribute of a type", "@Suite(.disabled(if: URL(fileURLWithPath: #filePath).path.isEmpty)) // root\nstruct OrphanRoot {}\n"],
    ["a root as a list of strings", "func repoPaths(_ file: String = #filePath) -> [String] { // root\n    [file]\n}\n"],
    ["a root in an attribute after a private member", "struct AttrRoot {\n    private static let seed = 1\n    @Test(arguments: [URL(fileURLWithPath: #filePath)])\n    func reads(url: URL) {} // root\n}\n"],
    ["an operator func after a private member", "extension URL {\n    private static let seed = 1\n    static func / (lhs: URL, rhs: String) -> URL { URL(fileURLWithPath: #filePath) } // root\n}\n"],
    // Finding 7: Swift Testing's SourceLocation holds the same path.
    ["a root from a SourceLocation", "func repo(_ location: SourceLocation = #_sourceLocation) -> URL { // root\n    URL(fileURLWithPath: location.filePath)\n}\n"],
  ]) {
    const line = DRIVER_NEXT_LINE + root.split("\n").findIndex((text) => text.endsWith("// root"));
    const wanted = DRIVER + ":" + line + " builds a repo path at run time (a #filePath root that code outside the file can reach)";
    const found = problems(makeRepo(t, { extra: { [DRIVER]: FILES[DRIVER] + root } })).filter((fault) => fault.includes("a #filePath root"));
    if (found.length !== 1 || !found[0].startsWith(wanted)) missed.push(why + ": " + (found.join(" | ") || "no fault"));
  }
  assert.deepEqual(missed, []);
});

// Attack pass on d22611be, finding S7: Swift block comments nest, and a quote inside one must not start a string.
test("a quote inside a nested block comment hides no path", (t) => {
  const line = '/* old: /* see */ the "x */\nlet c = URL(fileURLWithPath: #filePath).appendingPathComponent("../../functions/src/anchors.js")\nlet d = "y"\n';
  const found = problems(makeRepo(t, { extra: { "functions/src/anchors.js": "new\n", [DRIVER]: FILES[DRIVER] + line } }));
  assert.ok(found.some((fault) => fault.includes(" functions/src/anchors.js ")), found.join("\n") || "no fault");
});

test("the exemption file silences the line it names, and an entry that silences nothing is a fault", (t) => {
  const EXEMPT = "scripts/build/replay-not-repo-paths.json";
  const line = 'try data.write(to: out.appendingPathComponent(name + ".json"))';
  const unexempted = problems(makeRepo(t, { extra: { [DRIVER]: FILES[DRIVER] + "    " + line + "\n" } }));
  const pin = (/"pin": "([0-9a-f]+)"/.exec(unexempted.join("\n")) || [])[1];
  const entry = { file: DRIVER, line, reason: "a dump write under a temp folder, not a repo read", pin };
  const extra = { [DRIVER]: FILES[DRIVER] + "    " + line + "\n", [EXEMPT]: JSON.stringify([entry]) };
  assert.deepEqual(problems(makeRepo(t, { extra })), []);
  const both = FILES[DRIVER] + "    " + line + "\n    " + line + "\n";
  const bothPin = (/"pin": "([0-9a-f]+)"/.exec(problems(makeRepo(t, { extra: { [DRIVER]: both } })).join("\n")) || [])[1];
  const twice = problems(makeRepo(t, { extra: { [DRIVER]: both, [EXEMPT]: JSON.stringify([{ ...entry, pin: bothPin }]) } }));
  assert.equal(twice.length, 1, "one entry silences one line: " + twice.join("\n"));
  assert.match(twice[0], new RegExp("^" + DRIVER + ":" + (DRIVER_NEXT_LINE + 1) + " builds a repo path at run time"));
  const stale = problems(makeRepo(t, { extra: { ...extra, [DRIVER]: FILES[DRIVER] } }));
  assert.equal(stale.length, 1, stale.join("\n"));
  assert.match(stale[0], /^scripts\/build\/replay-not-repo-paths\.json: the entry for parentodo-ios\/ParentodoTests\/GraphDriver\.swift ".*" silences no fault/);
});

// Review of 72b4ed60, finding 7: Swift Testing's SourceLocation.filePath reaches the repo as #filePath does, so a file that
// reads it is judged like one that holds #filePath.
test("a file that reaches the repo through SourceLocation.filePath is judged like a #filePath file", (t) => {
  const file = TESTS + "/Located.swift";
  const source = 'func located(_ location: SourceLocation = #_sourceLocation) -> Bool {\n    let f = URL(fileURLWithPath: location.filePath).appendingPathComponent("\\(stem).json")\n    return f.isFileURL\n}\n';
  const found = problems(makeRepo(t, { extra: { [file]: source } }));
  assert.ok(found.some((fault) => fault.startsWith(file + ":2 builds a repo path at run time")), found.join("\n") || "no fault");
});

// Review of 72b4ed60, finding 6 and the fixtureURL residual: a ".." path climbs from wherever the code points it, so it
// counts from every folder of the repo, in every file of the test module, and one that reaches no file is a fault.
test('a ".." path counts from every folder, and one that reaches no file is a fault in any test file', (t) => {
  const other = TESTS + "/OtherTests.swift";
  const climb = (literal) => problems(makeRepo(t, { extra: { [other]: FILES[other] + "let f = CalendarOracle.fixtureURL(\"" + literal + "\")\n" } }));
  const line = FILES[other].split("\n").length;
  assert.ok(climb("../../../../../../../functions/src/shift.js").some((fault) => fault.startsWith(other + ":" + line + " builds a repo path at run time")), "a climb above the repo");
  const deeper = problems(makeRepo(t, { inputs: ROW_INPUTS.filter((input) => input !== "functions/src/shift.js"),
    extra: { [other]: FILES[other] + 'let f = CalendarOracle.fixtureURL("../../../../functions/src/shift.js")\n' } }));
  assert.ok(deeper.some((fault) => fault.includes(" functions/src/shift.js ")), "a climb from a folder below the Swift file: " + (deeper.join("\n") || "no fault"));
  assert.deepEqual(climb("../Graph/graph.json"), [], "a climb that reaches a file of the module");
});

// Review of 72b4ed60, findings 1 and 2: an entry is judged on the code that builds what its line reads, so the entry
// holds a pin of its file's code. An edit there makes the line a fault again until someone judges the reason again and
// sets the new pin.
test("an exemption stops silencing its line when the code that builds what the line reads changes", (t) => {
  const EXEMPT = "scripts/build/replay-not-repo-paths.json";
  const line = "let all = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil)";
  const lister = ({ folder = "Fixtures/Graph", call = "base", unrelated = "1", attribute = "[1]", located = "Fixtures/Graph" } = {}) => FILES[DRIVER] + [
    "private struct Locator {",
    "    init() {}",
    `    subscript(_ at: Int) -> URL { URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("${located}") }`,
    "}",
    "enum Lister {",
    "    private static let base = URL(fileURLWithPath: #filePath).deletingLastPathComponent()",
    `        .appendingPathComponent("${folder}")`,
    `    static func unrelated() -> Int { ${unrelated} }`,
    `    @Test(arguments: ${attribute})`,
    "    static func count(seed: Int) throws {",
    `        _ = try names(under: ${call})`,
    "    }",
    "    static func viaLocator() throws {",
    "        _ = try names(under: Locator()[0])",
    "    }",
    "    private static func names(under root: URL) throws -> [URL] {",
    "        " + line,
    "        return all?.allObjects as? [URL] ?? []",
    "    }",
    "}",
    "",
  ].join("\n");
  const first = problems(makeRepo(t, { extra: { [DRIVER]: lister() } }));
  const pin = (/"pin": "([0-9a-f]+)"/.exec(first.join("\n")) || [])[1];
  const entry = { file: DRIVER, line, reason: "lists Fixtures/Graph, inside the test module", pin };
  const run = (options) => problems(makeRepo(t, { extra: { [DRIVER]: lister(options), [EXEMPT]: JSON.stringify([entry]) } }));
  assert.deepEqual(run(), [], "the entry silences the line it was judged on");
  const listing = DRIVER + ":" + (DRIVER_NEXT_LINE + 16) + " builds a repo path at run time (a folder listing)";
  for (const [why, options] of [
    ["the folder edited on another line", { folder: "Fixtures" }],
    ["a caller that passes another folder", { call: "base.deletingLastPathComponent()" }],
    ["an attribute of a caller", { attribute: "[2]" }],
    ["the init of a type a caller names", { located: "Fixtures" }],
    // Attack pass on 3794ec32, S1-S4: the code a line depends on can sit anywhere in the file (a call closed on its
    // own line, an enum case, a subscript, an operator), so the pin covers the whole file.
    ["an edit to a member the line does not name", { unrelated: "2" }],
  ]) {
    const found = run(options);
    assert.ok(found.some((fault) => fault.startsWith(listing)), why + ": " + (found.join("\n") || "no fault"));
    assert.ok(found.some((fault) => fault.startsWith(EXEMPT + ": the entry for " + DRIVER)), why + ": the entry is stale");
  }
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
    "  nightly-seconds=3000 nightly-timeout=9000 in=a in=b/*.swift", // bound-ok: fixture text of a replay-suites row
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

// lib/replay-cache.sh's replay_digest for a one-row table in repo, run on the real libraries.
function replayDigest(repo, inputs) {
  const script = [
    'set -euo pipefail; SCRIPT_DIR="$1"; REPO_DIR="$2"; LOG_PREFIX=test; log() { echo "$1" >&2; }',
    'source "$SCRIPT_DIR/lib/replay-table.sh"; source "$SCRIPT_DIR/lib/replay-cache.sh"',
    'REPLAY_HARNESS_FILES=scripts/build/replay-suites.txt; REPLAY_TOOLCHAIN="Xcode test"',
    'REPLAY_RUN_ROWS=("$3"); REPLAY_RUN_SUITES=(GraphReplayTests); REPLAY_RUN_ENVS=("")',
    'replay_digest 0',
  ].join("\n");
  const result = spawnSync("/bin/bash", ["-c", script, "_", __dirname, repo, row(inputs).trim()], { encoding: "utf8" });
  assert.equal(result.status, 0, result.stderr);
  return result.stdout.trim();
}

// Review B1: the key held the test module files that a name lookup found, and these three forms got past the lookup, so
// an edit to them left the digest, and the recorded pass, in place. Each mutant file is used from the driver, as in the
// review. The row lists one file outside the module: the module is in the key whatever the row lists.
test("an edit to any file of the test module changes every run's key, whatever its row lists (review B1: M1-M3)", (t) => {
  const driver = TESTS + "/GraphDriver.swift";
  const unchanged = [];
  for (const [why, before, after, use] of [
    ["M1 a nonisolated(unsafe) top-level var", "nonisolated(unsafe) var zzReplaySeed = 7\n", "nonisolated(unsafe) var zzReplaySeed = 8\n", "let seed = zzReplaySeed"],
    ["M2 an init that an extension adds to a system type", "extension Calendar {\n    init(zzMutant: Int) { self.init(identifier: .gregorian) }\n}\n",
      "extension Calendar {\n    init(zzMutant: Int) { self.init(identifier: .buddhist) }\n}\n", "let calendar = Calendar(zzMutant: 1)"],
    ["M3 an indented declaration under #if DEBUG", "#if DEBUG\n    func zzHelper() -> Int { 1 }\n#endif\n", "#if DEBUG\n    func zzHelper() -> Int { 2 }\n#endif\n", "let helper = zzHelper()"],
  ]) {
    const repo = makeRepo(t, { inputs: ["functions/src/shift.js"], extra: { [TESTS + "/ZZMutant.swift"]: before, [driver]: FILES[driver].replace("}\n", "    " + use + "\n}\n") } });
    const first = replayDigest(repo, ["functions/src/shift.js"]);
    fs.writeFileSync(path.join(repo, TESTS, "ZZMutant.swift"), after);
    if (replayDigest(repo, ["functions/src/shift.js"]) === first) unchanged.push(why);
  }
  assert.deepEqual(unchanged, [], "an edit left the replay digest unchanged");
});

test("replay-inputs.js requires the module inputs that lib/replay-cache.sh puts in every key", () => {
  const script = 'SCRIPT_DIR="$1"; source "$SCRIPT_DIR/lib/replay-cache.sh"; echo $REPLAY_MODULE_INPUTS; echo $REPLAY_MODULE_INPUTS_WHEN_PRESENT';
  const result = spawnSync("/bin/bash", ["-c", script, "_", __dirname], { encoding: "utf8" });
  assert.equal(result.status, 0, result.stderr);
  assert.deepEqual(result.stdout.trim().split("\n").map((line) => line.split(" ")), [MODULE_INPUTS, MODULE_INPUTS_WHEN_PRESENT]);
});
