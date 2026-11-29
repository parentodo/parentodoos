const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { sealedEnv } = require("../build/lib/test-env");
const { spawnSync } = require("node:child_process");
const test = require("node:test");
const { classify, GATES } = require("./diff-risk");
const { checkStaged, checkPush } = require("./merge-gate");

// checkPush reads the push target from the environment; a test run inside a pre-push hook must not inherit one.
delete process.env.PARENTODO_PUSH_REF;
delete process.env.PARENTODO_PUSH_BASE;

function git(cwd, ...args) {
  const result = spawnSync("git", args, { cwd, encoding: "utf8" });
  assert.equal(result.status, 0, "git " + args.join(" ") + "\n" + result.stderr);
  return result.stdout.trim();
}

function put(repo, rel, text) {
  fs.mkdirSync(path.dirname(path.join(repo, rel)), { recursive: true });
  fs.writeFileSync(path.join(repo, rel), text);
}

const here = (...parts) => path.join(__dirname, ...parts);
const GATE = { "scripts/verify/merge-gate.js": here("merge-gate.js"), "scripts/verify/lib/changed-paths.js": here("lib", "changed-paths.js") };

// dev/build (carrying the gate) with an upstream, and a lane that changes the given files. base: extra files of the
// first commit, as {path in the repo: absolute path of the source}, copied with their executable bit.
function repoWithLane(files, base = GATE, links = {}) {
  const tmp = fs.mkdtempSync(path.join(os.tmpdir(), "merge-gate-"));
  const origin = path.join(tmp, "origin.git");
  const repo = path.join(tmp, "repo");
  git(tmp, "init", "-q", "--bare", origin);
  git(tmp, "init", "-q", "-b", "dev/build", repo);
  git(repo, "config", "user.email", "t@example.com");
  git(repo, "config", "user.name", "T");
  put(repo, "README.md", "x\n");
  for (const [rel, from] of Object.entries(base)) {
    put(repo, rel, fs.readFileSync(from));
    fs.chmodSync(path.join(repo, rel), fs.statSync(from).mode & 0o777);
  }
  for (const [rel, target] of Object.entries(links)) {
    fs.mkdirSync(path.dirname(path.join(repo, rel)), { recursive: true });
    fs.symlinkSync(target, path.join(repo, rel));
  }
  git(repo, "add", ".");
  git(repo, "commit", "-qm", "base");
  git(repo, "remote", "add", "origin", origin);
  git(repo, "push", "-q", "-u", "origin", "dev/build");
  git(repo, "checkout", "-qb", "lane");
  for (const rel of files) put(repo, rel, "change\n");
  git(repo, "add", ".");
  git(repo, "commit", "-qm", "lane change");
  git(repo, "checkout", "-q", "dev/build");
  return repo;
}

test("classifies 464e54c0 (a11y fix that also deleted three UI suites) as full, not design", () => {
  const files = [
    "parentodo-ios/Parentodo/Sources/Views/Main/MainTabView.swift",
    "parentodo-ios/Parentodo/Sources/Views/Main/TodoItemRowFigma.swift",
    "parentodo-ios/ParentodoUITests/HomeTodoExpansionUITests.swift",
    "parentodo-ios/ParentodoUITests/LoginOnboardingUITests.swift",
    "parentodo-ios/ParentodoUITests/TodoLifecycleUITests.swift",
  ];
  const result = classify(files);
  assert.equal(result.tier, "full");
  assert.match(result.reasons[0], /ParentodoUITests\/HomeTodoExpansionUITests\.swift: logic/);
});

test("classifies design-system-only commits d57bed64 and 2b7ea826 as design", () => {
  assert.equal(classify(["parentodo-ios/Parentodo/Sources/DesignSystem/Components/BottomSheet.swift"]).tier, "design");
  assert.equal(classify(["parentodo-ios/Parentodo/Sources/DesignSystem/Components/FeltPrewarm.swift"]).tier, "design");
  assert.equal(classify(["tokens/tokens.json", "parentodo-ios/Parentodo/Resources/Localizable.xcstrings", "parentodo-ios/ParentodoTests/RenderTests/HomeRenderTests.swift", "parentodo-ios/ParentodoTests/DSMetricTests.swift", "docs/figma-sync/home.md"]).tier, "design");
});

test("policy, server and config never count as design or docs", () => {
  for (const file of ["parentodo-ios/Parentodo/Sources/Views/AGENTS.md", "docs/agents/domain.md", ".claude/settings.json", "functions/src/index.js", "parentodo-ios/firestore.rules", "parentodo-ios/project.yml", "parentodo-ios/Parentodo/Sources/Store/FamilyDataStore.swift"]) {
    assert.equal(classify([file]).tier, "full", file);
  }
  assert.equal(classify(["docs/plans/x.md"]).tier, "docs");
});

// Review r2 of 09ace64d: Sources/Views/Z.swift -> docs/research/z.md makes z.md app source, so an edit of z.md needs
// the gate of the link's path. Without the links, the same edit is docs.
const VIEWS_LINK = { rel: "parentodo-ios/Parentodo/Sources/Views/Z.swift", target: "../../../../docs/research/z.md" };

test("a file a symlink points at gets the tier of the link's path, through chains and linked folders", () => {
  assert.equal(classify(["docs/research/z.md"]).tier, "docs");
  assert.equal(classify(["docs/research/z.md"], [VIEWS_LINK]).tier, "design");
  const chain = classify(["docs/research/z.md"], [VIEWS_LINK, { rel: "parentodo-ios/Parentodo/Sources/Store/A.swift", target: "../Views/Z.swift" }]);
  assert.equal(chain.tier, "full");
  assert.deepEqual(chain.reasons, ["docs/research/z.md: logic, server, rules, scripts or configuration (read as parentodo-ios/Parentodo/Sources/Store/A.swift through a symlink)"]);
  assert.equal(classify(["docs/shared/B.swift"], [{ rel: "parentodo-ios/Parentodo/Sources/Shared", target: "../../../docs/shared" }]).tier, "full");
  assert.equal(classify(["docs/plans/x.md"], [VIEWS_LINK, { rel: "CLAUDE.md", target: "AGENTS.md" }]).tier, "docs");
});

// Pre-review attack 3 on 09787d63: link text that the OS resolves to the changed file but that is spelled otherwise,
// loops, and an absolute target.
const UIT = "parentodo-ios/ParentodoUITests";
test("a symlink's target is resolved as the OS does: a trailing slash, .. after a linked folder, a link on the way", () => {
  assert.equal(classify(["docs/uit/X.swift"], [{ rel: UIT, target: "../docs/uit/" }]).tier, "full");
  const hop = [{ rel: "docs/hop", target: "a/b" }, { rel: UIT, target: "../docs/hop/../real" }];
  assert.equal(classify(["docs/a/real/X.swift"], hop).tier, "full", "docs/hop/.. is docs/a");
  assert.equal(classify(["docs/real/X.swift"], hop).tier, "docs");
  assert.equal(classify(["docs/ui/X.swift"], [{ rel: "docs/L", target: "." }, { rel: UIT, target: "../docs/L/L/ui" }]).tier, "full");
  assert.equal(classify(["docs/x.md"], [{ rel: "Z.swift", target: "/docs/x.md" }]).tier, "docs", "an absolute target is no repo path");
  const nested = [{ rel: "docs/pub/Shared", target: "../shared" }, { rel: UIT, target: "../docs/pub" }];
  assert.equal(classify(["docs/shared/x.swift"], nested).tier, "full", "UITests/Shared/x.swift is docs/pub/Shared/x.swift, which is docs/shared/x.swift");
});

test("link loops end: a few loop links give their own tier, too many paths give the full tier", () => {
  const loops = (n) => Array.from({ length: n }, (_, i) => ({ rel: "docs/L" + i, target: "." }));
  assert.equal(classify(["docs/x.md"], loops(3)).tier, "docs");
  assert.equal(classify(["docs/x.md"], [{ rel: "docs/A", target: "B" }, { rel: "docs/B", target: "A" }, { rel: UIT, target: "../docs/A" }]).tier, "docs");
  const many = classify(["docs/x.md"], loops(12));
  assert.equal(many.tier, "full");
  assert.match(many.reasons[0], /^docs\/x\.md: symlinks show it at more than \d+ paths/);
});

// The lead's selection gap: a merge that changed only schedule-shift-rules.md got the docs tier, so no gate ran, while
// four calendar oracle suites that pin its SHA-256 failed on the merged tree.
test("schedule-shift-rules.md, which the calendar oracle tests read, classifies full on this tree, not docs", () => {
  const result = classify(["docs/policies/domain/schedule-shift-rules.md"], [], { cwd: path.resolve(__dirname, "../.."), tree: "HEAD" });
  assert.equal(result.tier, "full");
  assert.match(result.reasons[0], /^docs\/policies\/domain\/schedule-shift-rules\.md: read by a test: functions\/test\/calendar-oracle/);
});

function treeOf(files) {
  const repo = fs.mkdtempSync(path.join(os.tmpdir(), "diff-risk-reads-"));
  git(repo, "init", "-q");
  for (const [rel, text] of Object.entries(files)) put(repo, rel, text);
  git(repo, "add", ".");
  git(repo, "-c", "user.email=t@example.com", "-c", "user.name=T", "commit", "-qm", "base");
  return { cwd: repo, tree: git(repo, "rev-parse", "HEAD^{tree}") };
}

// Each doc is named by one source alone, so a classifier that drops any one source leaves that doc in the docs tier.
const READ_SOURCES = {
  "scripts/verify/functions-test-deps.txt": "# header\nfunctions/test/a.test.js\tdocs/deps/file.md\nfunctions/test/b.test.js\tdocs/deps-dir/\n",
  "scripts/build/replay-suites.txt": "# in=docs/commented/out.md\nReplayRow seconds=1 \\\n  in=parentodo-ios/Parentodo in=docs/replay/one.md\n",
  "scripts/build/render-suites.txt": "group render\nRenderRow seconds=1 in=docs/render/\n",
  "functions/test/calendar-oracle/oracle.js": 'path.join(ROOT, "docs", "policies", "domain", "oracle-named.md");\n',
  "parentodo-ios/ParentodoTests/PinTests.swift": 'let url = root.appendingPathComponent("docs/a/swift-named.md")\n',
  "parentodo-ios/ParentodoUITests/ShotUITests.swift": 'let name = "uitest-named.md"\n',
  "scripts/tools/calendar-oracle/run.py": 'os.path.join(root, "docs", "python-named.md")\n',
  "scripts/verify/some.test.js": 'const doc = "script-test-named.md";\n',
  "scripts/verify/some.js": 'const doc = "unread.md";\n',
  "functions/src/index.js": 'const doc = "unread.md";\n',
};

test("a doc that a test reads is full: a functions-test-deps.txt path or folder, a suite in= path or folder, a test source that names its file", () => {
  const at = treeOf(READ_SOURCES);
  const expected = {
    "docs/deps/file.md": "functions/test/a.test.js",
    "docs/deps-dir/sub/x.md": "functions/test/b.test.js",
    "docs/replay/one.md": "scripts/build/replay-suites.txt row ReplayRow",
    "docs/render/screens/home.md": "scripts/build/render-suites.txt row RenderRow",
    "docs/policies/domain/oracle-named.md": "functions/test/calendar-oracle/oracle.js",
    "docs/a/swift-named.md": "parentodo-ios/ParentodoTests/PinTests.swift",
    "docs/c/uitest-named.md": "parentodo-ios/ParentodoUITests/ShotUITests.swift",
    "docs/python-named.md": "scripts/tools/calendar-oracle/run.py",
    "docs/script-test-named.md": "scripts/verify/some.test.js",
  };
  for (const [doc, reader] of Object.entries(expected)) {
    assert.deepEqual(classify([doc], [], at).reasons, [doc + ": read by a test: " + reader], doc);
  }
  const all = classify([...Object.keys(expected), "docs/plans/unread.md"], [], at);
  assert.equal(all.tier, "full");
  assert.equal(all.reasons.length, Object.keys(expected).length, "one landing classifies every doc at once");
  for (const doc of ["docs/plans/unread.md", "docs/commented/out.md", "docs/deps-dir.md", "docs/replay/one.md.orig"]) {
    assert.equal(classify([doc], [], at).tier, "docs", doc + " is named by no test, only by non-test sources or a comment");
  }
  const untraced = treeOf({ "scripts/verify/functions-test-deps.txt": "functions/test/a.test.js\t*\n" });
  assert.equal(classify(["docs/plans/unread.md"], [], untraced).tier, "full", "a test whose reads cannot be traced may read any doc");
  const linked = classify(["docs/real.md"], [{ rel: "docs/deps/file.md", target: "../real.md" }], at);
  assert.deepEqual(linked.reasons, ["docs/real.md: read by a test: functions/test/a.test.js (read as docs/deps/file.md through a symlink)"]);
});

test("a doc stays docs when the tree has none of the read sources, and is full when they cannot be read", () => {
  assert.equal(classify(["docs/plans/x.md"], [], treeOf({ "README.md": "x\n" })).tier, "docs");
  const malformed = classify(["docs/plans/x.md"], [], treeOf({ "scripts/verify/functions-test-deps.txt": "functions/test/a.test.js docs/y.md\n" }));
  assert.equal(malformed.tier, "full");
  assert.match(malformed.reasons[0], /^docs\/plans\/x\.md: the files that say which tests read it could not be read \(/);
  const missingTree = classify(["docs/plans/x.md"], [], { cwd: treeOf({ "README.md": "x\n" }).cwd, tree: "0".repeat(40) });
  assert.equal(missingTree.tier, "full");
});

test("the merge gate, its plan and diff-risk.js judge a doc that a test reads as full", () => {
  const source = path.join(fs.mkdtempSync(path.join(os.tmpdir(), "diff-risk-src-")), "a.test.js");
  fs.writeFileSync(source, 'require("node:fs").readFileSync("docs/policies/domain/rules.md");\n');
  const repo = repoWithLane(["docs/policies/domain/rules.md"], { ...GATE, "scripts/verify/diff-risk.js": here("diff-risk.js"), "functions/test/a.test.js": source });
  const node = (...args) => spawnSync("node", args, { cwd: repo, encoding: "utf8" });
  const range = node("scripts/verify/diff-risk.js", "--range", "dev/build..lane").stdout;
  assert.match(range, /^DIFF-RISK tier=full files=1$/m);
  assert.match(range, /needs the full gate: docs\/policies\/domain\/rules\.md: read by a test: functions\/test\/a\.test\.js$/m);
  const fromSub = (...args) => spawnSync("node", args, { cwd: path.join(repo, "functions"), encoding: "utf8" }).stdout;
  assert.match(fromSub("../scripts/verify/diff-risk.js", "--range", "dev/build..lane"), /^DIFF-RISK tier=full files=1$/m, "run from a subfolder");
  git(repo, "checkout", "-q", "lane");
  assert.match(node("scripts/verify/merge-gate.js", "--plan", "dev/build").stdout, /^TIER=full$/m);
  assert.match(fromSub("../scripts/verify/merge-gate.js", "--plan", "dev/build"), /^TIER=full$/m, "--plan from a subfolder");
  git(repo, "checkout", "-q", "dev/build");
  git(repo, "merge", "-q", "--no-ff", "--no-commit", "lane");
  assert.match(checkStaged(repo)[0] || "", /^MERGE-GATE: this merge into dev\/build changes read by a test: functions\/test\/a\.test\.js \(docs\/policies\/domain\/rules\.md\), and no full gate passed/);
  git(repo, "commit", "-qm", "Merge lane");
  assert.match(checkPush(repo)[0] || "", /^MERGE-GATE: merge \w+ into dev\/build changes read by a test: functions\/test\/a\.test\.js/);
  git(repo, "update-ref", "refs/gates/full/" + git(repo, "rev-parse", "HEAD^{tree}"), "HEAD");
  assert.deepEqual(checkPush(repo), []);
});

// Nine README.md files and two Guide.md share a basename, so a test that names only "README.md" names none of them.
test("a basename several tracked files share counts only with its parent folder; a unique basename counts alone", () => {
  const shared = { "docs/README.md": "x\n", "docs/guides/README.md": "x\n", "docs/policies/domain/only-one.md": "x\n" };
  const bare = treeOf({ ...shared, "scripts/verify/a.test.js": 'read("README.md"); read("only-one.md");\n' });
  assert.equal(classify(["docs/README.md"], [], bare).tier, "docs", "bare README.md names neither");
  assert.equal(classify(["docs/guides/README.md"], [], bare).tier, "docs", "bare README.md names neither");
  assert.deepEqual(classify(["docs/policies/domain/only-one.md"], [], bare).reasons, ["docs/policies/domain/only-one.md: read by a test: scripts/verify/a.test.js"]);
  for (const named of ["guides/README.md", "docs/guides/README.md"]) {
    const at = treeOf({ ...shared, "scripts/verify/a.test.js": "read(" + JSON.stringify(named) + ");\n" });
    assert.deepEqual(classify(["docs/guides/README.md"], [], at).reasons, ["docs/guides/README.md: read by a test: scripts/verify/a.test.js"], named);
    assert.equal(classify(["docs/README.md"], [], at).tier, "docs", named + " does not name docs/README.md");
  }
});

test("diff-risk.js --paths classifies the list alone, also outside a repo", () => {
  const out = spawnSync("node", [here("diff-risk.js"), "--paths", "docs/x.md"], { cwd: os.tmpdir(), encoding: "utf8" });
  assert.equal(out.status, 0, out.stderr);
  assert.match(out.stdout, /^DIFF-RISK tier=docs files=1$/m);
});

test("the merge gate, its plan and diff-risk.js give an edit of a symlink's target the link's tier", () => {
  const repo = repoWithLane(["docs/research/z.md"], { ...GATE, "scripts/verify/diff-risk.js": here("diff-risk.js") }, { [VIEWS_LINK.rel]: VIEWS_LINK.target });
  const node = (...args) => spawnSync("node", args, { cwd: repo, encoding: "utf8" });
  assert.match(node("scripts/verify/diff-risk.js", "--range", "dev/build..lane").stdout, /^DIFF-RISK tier=design files=1$/m);
  const fromSub = (...args) => spawnSync("node", args, { cwd: path.join(repo, "parentodo-ios"), encoding: "utf8" }).stdout;
  assert.match(fromSub("../scripts/verify/diff-risk.js", "--range", "dev/build..lane"), /^DIFF-RISK tier=design files=1$/m, "run from a subfolder");
  git(repo, "checkout", "-q", "lane");
  assert.match(node("scripts/verify/merge-gate.js", "--plan", "dev/build").stdout, /^TIER=design$/m);
  assert.match(fromSub("../scripts/verify/merge-gate.js", "--plan", "dev/build"), /^TIER=design$/m, "--plan from a subfolder");
  git(repo, "checkout", "-q", "dev/build");
  git(repo, "merge", "-q", "--no-ff", "--no-commit", "lane");
  assert.match(checkStaged(repo)[0] || "", /^MERGE-GATE: this merge into dev\/build changes only design files, and no design gate passed/);
  git(repo, "commit", "-qm", "Merge lane");
  assert.match(checkPush(repo)[0] || "", /^MERGE-GATE: merge \w+ into dev\/build changes only design files/);
  git(repo, "update-ref", "refs/gates/design/" + git(repo, "rev-parse", "HEAD^{tree}"), "HEAD");
  assert.deepEqual(checkPush(repo), []);
});

test("refuses a pushed logic merge with no full gate, and accepts it once the tree is stamped", () => {
  const repo = repoWithLane(["functions/src/index.js"]);
  git(repo, "merge", "-q", "--no-ff", "--no-verify", "-m", "Merge lane", "lane");
  const [violation] = checkPush(repo);
  assert.match(violation, /^MERGE-GATE: merge \w+ into dev\/build changes logic, server, rules, scripts or configuration \(functions\/src\/index\.js\), and no full gate passed on this exact tree \w+ at functions\/src\/index\.js:1\. Fix: .*run-merge-gate\.sh/);
  git(repo, "update-ref", "refs/gates/design/" + git(repo, "rev-parse", "HEAD^{tree}"), "HEAD");
  assert.equal(checkPush(repo).length, 1, "a design stamp does not cover a full-tier merge");
  git(repo, "update-ref", "refs/gates/full/" + git(repo, "rev-parse", "HEAD^{tree}"), "HEAD");
  assert.deepEqual(checkPush(repo), []);
});

test("a design-only merge needs only the design gate", () => {
  const repo = repoWithLane(["parentodo-ios/Parentodo/Sources/DesignSystem/Components/BottomSheet.swift"]);
  git(repo, "merge", "-q", "--no-ff", "--no-verify", "-m", "Merge lane", "lane");
  assert.match(checkPush(repo)[0], /changes only design files, and no design gate passed/);
  git(repo, "update-ref", "refs/gates/design/" + git(repo, "rev-parse", "HEAD^{tree}"), "HEAD");
  assert.deepEqual(checkPush(repo), []);
});

test("checks a merge being concluded on dev/build, and ignores lane branches and docs", () => {
  const repo = repoWithLane(["scripts/x.sh"]);
  git(repo, "merge", "-q", "--no-ff", "--no-commit", "lane");
  assert.match(checkStaged(repo)[0], /this merge into dev\/build changes .* \(scripts\/x\.sh\)/);
  git(repo, "merge", "--abort");
  git(repo, "checkout", "-q", "lane");
  assert.deepEqual(checkStaged(repo), []);
  assert.deepEqual(checkPush(repo), []);
  const docs = repoWithLane(["docs/plans/x.md"]);
  git(docs, "merge", "-q", "--no-ff", "--no-verify", "-m", "Merge lane", "lane");
  assert.deepEqual(checkPush(docs), []);
});

// A second clone pushes a logic change to origin dev/build; the local dev/build has its own commit.
function repoBehindOrigin(remoteFile) {
  const repo = repoWithLane(["docs/plans/local.md"]);
  git(repo, "merge", "-q", "--no-ff", "--no-verify", "-m", "Merge lane", "lane");
  const origin = git(repo, "remote", "get-url", "origin");
  const other = path.join(path.dirname(repo), "other");
  git(path.dirname(repo), "clone", "-q", "-b", "dev/build", origin, other);
  git(other, "config", "user.email", "o@example.com");
  git(other, "config", "user.name", "O");
  put(other, remoteFile, "remote change\n");
  git(other, "add", ".");
  git(other, "commit", "-qm", "remote logic change");
  git(other, "push", "-q", "origin", "dev/build");
  return repo;
}

test("a pull of origin dev/build is not a lane merge: staged and push both pass (review r1 finding 5)", () => {
  const repo = repoBehindOrigin("functions/src/remote.js");
  git(repo, "pull", "-q", "--no-rebase", "--no-commit", "--no-verify", "origin", "dev/build");
  assert.deepEqual(checkStaged(repo), []);
  git(repo, "commit", "-q", "--no-verify", "-m", "Merge origin dev/build");
  assert.deepEqual(checkPush(repo), []);
});

test("a lane that contains origin dev/build plus one logic commit is still gated", () => {
  const repo = repoBehindOrigin("functions/src/remote.js");
  git(repo, "fetch", "-q", "origin");
  git(repo, "checkout", "-q", "-b", "lane2", "origin/dev/build");
  put(repo, "functions/src/lane2.js", "lane change\n");
  git(repo, "add", ".");
  git(repo, "commit", "-qm", "lane2 logic");
  git(repo, "checkout", "-q", "dev/build");
  git(repo, "merge", "-q", "--no-ff", "--no-commit", "lane2");
  assert.match(checkStaged(repo)[0] || "", /^MERGE-GATE: this merge into dev\/build/);
  git(repo, "commit", "-q", "--no-verify", "-m", "Merge lane2");
  assert.equal(checkPush(repo).length, 1);
});

test("a pull without an origin dev/build ref fails closed", () => {
  const repo = repoWithLane(["functions/src/index.js"]);
  git(repo, "branch", "--unset-upstream");
  git(repo, "update-ref", "-d", "refs/remotes/origin/dev/build");
  git(repo, "merge", "-q", "--no-ff", "--no-commit", "lane");
  assert.equal(checkStaged(repo).length, 1);
});

const GATE_TOOLING = {
  ...GATE,
  "scripts/verify/diff-risk.js": here("diff-risk.js"),
  "scripts/verify/run-checks.sh": here("run-checks.sh"),
  "scripts/verify/checks.d/74-merge-gate.sh": here("checks.d", "74-merge-gate.sh"),
};

test("a pushed unstamped logic merge fails run-checks.sh --commit, the pre-push path, in its detached snapshot", () => {
  const repo = repoWithLane(["functions/src/index.js"], GATE_TOOLING);
  git(repo, "merge", "-q", "--no-ff", "-m", "Merge lane", "lane");
  const run = () => spawnSync("scripts/verify/run-checks.sh", ["--commit", "HEAD"], { cwd: repo, encoding: "utf8" });
  const refused = run();
  assert.equal(refused.status, 1, refused.stdout + refused.stderr);
  assert.match(refused.stderr, /^MERGE-GATE: merge \w+ into dev\/build changes .*functions\/src\/index\.js.* Fix: .*run-merge-gate\.sh/m);
  git(repo, "update-ref", "refs/gates/full/" + git(repo, "rev-parse", "HEAD^{tree}"), "HEAD");
  const passed = run();
  assert.equal(passed.status, 0, passed.stdout + passed.stderr);
  git(repo, "checkout", "-q", "lane");
  const lane = spawnSync("scripts/verify/run-checks.sh", ["--commit", "lane"], { cwd: repo, encoding: "utf8" });
  assert.equal(lane.status, 0, "a lane branch push is not a dev/build push: " + lane.stderr);
});

test("a fast-forward landing of an unstamped lane is refused, also when its last commit is docs", () => {
  const repo = repoWithLane(["functions/src/index.js"]);
  git(repo, "checkout", "-q", "lane");
  put(repo, "docs/plans/x.md", "notes\n");
  git(repo, "add", ".");
  git(repo, "commit", "-qm", "docs after the logic");
  git(repo, "checkout", "-q", "dev/build");
  git(repo, "merge", "-q", "--ff-only", "lane");
  const [violation] = checkPush(repo);
  assert.match(violation || "", /^MERGE-GATE: commits on dev\/build that came in without a merge .* \(functions\/src\/index\.js\)/);
  git(repo, "update-ref", "refs/gates/full/" + git(repo, "rev-parse", "HEAD^{tree}"), "HEAD");
  assert.deepEqual(checkPush(repo), []);
});

test("git merge into dev/build is refused by the pre-merge-commit hook until the merged tree has a gate stamp", () => {
  const repo = repoWithLane(["functions/src/index.js"], {
    ...GATE_TOOLING,
    "scripts/build/git-hooks/pre-merge-commit": here("..", "build", "git-hooks", "pre-merge-commit"),
  });
  put(repo, "scripts/review/review-receipt.sh", "exit 0\n");
  git(repo, "config", "core.hooksPath", "scripts/build/git-hooks");
  const before = git(repo, "rev-parse", "HEAD");
  const refused = spawnSync("git", ["merge", "--no-ff", "-m", "Merge lane", "lane"], { cwd: repo, encoding: "utf8" });
  assert.notEqual(refused.status, 0, "the merge went through");
  assert.match(refused.stderr, /^MERGE-GATE: this merge into dev\/build changes .*functions\/src\/index\.js/m);
  git(repo, "merge", "--abort");
  assert.equal(git(repo, "rev-parse", "HEAD"), before);
  git(repo, "update-ref", "refs/gates/full/" + git(repo, "merge-tree", "--write-tree", "dev/build", "lane"), "HEAD");
  const merged = spawnSync("git", ["merge", "--no-ff", "-m", "Merge lane", "lane"], { cwd: repo, encoding: "utf8" });
  assert.equal(merged.status, 0, merged.stderr);
});

test("pushing a dev/build whose older landings predate the gate judges only merges made on top of the gate", () => {
  const repo = repoWithLane(["functions/src/index.js"], {});
  git(repo, "merge", "-q", "--no-ff", "--no-verify", "-m", "Merge lane before the gate", "lane");
  git(repo, "checkout", "-q", "-b", "gate-lane");
  put(repo, "scripts/verify/merge-gate.js", fs.readFileSync(here("merge-gate.js")));
  put(repo, "scripts/verify/lib/changed-paths.js", fs.readFileSync(here("lib", "changed-paths.js")));
  git(repo, "add", ".");
  git(repo, "commit", "-qm", "add the gate");
  git(repo, "checkout", "-q", "dev/build");
  git(repo, "merge", "-q", "--no-ff", "--no-verify", "-m", "Merge the gate lane", "gate-lane");
  assert.deepEqual(checkPush(repo), [], "the landing of the gate itself and the merges before it are not judged");
  git(repo, "checkout", "-q", "-b", "lane3");
  put(repo, "functions/src/after.js", "after the gate\n");
  git(repo, "add", ".");
  git(repo, "commit", "-qm", "logic after the gate");
  git(repo, "checkout", "-q", "dev/build");
  git(repo, "merge", "-q", "--no-ff", "--no-verify", "-m", "Merge lane3", "lane3");
  const violations = checkPush(repo);
  assert.equal(violations.length, 1, violations.join("\n"));
  assert.match(violations[0], /^MERGE-GATE: merge \w+ into dev\/build changes .*functions\/src\/after\.js/);
});

test("a direct docs or tests commit on dev/build needs no gate; a direct logic commit does", () => {
  const repo = repoWithLane(["docs/plans/x.md"], {
    ...GATE,
    "scripts/review/review-receipt.sh": here("..", "review", "review-receipt.sh"),
    ...Object.fromEntries(fs.readdirSync(here("..", "review", "lib")).map((f) => ["scripts/review/lib/" + f, here("..", "review", "lib", f)])),
    "scripts/verify/check-split-equivalence.js": here("check-split-equivalence.js"),
    "scripts/verify/check-pinned-test-values.js": here("check-pinned-test-values.js"),
  });
  put(repo, "scripts/verify/x.test.js", "test only\n");
  put(repo, "functions/test/y.test.js", "test only\n");
  git(repo, "add", ".");
  git(repo, "commit", "-qm", "direct tests");
  assert.deepEqual(checkPush(repo), []);
  put(repo, "functions/src/direct.js", "logic\n");
  git(repo, "add", ".");
  git(repo, "commit", "-qm", "direct logic");
  assert.match(checkPush(repo)[0] || "", /^MERGE-GATE: commits on dev\/build that came in without a merge .*functions\/src\/direct\.js/);
});

test("a dev/build that does not carry the gate (another repo's hooks) is not judged", () => {
  const repo = repoWithLane(["functions/src/index.js"], {});
  git(repo, "merge", "-q", "--no-ff", "--no-commit", "lane");
  assert.deepEqual(checkStaged(repo), []);
  git(repo, "commit", "-q", "--no-verify", "-m", "Merge lane");
  assert.deepEqual(checkPush(repo), []);
});

// The full gate's script tests run in local-build's preflight, check_script_tests, not in a GATES.full row of their own
// (gate-coverage.test.js checks that the gate runs it).
test("the full gate's script-test step runs tests two folders deep under bash -c (review r1 nit 6)", () => {
  const step = [
    "set -euo pipefail",
    "info() { :; }; ok() { :; }; warn() { :; }; err() { :; }",
    'record() { echo "record: $*"; }',
    "source " + JSON.stringify(here("preflight", "checks-scripts.sh")),
    "check_script_tests",
  ].join("\n");
  const tmp = fs.mkdtempSync(path.join(os.tmpdir(), "gate-glob-"));
  const marker = (name) => "require('node:fs').writeFileSync(require('node:path').join(" + JSON.stringify(tmp) + ", " + JSON.stringify(name) + "), 'ran');\n";
  put(tmp, "scripts/top.test.js", marker("top"));
  put(tmp, "scripts/a/shallow.test.js", marker("shallow"));
  put(tmp, "scripts/a/b/deep.test.js", marker("deep"));
  const env = sealedEnv({ REPO_TOPLEVEL: tmp, PARENTODO_SCRIPT_TESTS_STAMP: path.join(tmp, "stamp") });
  const run = spawnSync("bash", ["-c", step], { cwd: tmp, encoding: "utf8", env });
  assert.equal(run.status, 0, run.stdout + run.stderr);
  assert.match(run.stdout, /record: script_tests warn true false 3 script test files pass/);
  for (const name of ["top", "shallow", "deep"]) assert.ok(fs.existsSync(path.join(tmp, name)), name + " test did not run: " + step);
});

// review r2 blocker: a lane worktree cannot check out dev/build, so "git push origin HEAD:dev/build" is how an agent lands.
test("pre-push refuses an unstamped lane pushed as HEAD:dev/build from a worktree, a detached HEAD or another branch", () => {
  const stub = path.join(fs.mkdtempSync(path.join(os.tmpdir(), "receipt-stub-")), "check-review-receipts.sh");
  fs.writeFileSync(stub, "exit 0\n");
  const repo = repoWithLane(["functions/src/index.js"], {
    ...GATE_TOOLING,
    "scripts/build/git-hooks/pre-push": here("..", "build", "git-hooks", "pre-push"),
    "scripts/review/check-review-receipts.sh": stub,
  });
  git(repo, "config", "core.hooksPath", "scripts/build/git-hooks");
  const remote = () => git(repo, "ls-remote", "origin", "refs/heads/dev/build").split(/\s/)[0];
  const before = remote();
  const push = (cwd, ...refspecs) => spawnSync("git", ["push", "origin", ...refspecs], { cwd, encoding: "utf8" });
  const worktree = path.join(path.dirname(repo), "lane-wt");
  git(repo, "worktree", "add", "-q", worktree, "lane");
  const fromWorktree = push(worktree, "HEAD:dev/build");
  assert.notEqual(fromWorktree.status, 0, "the lane reached dev/build: " + fromWorktree.stderr);
  assert.match(fromWorktree.stderr, /^MERGE-GATE: commits on dev\/build that came in without a merge .*functions\/src\/index\.js.* Fix: .*run-merge-gate\.sh/m);
  for (const refspecs of [["lane:dev/build"], ["lane:lane", "lane:dev/build"]]) {
    const refused = push(repo, ...refspecs);
    assert.notEqual(refused.status, 0, refspecs.join(" ") + ": " + refused.stderr);
    assert.match(refused.stderr, /^MERGE-GATE: /m, refspecs.join(" "));
  }
  git(repo, "checkout", "-q", "--detach", "dev/build");
  git(repo, "merge", "-q", "--no-ff", "--no-verify", "-m", "Merge lane on a detached HEAD", "lane");
  const detached = push(repo, "HEAD:dev/build");
  assert.notEqual(detached.status, 0, detached.stderr);
  assert.match(detached.stderr, /^MERGE-GATE: merge \w+ into dev\/build changes .*functions\/src\/index\.js/m);
  assert.equal(remote(), before, "the remote dev/build did not move");
  git(repo, "update-ref", "refs/gates/full/" + git(repo, "rev-parse", "lane^{tree}"), "lane");
  const stamped = push(worktree, "HEAD:dev/build");
  assert.equal(stamped.status, 0, stamped.stderr);
  assert.equal(remote(), git(repo, "rev-parse", "lane"));
});

test("a pushed lane that branched before the gate is judged in full once the remote dev/build carries it", () => {
  const repo = repoWithLane(["functions/src/index.js"], {});
  put(repo, "scripts/verify/merge-gate.js", fs.readFileSync(here("merge-gate.js")));
  put(repo, "scripts/verify/lib/changed-paths.js", fs.readFileSync(here("lib", "changed-paths.js")));
  git(repo, "add", ".");
  git(repo, "commit", "-qm", "add the gate");
  git(repo, "push", "-q", "--no-verify", "origin", "dev/build");
  git(repo, "checkout", "-q", "lane");
  git(repo, "merge", "-q", "--no-ff", "--no-verify", "-m", "Merge dev/build into lane", "dev/build");
  const env = { PARENTODO_PUSH_REF: "refs/heads/dev/build", PARENTODO_PUSH_BASE: git(repo, "rev-parse", "origin/dev/build") };
  assert.match(checkPush(repo, env)[0] || "", /^MERGE-GATE: commits on dev\/build that came in without a merge .*functions\/src\/index\.js/);
  assert.deepEqual(checkPush(repo, { ...env, PARENTODO_PUSH_REF: "refs/heads/lane" }), [], "a push to a lane branch is not judged");
});

test("judges every incoming parent of an octopus merge at push (review r2 finding 4)", () => {
  const repo = repoWithLane(["docs/plans/x.md"]);
  git(repo, "checkout", "-q", "-b", "logic-lane");
  put(repo, "functions/src/index.js", "logic\n");
  git(repo, "add", ".");
  git(repo, "commit", "-qm", "logic");
  git(repo, "checkout", "-q", "dev/build");
  git(repo, "merge", "-q", "--no-ff", "--no-verify", "-m", "Merge two lanes", "lane", "logic-lane");
  const [violation] = checkPush(repo);
  assert.match(violation || "", /^MERGE-GATE: merge \w+ into dev\/build changes .*functions\/src\/index\.js/);
});

test("a dev/build push with no upstream and no origin dev/build ref fails closed and says git fetch origin (review r2 nit 5)", () => {
  const repo = repoWithLane(["functions/src/index.js"]);
  git(repo, "branch", "--unset-upstream");
  git(repo, "update-ref", "-d", "refs/remotes/origin/dev/build");
  git(repo, "merge", "-q", "--no-ff", "--no-verify", "-m", "Merge lane", "lane");
  const [violation] = checkPush(repo);
  assert.match(violation || "", /^MERGE-GATE: .* at scripts\/verify\/merge-gate\.js:1\. Fix: git fetch origin, then push again\.$/);
});

// review r3 finding 3: a lane of docs commits whose "merge dev/build into lane" commit also edits code. The merge
// pulls only remote commits, so no per-merge verdict ran, and the edit made inside the merge was never judged.
test("judges code edited inside a pull-only merge commit on a docs-only lane (review r3 finding 3)", () => {
  const repo = repoWithLane(["docs/plans/x.md"]);
  put(repo, "functions/src/index.js", "remote\n");
  git(repo, "add", ".");
  git(repo, "commit", "-qm", "remote logic, already gated");
  git(repo, "push", "-q", "--no-verify", "origin", "dev/build");
  git(repo, "checkout", "-q", "lane");
  git(repo, "merge", "-q", "--no-ff", "--no-commit", "dev/build");
  const env = { PARENTODO_PUSH_REF: "refs/heads/dev/build", PARENTODO_PUSH_BASE: git(repo, "rev-parse", "origin/dev/build") };
  git(repo, "commit", "-q", "--no-verify", "-m", "Merge dev/build into lane");
  assert.deepEqual(checkPush(repo, env), [], "a clean pull of dev/build into a docs lane needs no gate");
  git(repo, "reset", "-q", "--hard", "HEAD^");
  git(repo, "merge", "-q", "--no-ff", "--no-commit", "dev/build");
  put(repo, "functions/src/index.js", "edited inside the merge\n");
  git(repo, "add", ".");
  git(repo, "commit", "-q", "--no-verify", "-m", "Merge dev/build into lane");
  const [violation] = checkPush(repo, env);
  assert.match(violation || "", /^MERGE-GATE: commits on dev\/build that came in without a merge .*edits made inside a merge commit.* \(functions\/src\/index\.js\).* Fix: .*run-merge-gate\.sh/);
  // review r4 nit 3: the same verdict fires for a conflict resolved on dev/build, so the Fix says how to move it to the lane.
  assert.match(violation || "", /keeping both sides' lines, run the gate on dev\/build: scripts\/verify\/run-merge-gate\.sh --base origin\/dev\/build .*Any other edit .*undo the unpushed merge .*run 'git merge dev\/build' in the lane/);
  git(repo, "update-ref", "refs/gates/full/" + git(repo, "rev-parse", "HEAD^{tree}"), "HEAD");
  assert.deepEqual(checkPush(repo, env), []);
});

// A "merge dev/build into lane" that keeps the lane's older copy of a file ("git merge -s ours", "checkout --ours")
// reverts remote code; the older copy matches a dev/build the lane pulled before, which proves nothing.
test("judges a pull merge that reverts remote code to an older dev/build copy (review r3 finding 3)", () => {
  const repo = repoWithLane(["docs/plans/x.md"]);
  git(repo, "checkout", "-q", "lane");
  git(repo, "merge", "-q", "--no-ff", "--no-verify", "-m", "Merge dev/build into lane", "dev/build");
  git(repo, "checkout", "-q", "dev/build");
  put(repo, "functions/src/index.js", "remote change\n");
  git(repo, "add", ".");
  git(repo, "commit", "-qm", "remote logic, already gated");
  git(repo, "push", "-q", "--no-verify", "origin", "dev/build");
  git(repo, "checkout", "-q", "lane");
  git(repo, "merge", "-q", "--no-verify", "-s", "ours", "-m", "Merge dev/build into lane", "dev/build");
  const env = { PARENTODO_PUSH_REF: "refs/heads/dev/build", PARENTODO_PUSH_BASE: git(repo, "rev-parse", "origin/dev/build") };
  const [violation] = checkPush(repo, env);
  assert.match(violation || "", /^MERGE-GATE: commits on dev\/build that came in without a merge .* \(functions\/src\/index\.js\)/);
});

const TIER_B = /node functions\/test\/calendar-oracle\/tier-b\.js/;

test("a full stamp does not pass a calendar merge; a calendar stamp passes it and a full-only merge on its tree", () => {
  const calendar = repoWithLane(["functions/src/lifecycle-dates.js", "functions/src/index.js"]);
  git(calendar, "merge", "-q", "--no-ff", "--no-verify", "-m", "Merge lane", "lane");
  const tree = git(calendar, "rev-parse", "HEAD^{tree}");
  git(calendar, "update-ref", "refs/gates/full/" + tree, "HEAD");
  const [violation] = checkPush(calendar);
  assert.match(violation || "", /, and no calendar gate passed on this exact tree /);
  git(calendar, "update-ref", "-d", "refs/gates/full/" + tree);
  git(calendar, "update-ref", "refs/gates/calendar/" + tree, "HEAD");
  assert.deepEqual(checkPush(calendar), []);

  const full = repoWithLane(["functions/src/index.js"]);
  git(full, "merge", "-q", "--no-ff", "--no-verify", "-m", "Merge lane", "lane");
  git(full, "update-ref", "refs/gates/calendar/" + git(full, "rev-parse", "HEAD^{tree}"), "HEAD");
  assert.deepEqual(checkPush(full), []);
});

test("a change to calendar code, its oracle or its fixtures adds calendar oracle tier B to the full gate", () => {
  for (const file of [
    "functions/src/lifecycle-dates.js",
    "functions/src/lifecycle-shift.js",
    "functions/src/lifecycle-selection.js",
    "functions/src/lifecycle-operations.js",
    "functions/src/lifecycle-retention.js",
    "functions/test/calendar-oracle/oracle.js",
    "functions/test/calendar-oracle-known.json",
    "parentodo-ios/ParentodoTests/Fixtures/CalendarOracle/digests.json",
    "scripts/tools/calendar-oracle/primitives.py",
  ]) {
    const { tier, gate } = classify([file]);
    assert.equal(tier, "calendar", file);
    assert.equal(gate.filter((row) => TIER_B.test(row)).length, 1, file + " lists tier B once: " + gate.join("; "));
    assert.deepEqual(gate.filter((row) => !TIER_B.test(row)), classify(["functions/src/index.js"]).gate, file + " runs every full row");
  }
  assert.equal(classify(["docs/plans/x.md", "functions/src/index.js", "functions/src/lifecycle-dates.js"]).tier, "calendar");
});

test("tier B stays out of a gate whose diff touches no calendar path", () => {
  for (const files of [["functions/src/index.js"], ["scripts/verify/merge-gate.js"], ["functions/test/lifecycle-dates.test.js"], ["parentodo-ios/Parentodo/Sources/DesignSystem/Components/BottomSheet.swift"], ["docs/plans/x.md"]]) {
    assert.ok(!classify(files).gate.some((row) => TIER_B.test(row)), files.join(" "));
  }
});

test("--plan for a calendar change prints the tier B step, after the emulator suite", () => {
  const repo = repoWithLane(["functions/src/lifecycle-dates.js"], { ...GATE, "scripts/verify/diff-risk.js": here("diff-risk.js") });
  git(repo, "checkout", "-q", "lane");
  const plan = spawnSync("node", ["scripts/verify/merge-gate.js", "--plan"], { cwd: repo, encoding: "utf8" });
  assert.equal(plan.status, 0, plan.stderr);
  const lines = plan.stdout.trim().split("\n");
  assert.equal(lines[0], "TIER=calendar");
  const at = lines.findIndex((line) => /^STEP=/.test(line) && TIER_B.test(line));
  assert.ok(at >= 0, "no tier B step in the plan:\n" + plan.stdout);
  assert.equal(lines[at], "STEP=node functions/test/calendar-oracle/tier-b.js");
  assert.match(lines[at + 1] || "", /^AFTER=scripts\/verify\/run-functions-emulator-suite\.sh /);
  assert.equal(lines.filter((line) => /^STEP=/.test(line)).length, 5, plan.stdout);
});

test("the refusal of an unstamped calendar merge counts and lists tier B in its Fix", () => {
  const repo = repoWithLane(["functions/src/lifecycle-dates.js"]);
  git(repo, "merge", "-q", "--no-ff", "--no-verify", "-m", "Merge lane", "lane");
  const [violation] = checkPush(repo);
  assert.match(violation || "", /, and no calendar gate passed on this exact tree .*run-merge-gate\.sh \(5 steps: .*; node functions\/test\/calendar-oracle\/tier-b\.js\)/);
});

// Pre-review attack r3 of cal-tierb-gate, F3: the refusal named reasons[0], a full-tier file, for a calendar diff.
test("the refusal of a calendar merge that also touches a full file names the calendar file and why", () => {
  const repo = repoWithLane(["functions/src/index.js", "functions/src/lifecycle-dates.js"]);
  git(repo, "merge", "-q", "--no-ff", "--no-verify", "-m", "Merge lane", "lane");
  const [violation] = checkPush(repo);
  assert.match(violation || "", /changes calendar code, its oracle or its fixtures \(functions\/src\/lifecycle-dates\.js\), and no calendar gate passed on this exact tree \w+ at functions\/src\/lifecycle-dates\.js:1\. /);
});

const CALENDAR_LINK = { rel: "functions/test/calendar-oracle/c.js", target: "../../../docs/research/c.js" };

test("a file a symlink at a calendar path points at gets the calendar tier, also past the path limit", () => {
  const linked = classify(["functions/src/index.js", "docs/research/c.js"], [CALENDAR_LINK]);
  assert.equal(linked.tier, "calendar");
  assert.deepEqual(linked.gate, GATES.calendar);
  const loops = Array.from({ length: 12 }, (_, i) => ({ rel: "docs/L" + i, target: "." }));
  const many = classify(["docs/x.md", "functions/src/lifecycle-dates.js"], loops);
  assert.equal(many.tier, "calendar", "the path limit never gives less than the tier of a changed path");
  assert.deepEqual(many.gate, GATES.calendar);
});

test("the refusal of a calendar merge through a symlink names the changed file and the calendar why", () => {
  const repo = repoWithLane(["functions/src/index.js", "docs/research/c.js"], { ...GATE, "scripts/verify/diff-risk.js": here("diff-risk.js") }, { [CALENDAR_LINK.rel]: CALENDAR_LINK.target });
  git(repo, "merge", "-q", "--no-ff", "--no-verify", "-m", "Merge lane", "lane");
  const [violation] = checkPush(repo);
  assert.match(violation || "", /changes calendar code, its oracle or its fixtures \(read as functions\/test\/calendar-oracle\/c\.js through a symlink\) \(docs\/research\/c\.js\), and no calendar gate passed on this exact tree \w+ at docs\/research\/c\.js:1\. /);
});

// Pre-review attack r3 of cal-tierb-gate, F4: the nightly's tier B command was typed apart from the gate row.
test("the nightly's tier B command is a row of the calendar gate", () => {
  const nightly = fs.readFileSync(here("nightly-replays.sh"), "utf8");
  const m = /^oracle "calendar oracle tier B" "([^"]+)"$/m.exec(nightly);
  assert.ok(m, "nightly-replays.sh has no tier B oracle line");
  assert.ok(GATES.calendar.includes(m[1]), "'" + m[1] + "' is not a row of GATES.calendar: " + GATES.calendar.join("; "));
});

test("every functions/src file the calendar oracle loads is a calendar path", () => {
  const root = fs.realpathSync(path.join(__dirname, "..", ".."));
  const loaded = spawnSync(process.execPath, ["-e", "require(process.argv[1]); console.log(JSON.stringify(Object.keys(require.cache)))", path.join(root, "functions/test/calendar-oracle/tier-b.js")], { encoding: "utf8" });
  assert.equal(loaded.status, 0, loaded.stderr);
  const src = JSON.parse(loaded.stdout).map((file) => path.relative(root, file).split(path.sep).join("/")).filter((rel) => rel.startsWith("functions/src/"));
  assert.ok(src.length > 0, "tier-b.js loaded no functions/src file");
  for (const rel of src) assert.equal(classify([rel]).tier, "calendar", rel + " is loaded by tier-b.js but is not a calendar path in diff-risk.js");
});
