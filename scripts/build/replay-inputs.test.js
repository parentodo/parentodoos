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
    "    func twin() throws -> Data {",
    "        let here = URL(fileURLWithPath: #filePath).deletingLastPathComponent()",
    '        return try Data(contentsOf: here.appendingPathComponent("../../functions/src/shift.js"))',
    "    }",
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

// A path a test builds at run time names no file the check can follow. So the check proves a few forms (namedPaths in
// replay-inputs.js lists them) and fails closed on every other form that holds a root or climbs, until a marker names
// what it reaches. The corpus below is every silent green the reviews and attack passes found, round 1 to round 3.
const DRIVER = TESTS + "/GraphDriver.swift";
const OTHER = TESTS + "/OtherTests.swift";
const runTime = (found) => found.filter((fault) => / builds a repo path at run time /.test(fault));
// Each form of rounds 1 and 2 (RUN_TIME_FORMS) runs in a function whose local dir is the repo, a root of the proven form.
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
const ROOT_ESCAPES = [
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
];
const inFunction = (line) => "func probe() throws {\n    var name = \"guide\"\n    let stem = \"guide\", ext = \"json\", tool = \"Gemfile\", flag = true, dirs = [\"a\"]\n" +
  "    let dir = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()\n    " + line + "\n}\n";
const CORPUS = [
  ...RUN_TIME_FORMS.filter(([, line]) => /\bdir\b|#filePath/.test(line)).map(([form, line]) => ["round 1-2 form: " + form, { [DRIVER]: FILES[DRIVER] + inFunction(line) }]),
  ...ROOT_ESCAPES.map(([why, root]) => ["round 1-2 escape: " + why, { [DRIVER]: FILES[DRIVER] + root }]),
  // Review of 9b771a90, finding 1: a shorthand unwrap reads the member it seems to shadow.
  ["r2-1 if let shorthand", { [TESTS + "/ProbeA.swift"]: "enum ProbeRoot {\n    private static var root: URL? = URL(fileURLWithPath: #filePath).deletingLastPathComponent()\n    static func repo() -> URL? { if let root { return root }; return nil }\n}\n",
    [TESTS + "/ProbeB.swift"]: 'enum ProbePkg: String { case functions }\nfunc readPkg(_ p: ProbePkg) throws -> Data { try Data(contentsOf: ProbeRoot.repo()!.appendingPathComponent(p.rawValue).appendingPathComponent("package.json")) }\n' }],
  ["r2-1 guard let shorthand", { [TESTS + "/ProbeA.swift"]: "enum ProbeRoot {\n    private static var root: URL? = URL(fileURLWithPath: #filePath)\n    static func repo() -> URL? { guard let root else { return nil }; return root }\n}\n" }],
  ["r2-1 let base = base", { [TESTS + "/ProbeA.swift"]: "enum ProbeRoot {\n    private static let base = URL(fileURLWithPath: #filePath)\n    static func repo() -> URL { let base = base; return base }\n}\n" }],
  ["r2-1 a local root returned through a shorthand unwrap", { [TESTS + "/ProbeA.swift"]: "enum ProbeRoot {\n    static func repo() -> URL? {\n        let root: URL? = URL(fileURLWithPath: #filePath)\n        if let root { return root }\n        return nil\n    }\n}\n" }],
  // Finding 2: type(of:), a comma list, a typealias of the owner.
  ["r2-2 type(of: self).base", { [TESTS + "/ProbeA.swift"]: "final class ProbeRoot {\n    private static let base = URL(fileURLWithPath: #filePath)\n    func repo() -> URL { type(of: self).base }\n}\n" }],
  ["r2-2 a comma list", { [TESTS + "/ProbeA.swift"]: "enum ProbeRoot {\n    private static let marker = 1, base = URL(fileURLWithPath: #filePath)\n    static func repoRoot() -> URL { base }\n}\n" }],
  ["r2-2 a typealias of the owner", { [TESTS + "/ProbeA.swift"]: "typealias AdvB = ProbeRoot\nenum ProbeRoot {\n    private static let base = URL(fileURLWithPath: #filePath)\n    static func repoRoot() -> URL { AdvB.base }\n}\n" }],
  ["r2-2 a local in a comma list", { [TESTS + "/ProbeA.swift"]: "func probe() throws -> Data {\n    let seed = 1, root = URL(fileURLWithPath: #filePath)\n    return try Data(contentsOf: root.appendingPathComponent(String(seed)))\n}\n" }],
  // Finding 3: a segment from no literal, then a literal that resolves nowhere.
  ["r2-3 an enum raw value as a segment", { [TESTS + "/ProbeA.swift"]: 'enum Pkg: String, CaseIterable { case functions }\nfunc probe() throws {\n    let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()\n    for pkg in Pkg.allCases { _ = try Data(contentsOf: root.appendingPathComponent(pkg.rawValue).appendingPathComponent("src/anchors.js")) }\n}\n' }],
  ["r2-3 String(describing:) as a segment", { [TESTS + "/ProbeA.swift"]: 'func probe() throws -> Data {\n    let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()\n    let next = root.appendingPathComponent(String(describing: Pkg.self))\n    return try Data(contentsOf: next.appendingPathComponent("src/shift.js"))\n}\n' }],
  // Finding 4: URL(filePath:).
  ["r2-4 URL(filePath:relativeTo:)", { [DRIVER]: FILES[DRIVER] + inFunction('let f = URL(filePath: "\\(tool)", relativeTo: dir)') }],
  ["r2-4 URL(filePath:) as the root", { [TESTS + "/ProbeA.swift"]: 'func probe(_ tool: String) -> URL { URL(filePath: #filePath).appending(path: tool) }\n' }],
  // Finding 8: a holed climb passed to an exempted or marked member from a file with no root.
  ["r2-8 a holed climb in a file with no root", { [OTHER]: FILES[OTHER] + 'let f = CalendarOracle.fixtureURL("../../../../functions/\\(n)")\n' }],
  // Review of 72b4ed60, findings 1-4 and 7, in their round-3 shapes.
  ["r1-2 a lister called with a climbed root", { [TESTS + "/ProbeA.swift"]: 'func probe(sourcesRoot: URL) throws {\n    _ = try grepSwift(pattern: "UIPasteboard", under: sourcesRoot.deletingLastPathComponent().deletingLastPathComponent())\n}\n' }],
  ["r1-3 a root in a custom result type", { [TESTS + "/ProbeA.swift"]: "struct RepoPath { let path: String }\nenum RepoLocator {\n    static func repo(file: String = #filePath) -> RepoPath { RepoPath(path: file) }\n}\n",
    [TESTS + "/ProbeB.swift"]: 'func probe(name: String) -> URL { URL(fileURLWithPath: "\\(RepoLocator.repo().path)/functions/\\(name).json") }\n' }],
  ["r1-4 a space after a hole", { [TESTS + "/ProbeA.swift"]: 'func repoRoot(_ file: String = #filePath) -> URL { URL(fileURLWithPath: file) }\nfunc probe() -> URL { URL(fileURLWithPath: "\\(repoRoot().path)/designs/Screen Design.fig") }\n' }],
  ["r1-7 SourceLocation.filePath", { [TESTS + "/ProbeA.swift"]: 'func probe(_ location: SourceLocation = #_sourceLocation) -> URL { URL(fileURLWithPath: location.filePath) }\n' }],
  // Forms outside every earlier corpus (round 3).
  ["a SourceLocation passed to a helper that is no assertion", { [TESTS + "/ProbeA.swift"]: 'func probe(_ location: SourceLocation = #_sourceLocation) { helper(sourceLocation: location) }\n' }],
  ["a StaticString #filePath turned into a String", { [TESTS + "/ProbeA.swift"]: 'func probe(file: StaticString = #filePath) -> String { "\\(file)" }\n' }],
  ["the current folder", { [TESTS + "/ProbeA.swift"]: 'func probe() throws -> Data { try Data(contentsOf: URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("functions/src/anchors.js")) }\n' }],
  ["a #sourceLocation directive", { [TESTS + "/ProbeA.swift"]: '#sourceLocation(file: "/elsewhere/Probe.swift", line: 1)\nfunc probe() {}\n#sourceLocation()\n' }],
  ["a .filePath member of a SourceLocation from elsewhere", { [TESTS + "/ProbeA.swift"]: 'func probe(_ s: SourceLocation) -> URL { URL(fileURLWithPath: s.filePath) }\n' }],
  ["a .sourceLocation member", { [TESTS + "/ProbeA.swift"]: 'func probe() -> String { String(describing: Test.current?.sourceLocation) }\n' }],
  ["the current folder by name", { [TESTS + "/ProbeA.swift"]: 'func probe(_ name: String) throws -> Data { try Data(contentsOf: URL.currentDirectory().appendingPathComponent(name)) }\n' }],
  ["a proven local whose statement goes on past the literal steps", { [TESTS + "/ProbeA.swift"]: 'func probe(name: String) throws -> Data {\n    let here = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent(name)\n    return try Data(contentsOf: here)\n}\n' }],
  ["a proven local passed to a call that takes contentsOf:", { [TESTS + "/ProbeA.swift"]: 'func probe() throws {\n    let here = URL(fileURLWithPath: #filePath).deletingLastPathComponent()\n    try Escape(contentsOf: here)\n}\n' }],
  ["a proven local passed to a call that takes at:", { [TESTS + "/ProbeA.swift"]: 'func probe() throws {\n    let here = URL(fileURLWithPath: #filePath).deletingLastPathComponent()\n    try stash(at: here)\n}\n' }],
  ["a positional root parameter a caller passes", { [TESTS + "/ProbeA.swift"]: 'private func load(_ testFile: String = #filePath) throws -> Data {\n    let here = URL(fileURLWithPath: testFile).deletingLastPathComponent()\n    return try Data(contentsOf: here.appendingPathComponent("Fixtures/Graph/graph.json"))\n}\nfunc probe(f: String) throws { _ = try load(f) }\n' }],
  ["a String root passed to an XCT-named helper", { [TESTS + "/ProbeA.swift"]: 'func probe(_ ok: Bool, file: String = #filePath) { XCTReadRepo(ok, file: file) }\n' }],
  ['a ".." climb above the repo in a file with no root', { [OTHER]: FILES[OTHER] + 'let f = CalendarOracle.fixtureURL("../../../../../../../x.js")\n' }],
  ["a root parameter a caller passes", { [TESTS + "/ProbeA.swift"]: 'private func load(from testFile: String = #filePath) throws -> Data {\n    let here = URL(fileURLWithPath: testFile).deletingLastPathComponent()\n    return try Data(contentsOf: here.appendingPathComponent("Fixtures/Graph/graph.json"))\n}\nfunc probe() throws { _ = try load(from: "/elsewhere/x.swift") }\n' }],
  ["a root parameter used as a value", { [TESTS + "/ProbeA.swift"]: 'private func load(from testFile: String = #filePath) throws -> Data {\n    let here = URL(fileURLWithPath: testFile).deletingLastPathComponent()\n    return try Data(contentsOf: here.appendingPathComponent("Fixtures/Graph/graph.json"))\n}\nlet loader = load\n' }],
  ["a proven root passed to a helper", { [TESTS + "/ProbeA.swift"]: 'func probe() throws -> Data {\n    let here = URL(fileURLWithPath: #filePath).deletingLastPathComponent()\n    return try readAny(here)\n}\n' }],
  ["a proven root stored by assignment", { [TESTS + "/ProbeA.swift"]: 'final class Probe {\n    var stored: URL?\n    func setUp() {\n        let here = URL(fileURLWithPath: #filePath)\n        stored = here\n    }\n}\n' }],
  ["a mutating climb", { [TESTS + "/ProbeA.swift"]: 'func probe(_ url: URL) -> URL { var up = url; up.deleteLastPathComponent(); return up }\n' }],
  ["a climb through pathComponents", { [OTHER]: FILES[OTHER] + 'func probe(_ url: URL) -> String { url.pathComponents.dropLast(3).joined(separator: "/") }\n' }],
  ['a ".." string joined at run time', { [OTHER]: FILES[OTHER] + 'func probe(_ url: URL) -> URL { url.appendingPathComponent("..").appendingPathComponent("src") }\n' }],
  ["a climb in a file with no root", { [OTHER]: FILES[OTHER] + 'func probe(_ url: URL) -> URL { url.deletingLastPathComponent().deletingLastPathComponent() }\n' }],
  // Attack pass on 5906d979 (attack-5.md), S1-S11. S7 (a ".." read from a fixture file) is a declared residual.
  ["a5-S1 $0 members", { [TESTS + "/ProbeA.swift"]: 'func probe() throws -> Data {\n    let testFile = try #require(Test.current.map { $0.sourceLocation.filePath })\n    let repo = [URL(fileURLWithPath: testFile)].map { $0.deletingLastPathComponent() }[0]\n    return try Data(contentsOf: repo.appendingPathComponent(name))\n}\n' }, /\((?:sourceLocation|filePath|deletingLastPathComponent): /],
  ["a5-S2 a regex literal holding //", { [TESTS + "/ProbeA.swift"]: 'func probe() throws -> Bool {\n    let link = #/https://\\S+/#; let here = URL(fileURLWithPath: #filePath).deletingLastPathComponent(); let js = try String(contentsOf: here.appendingPathComponent(name), encoding: .utf8)\n    return js.contains(link)\n}\n' }, /\(#filePath: /],
  ["a5-S2 a regex literal holding /*", { [TESTS + "/ProbeA.swift"]: 'func trimmed(_ raw: String) -> String { raw.replacing(/^\\/*/, with: "") }\nfunc probe() throws -> Data {\n    let here = URL(fileURLWithPath: #filePath).deletingLastPathComponent()\n    return try Data(contentsOf: here.appendingPathComponent(name))\n}\n' }, /\(#filePath: /],
  ["a5-S2 an unclosed block comment", { [TESTS + "/ProbeA.swift"]: 'func trimmed(_ raw: String) -> String { raw.replacing(#/^/*/#, with: "") } /* \nfunc probe() throws -> Data { try Data(contentsOf: URL(fileURLWithPath: #filePath).appendingPathComponent(name)) }\n' }, /never closes/],
  ["a5-S3 a backtick test name holding /*", { [TESTS + "/ProbeA.swift"]: 'struct ProbeRaw {\n    @Test func `strips leading /* from globs`() {}\n    func probe() throws -> Data {\n        let here = URL(fileURLWithPath: #filePath).deletingLastPathComponent()\n        return try Data(contentsOf: here.appendingPathComponent(name))\n    }\n}\n' }, /\(#filePath: /],
  ["a5-S4 a module helper named like an assertion", { [TESTS + "/ProbeA.swift"]: 'func check(_ name: String, file: StaticString = #filePath, line: UInt = #line) throws { try XCTAssertMatchesServerSource(name, file: file, line: line) }\nfunc XCTAssertMatchesServerSource(_ name: String, file: StaticString, line: UInt) throws { _ = try String(contentsOfFile: "\\(file)" + name) }\n' }, /\(#filePath: /],
  ["a5-S4 a module func shadowing XCTFail", { [TESTS + "/ProbeA.swift"]: 'func check(file: StaticString = #filePath) { XCTFail("x", file: file) }\nfunc XCTFail(_ m: String, file: StaticString) { _ = try? String(contentsOfFile: "\\(file)") }\n' }, /\(#filePath: /],
  ["a5-S5 callAsFunction", { [TESTS + "/ProbeA.swift"]: 'struct ServerSources {\n    func callAsFunction(from testFile: String = #filePath) -> [URL] {\n        let repo = URL(fileURLWithPath: testFile).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()\n        let all = FileManager.default.enumerator(at: repo, includingPropertiesForKeys: nil)\n        return all?.allObjects as? [URL] ?? []\n    }\n}\nfunc probe() -> [URL] { ServerSources()() }\n' }, /callAsFunction/],
  ["a5-S5 an override without the default", { [TESTS + "/ProbeA.swift"]: 'class Reader {\n    func read(from testFile: String = #filePath) throws -> Data {\n        let here = URL(fileURLWithPath: testFile).deletingLastPathComponent()\n        return try Data(contentsOf: here.appendingPathComponent("Fixtures/Graph/graph.json"))\n    }\n}\nfinal class JSReader: Reader {\n    override func read(from testFile: String) throws -> Data { try Data(contentsOf: URL(fileURLWithPath: testFile + name)) }\n}\nfunc probe() throws -> Data { try Reader().read() }\n' }, /subclass can override/],
  ["a5-S6 parentDirectory", { [OTHER]: FILES[OTHER] + 'func probe() throws -> URL {\n    var dir = CalendarOracle.fixtureURL("small.json")\n    for _ in 0..<5 { dir = try #require(dir.resourceValues(forKeys: [.parentDirectoryURLKey]).parentDirectory) }\n    return dir\n}\n' }, /\(parentDirectory/],
  ["a5-S8 a file:// URL", { [OTHER]: FILES[OTHER] + 'let f = URL(string: "file:///Users/jpark/work/parentodoos/functions/src/anchors.js")!\n' }, / functions\/src\/anchors\.js /],
  ["a5-S8 a // inside an absolute path", { [OTHER]: FILES[OTHER] + 'let f = "/Users/jpark/work/parentodoos/functions//src/anchors.js"\n' }, / functions\/src\/anchors\.js /],
  ["a5-S8 a percent-escaped absolute path", { [OTHER]: FILES[OTHER] + 'let f = URL(string: "file:///Users/jpark/work/parentodoos/functions%2Fsrc/anchors.js")!\n' }, / functions\/src\/anchors\.js /],
  ["a5-S9 an XCTIssue file", { [TESTS + "/ProbeA.swift"]: 'class Recording: XCTestCase {\n    var files: [URL] = []\n    override func record(_ issue: XCTIssue) { if let url = issue.sourceCodeContext.location?.fileURL { files.append(url) }; super.record(issue) }\n}\n' }, /\((?:sourceCodeContext|fileURL): /],
  ["a5-S9 Mirror", { [TESTS + "/ProbeA.swift"]: 'func probe() throws -> String {\n    let test = try #require(Test.current)\n    return try #require(Mirror(reflecting: test).descendant("sourceLocation", "_filePath") as? String)\n}\n' }, /\((?:Mirror|descendant): /],
  ["a5-S10 the repo root from the Info.plist", { [TESTS + "/ProbeA.swift"]: 'final class ProbeInfo {\n    func root() -> String { Bundle(for: ProbeInfo.self).object(forInfoDictionaryKey: "RepoRoot") as! String }\n}\n' }, /\(forInfoDictionaryKey: /],
  ["a5-S11 a marker that runs into a [ line", { [TESTS + "/ProbeA.swift"]: 'enum Span {\n    static func folder() -> URL {\n        // replay-path: none (the folder of the test bundle)\n        let dir = Bundle(for: Token.self).bundleURL.deletingLastPathComponent()\n        [URL(fileURLWithPath: #filePath)].forEach { reports.append($0) }\n        return dir\n    }\n    nonisolated(unsafe) static var reports: [URL] = []\n    final class Token {}\n}\n' }, /ProbeA\.swift:6 builds .*\(#filePath: /],
  ["a5 a class member a subclass can override", { [TESTS + "/ProbeA.swift"]: 'class Reader {\n    func read(from testFile: String = #filePath) throws -> Data {\n        let here = URL(fileURLWithPath: testFile).deletingLastPathComponent()\n        return try Data(contentsOf: here.appendingPathComponent("Fixtures/Graph/graph.json"))\n    }\n}\nfunc probe() throws -> Data { try Reader().read() }\n' }, /subclass can override/],
  ["a5 a root parameter no call uses", { [TESTS + "/ProbeA.swift"]: 'private func read(from testFile: String = #filePath) throws -> Data {\n    let here = URL(fileURLWithPath: testFile).deletingLastPathComponent()\n    return try Data(contentsOf: here.appendingPathComponent("Fixtures/Graph/graph.json"))\n}\n' }, /no call of read/],
  // Attack pass on e6626c80 (attack-6.md), S1-S11.
  ["a6-S1 extension Testing.Issue", { [TESTS + "/ProbeA.swift"]: 'func check(_ ok: Bool, sourceLocation: SourceLocation = #_sourceLocation) { if !ok { Issue.record("no", sourceLocation: sourceLocation) } }\nextension Testing.Issue {\n    static func record(_ m: String, sourceLocation: SourceLocation) -> Bool { false }\n}\n' }, /\(#_sourceLocation: /],
  ["a6-S1 a typealias of Issue", { [TESTS + "/ProbeA.swift"]: 'func check(_ ok: Bool, sourceLocation: SourceLocation = #_sourceLocation) { if !ok { Issue.record("no", sourceLocation: sourceLocation) } }\ntypealias Problem = Issue\n' }, /\(#_sourceLocation: /],
  ["a6-S1 a module type named Issue", { [TESTS + "/ProbeA.swift"]: 'func check(_ ok: Bool, sourceLocation: SourceLocation = #_sourceLocation) { if !ok { Issue.record("no", sourceLocation: sourceLocation) } }\nenum Issue { static func record(_ m: String, sourceLocation: SourceLocation) {} }\n' }, /\(#_sourceLocation: /],
  ["a6-S1 a struct named XCTFail", { [TESTS + "/ProbeA.swift"]: 'func check(_ ok: Bool, file: StaticString = #filePath, line: UInt = #line) { if !ok { XCTFail("no", file: file, line: line) } }\nstruct XCTFail { init(_ m: String, file: StaticString, line: UInt) {} }\n' }, /\(#filePath: /],
  ["a6-S2 dump", { [TESTS + "/ProbeA.swift"]: 'func probe() -> String { var text = ""; dump(Test.current, to: &text); return text }\n' }, /\(dump: /],
  ["a6-S2 String(reflecting:)", { [TESTS + "/ProbeA.swift"]: 'func probe() -> String { String(reflecting: Test.current!) }\n' }, /\(reflecting: /],
  ["a6-S3 an inFile: callback", { [TESTS + "/ProbeA.swift"]: 'final class Observer: NSObject, XCTestObservation {\n    func testCase(_ testCase: XCTestCase, didFailWithDescription description: String, inFile path: String?, atLine lineNumber: Int) {}\n}\n' }, /\(inFile: /],
  ["a6-S4 a percent-escaped climb", { [OTHER]: FILES[OTHER] + 'let f = URL(string: "%2E%2E/%2E%2E/%2E%2E/functions/src/anchors.js", relativeTo: CalendarOracle.fixtureURL("small.json"))\n' }, / functions\/src\/anchors\.js /],
  ["a6-S5 an absolute path split after /", { [OTHER]: FILES[OTHER] + 'let f = URL(fileURLWithPath: "/").appendingPathComponent("Users/jpark/work/parentodoos/functions/src/anchors.js")\n' }, / functions\/src\/anchors\.js /],
  ["a6-S5 file:/ with one slash", { [OTHER]: FILES[OTHER] + 'let f = URL(string: "file:/Users/jpark/work/parentodoos/functions/src/anchors.js")\n' }, / functions\/src\/anchors\.js /],
  ["a6-S5 FILE://localhost", { [OTHER]: FILES[OTHER] + 'let f = URL(string: "FILE://localhost/Users/jpark/work/parentodoos/functions/src/anchors.js")\n' }, / functions\/src\/anchors\.js /],
  ["a6-S7 a line that starts with a Korean name", { [TESTS + "/ProbeA.swift"]: 'enum ProbeKorean {\n    nonisolated(unsafe) static var 보고: [URL] = []\n    static func folder() -> URL {\n        // replay-path: none (the folder of the test bundle)\n        let dir = Bundle(for: Token.self).bundleURL.deletingLastPathComponent()\n        보고 = [URL(fileURLWithPath: #filePath)]\n        return dir\n    }\n    final class Token {}\n}\n' }, /ProbeA\.swift:7 builds .*\(#filePath: /],
  ["a6-S8 a marker above a type", { [TESTS + "/ProbeA.swift"]: '// replay-path: none (the folder of the test bundle)\nenum ProbeType {\n    static func folder() -> URL { Bundle(for: Token.self).bundleURL.deletingLastPathComponent() }\n    static func source() -> URL { URL(fileURLWithPath: #filePath) }\n    final class Token {}\n}\n' }, /a marker above a type/],
  ["a6-S9 getcwd", { [TESTS + "/ProbeA.swift"]: 'func probe() -> String { var b = [CChar](repeating: 0, count: 1024); return String(cString: getcwd(&b, b.count)) }\n' }, /\(getcwd: /],
  ["a6-S9 dirname", { [OTHER]: FILES[OTHER] + 'func probe(_ url: URL) -> String { String(cString: dirname(strdup(url.path))) }\n' }, /\(dirname: /],
  ["a6-S10 volumeURLKey", { [OTHER]: FILES[OTHER] + 'func probe(_ url: URL) throws -> URL? { try url.resourceValues(forKeys: [.volumeURLKey]).volume }\n' }, /\(volume/],
  ["a6-S11 override fileprivate", { [TESTS + "/ProbeA.swift"]: 'class SourceReader {\n    fileprivate func load(from testFile: String = #filePath) throws -> Data {\n        let here = URL(fileURLWithPath: testFile).deletingLastPathComponent()\n        return try Data(contentsOf: here.appendingPathComponent("Fixtures/Graph/graph.json"))\n    }\n}\nfinal class Other: SourceReader {\n    override fileprivate func load(from testFile: String) throws -> Data { Data() }\n}\nfunc probe() throws -> Data { let r: SourceReader = Other(); return try r.load() }\n' }, /subclass can override/],
  ["a6-S11 a private declaration above a plain func", { [TESTS + "/ProbeA.swift"]: 'class SourceReader {\n    private let seed = 1\n    func load(from testFile: String = #filePath) throws -> Data {\n        let here = URL(fileURLWithPath: testFile).deletingLastPathComponent()\n        return try Data(contentsOf: here.appendingPathComponent("Fixtures/Graph/graph.json"))\n    }\n}\nfunc probe() throws -> Data { try SourceReader().load() }\n' }, /subclass can override/],
  ["r3 an XCT name from no module", { [TESTS + "/ProbeA.swift"]: 'func check(file: StaticString = #filePath) { XCTRecordPath(file: file) }\n' }, /\(#filePath: /],
  ["r3 callAsFunction called by name and by sugar", { [TESTS + "/ProbeA.swift"]: 'struct Sources {\n    func callAsFunction(from testFile: String = #filePath) throws -> Data {\n        let here = URL(fileURLWithPath: testFile).deletingLastPathComponent()\n        return try Data(contentsOf: here.appendingPathComponent("Fixtures/Graph/graph.json"))\n    }\n}\nfunc probe() throws { _ = try Sources().callAsFunction(); _ = try Sources()() }\n' }, /callAsFunction/],
];

test("every form outside the proven ones that holds a root or climbs is a fault (the round 1-3 corpus)", (t) => {
  const silent = [];
  for (const [why, extra, expected] of CORPUS) {
    const files = { "functions/src/anchors.js": "new\n", ...extra };
    let found = problems(makeRepo(t, { extra: files }));
    // A probe with a marker gets the pin the check asks for, so only what the marker leaves out can fail.
    for (const [file, source] of Object.entries(extra)) {
      const pin = found.map((fault) => fault.startsWith(file + ":") && /\(a file with markers and no pin\)/.test(fault) && /"\/\/ replay-pin: ([0-9a-f]{12})"/.exec(fault)).find(Boolean);
      if (pin) files[file] = "// replay-pin: " + pin[1] + "\n" + source;
    }
    found = problems(makeRepo(t, { extra: files }));
    // A probe with an expected fault must fail on the rule it attacks, not only on another one.
    if (expected ? !found.some((fault) => expected.test(fault)) : found.length === 0) silent.push(why + ": " + (found.join(" | ").slice(0, 300) || "no fault"));
  }
  assert.deepEqual(silent, []);
});

// Review of 9b771a90, findings 5 and 6: the check reads a literal as Swift builds it, and the end of an absolute path names
// the repo path it holds.
test("a path in an escape, a multi-line string or at the end of an absolute path is named", (t) => {
  for (const [why, line] of [
    ["a \\u{2F} escape", 'let f = "functions\\u{2F}src\\u{2F}anchors.js"'],
    ["a multi-line string", 'let f = """\n    functions/src/anchors.js\n    """'],
    ["an absolute path to a checkout", 'let f = "/Users/designer/work/parentodoos/functions/src/anchors.js"'],
    ["an absolute path after a hole", 'let f = "\\(home)/work/parentodoos/functions/src/anchors.js"'],
  ]) {
    const found = problems(makeRepo(t, { extra: { "functions/src/anchors.js": "new\n", [OTHER]: FILES[OTHER] + line + "\n" } }));
    assert.ok(found.some((fault) => fault.includes(" functions/src/anchors.js ")), why + ": " + (found.join("\n") || "no fault"));
  }
});

test("the forms the check proves are no fault, and each names the path it computes", (t) => {
  for (const [why, file, source] of [
    ["a local root read through a literal", DRIVER, FILES[DRIVER]],
    ["a root bound again, tested, read and listed", TESTS + "/ProbeA.swift", 'func probe() throws -> Bool {\n    let here = URL(fileURLWithPath: #filePath)\n        .deletingLastPathComponent()\n        .appendingPathComponent("Fixtures")\n    let graph = here.appending(component: "Graph").standardizedFileURL\n    let all = FileManager.default.enumerator(at: graph, includingPropertiesForKeys: nil)\n    _ = try String(contentsOf: graph.appendingPathComponent("graph.json"), encoding: .utf8)\n    return FileManager.default.fileExists(atPath: graph.path) && all != nil\n}\n'],
    ["URL(filePath:) as the root of a local", TESTS + "/ProbeA.swift", 'func probe() throws -> Data {\n    let here = URL(filePath: #filePath).deletingLastPathComponent()\n    return try Data(contentsOf: here.appendingPathComponent("Fixtures/Graph/graph.json"))\n}\n'],
    ["a private root parameter no call passes", TESTS + "/ProbeA.swift", 'enum Probe {\n    static func use() throws { _ = try Self.load(named: "x") }\n    private static func load(named: String, from testFile: String = #filePath) throws -> Data {\n        let here = URL(fileURLWithPath: testFile).deletingLastPathComponent()\n        return try Data(contentsOf: here.appendingPathComponent("Fixtures/Graph/graph.json"))\n    }\n}\n'],
    ["a SourceLocation and a StaticString passed to assertions", TESTS + "/ProbeA.swift", 'func check(_ ok: Bool, sourceLocation: SourceLocation = #_sourceLocation) {\n    #expect(ok, sourceLocation: sourceLocation)\n    if !ok { Issue.record("no", sourceLocation: sourceLocation) }\n}\nfunc legacy(_ ok: Bool, file: StaticString = #filePath, line: UInt = #line) {\n    XCTAssertTrue(ok, file: file, line: line)\n}\n'],
    ['".." compared, and run-time strings that hold no root', OTHER, FILES[OTHER] + 'let safe = parts.allSatisfy { $0 != ".." && $0 != "." }\nlet doc = "families/\\(id)/todos/\\(todo)"\nlet png = out.appendingPathComponent("\\(name).png")\nlet key = parts.joined(separator: "/")\nlet range = "\\(a)..\\(b)"\nlet parts = "1.12.3".split(separator: ".")\nlet cut = Truncator(limit: 10, marker: "...")\n'],
  ]) {
    assert.deepEqual(problems(makeRepo(t, { extra: { [file]: source } })), [], why);
  }
  const reads = (literal) => problems(makeRepo(t, { extra: { "functions/test/a.json": "{}\n", [TESTS + "/ProbeA.swift"]:
    `func probe() throws -> Data {\n    let here = URL(fileURLWithPath: #filePath).deletingLastPathComponent()\n    return try Data(contentsOf: here.appendingPathComponent("${literal}"))\n}\n` } }));
  assert.match(reads("../../functions/test/a.json").join("\n"), /ProbeA\.swift names functions\/test\/a\.json \(.*\), which the row does not cover/);
  assert.match(runTime(reads("../../functions/test/none.json")).join("\n"), /ProbeA\.swift:2 .*reaches functions\/test\/none\.json, which is no file or folder of the repo/);
  // A root parameter is the path of each caller's file, so a caller in a deeper folder reaches another path.
  const callers = (extra) => runTime(problems(makeRepo(t, { inputs: [...ROW_INPUTS, "parentodo-ios/x.json"], extra: { "parentodo-ios/x.json": "{}\n", ...extra,
    [TESTS + "/ProbeA.swift"]: 'func load(from testFile: String = #filePath) throws -> Data {\n    let here = URL(fileURLWithPath: testFile).deletingLastPathComponent()\n    return try Data(contentsOf: here.appendingPathComponent("../x.json"))\n}\n',
    [TESTS + "/Deep/ProbeB.swift"]: "func probeB() throws { _ = try load() }\n" } })));
  assert.match(callers({}).join("\n"), /ProbeA\.swift:1 .*reaches parentodo-ios\/ParentodoTests\/x\.json, which is no file/);
  assert.deepEqual(callers({ [TESTS + "/x.json"]: "{}\n" }), []);
});

test("a marker names what a form reaches, holds the pin of its file, and fails when stale", (t) => {
  const root = 'func probe() throws -> Data {\n    var dir = URL(fileURLWithPath: #filePath).deletingLastPathComponent()\n    dir.deleteLastPathComponent()\n    return try Data(contentsOf: dir.appendingPathComponent("../functions/src/shift.js"))\n}\n';
  const marked = (claim, body = root) => "// replay-path: " + claim + "\n" + body;
  const run = (source, extra = {}) => problems(makeRepo(t, { extra: { [TESTS + "/ProbeA.swift"]: source, ...extra } }));
  const unpinned = run(marked("functions/src/shift.js"));
  assert.equal(unpinned.length, 1, unpinned.join("\n"));
  assert.match(unpinned[0], /ProbeA\.swift:1 builds a repo path at run time \(a file with markers and no pin\)/);
  const pin = /"\/\/ replay-pin: ([0-9a-f]{12})"/.exec(unpinned[0])[1];
  const pinned = (source) => "// replay-pin: " + pin + "\n" + source;
  assert.deepEqual(run(pinned(marked("functions/src/shift.js"))), [], "a pinned marker");
  assert.deepEqual(run(pinned(marked("functions/src/shift.js").replace("{\n", "{ // a comment\n"))), [], "a comment is not code");
  assert.match(run(pinned(marked("functions/src/shift.js").replace("../functions", "../functions/../functions"))).join("\n"), /code of the file changed since its markers were judged/);
  assert.match(run(pinned(marked("functions/src/shift.js")) + 'let label = "a  b"\n').join("\n"), /code of the file changed/, "a string is code");
  assert.match(run(pinned(marked("functions/src/gone.js"))).join("\n"), /the marker names functions\/src\/gone\.js, which is no file/);
  assert.match(problems(makeRepo(t, { extra: { "docs/x.md": "x\n", [TESTS + "/ProbeA.swift"]: pinned(marked("functions/src/shift.js, docs/x.md")) } })).join("\n"),
    /ProbeA\.swift names docs\/x\.md \(the marker at line 2\), which the row does not cover/);
  assert.match(run(pinned(marked("none"))).join("\n"), /a marker with no path/);
  const dumpMarked = marked("none (a dump folder, written, not read)");
  assert.deepEqual(run("// replay-pin: " + /"\/\/ replay-pin: ([0-9a-f]{12})"/.exec(run(dumpMarked).join("\n"))[1] + "\n" + dumpMarked), []);
  const trailing = run("// replay-pin: " + pin + "\n" + 'func probe(_ url: URL) -> URL { url.deletingLastPathComponent() } // replay-path: none (a bundle folder)\n');
  assert.ok(trailing.every((fault) => /changed since/.test(fault)) && trailing.length === 1, trailing.join("\n"));
  assert.match(run(pinned("// replay-path: none (nothing here)\nfunc idle() {}\n")).join("\n"), /a marker that covers no root or climb/);
  assert.match(run("// replay-pin: " + pin + "\nfunc idle() {}\n").join("\n"), /a pin in a file with no marker/);
  const sameLine = 'let r = URL(fileURLWithPath: #filePath); let s = "// replay-path: none (a string)"\n';
  const sameLinePin = /"\/\/ replay-pin: ([0-9a-f]{12})"/.exec(run(sameLine).join("\n"));
  const stringed = run((sameLinePin ? "// replay-pin: " + sameLinePin[1] + "\n" : "") + sameLine);
  assert.ok(stringed.some((fault) => / builds a repo path at run time \(#filePath/.test(fault)), "a marker inside a string is no marker: " + stringed.join("\n"));
  // A marker covers its declaration and no more: a root on the next line is still a fault.
  const next = 'func probe2() -> URL { URL(fileURLWithPath: #filePath) }\n';
  const after = run(pinned(marked("functions/src/shift.js") + next));
  assert.ok(after.some((fault) => /ProbeA\.swift:8 builds a repo path at run time \(#filePath/.test(fault)), "a root after the marked member: " + after.join("\n"));
  // Attack pass on e6626c80, S6: a regex literal and the marker's claim are in the pin.
  const regexed = (regex, claim = "functions/src/shift.js") => marked(claim, root.replace("return try", 'let cut = "x".replacing(' + regex + ', with: "")\n    return try'));
  const regexPin = /"\/\/ replay-pin: ([0-9a-f]{12})"/.exec(run(regexed("#/[^/]+$/#")).join("\n"))[1];
  assert.deepEqual(run("// replay-pin: " + regexPin + "\n" + regexed("#/[^/]+$/#")), []);
  assert.match(run("// replay-pin: " + regexPin + "\n" + regexed("#/parentodo-ios\\/.*$/#")).join("\n"), /code of the file changed/, "a regex is code");
  assert.match(run("// replay-pin: " + regexPin + "\n" + regexed("#/[^/]+$/#", "functions/src")).join("\n"), /code of the file changed/, "a claim is in the pin");
  const lone = "// replay-path: none (a bundle folder)\nfunc probe(_ url: URL) -> URL { url.deletingLastPathComponent() }\n";
  const pinLone = /"\/\/ replay-pin: ([0-9a-f]{12})"/.exec(run(lone + 'let label = "a b"\n')[0])[1];
  assert.deepEqual(run("// replay-pin: " + pinLone + "\n" + lone + 'let label = "a b"\n'), []);
  assert.match(run("// replay-pin: " + pinLone + "\n" + lone + 'let label = "a  b"\n').join("\n"), /code of the file changed/, "a space inside a string is code");
});

// Attack pass on d22611be, finding S7: Swift block comments nest, and a quote inside one must not start a string.
test("a quote inside a nested block comment hides no path", (t) => {
  const line = '/* old: /* see */ the "x */\nlet c = "../../functions/src/anchors.js"\nlet d = "y"\n';
  const found = problems(makeRepo(t, { extra: { "functions/src/anchors.js": "new\n", [DRIVER]: FILES[DRIVER] + line } }));
  assert.ok(found.some((fault) => fault.includes(" functions/src/anchors.js ")), found.join("\n") || "no fault");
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
