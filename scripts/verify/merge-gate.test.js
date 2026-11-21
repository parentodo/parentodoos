const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const test = require("node:test");
const { classify } = require("./diff-risk");
const { checkStaged, checkPush } = require("./merge-gate");

function git(cwd, ...args) {
  const result = spawnSync("git", args, { cwd, encoding: "utf8" });
  assert.equal(result.status, 0, "git " + args.join(" ") + "\n" + result.stderr);
  return result.stdout.trim();
}

function put(repo, rel, text) {
  fs.mkdirSync(path.dirname(path.join(repo, rel)), { recursive: true });
  fs.writeFileSync(path.join(repo, rel), text);
}

// dev/build with an upstream, and a lane that changes the given files.
function repoWithLane(files) {
  const tmp = fs.mkdtempSync(path.join(os.tmpdir(), "merge-gate-"));
  const origin = path.join(tmp, "origin.git");
  const repo = path.join(tmp, "repo");
  git(tmp, "init", "-q", "--bare", origin);
  git(tmp, "init", "-q", "-b", "dev/build", repo);
  git(repo, "config", "user.email", "t@example.com");
  git(repo, "config", "user.name", "T");
  put(repo, "README.md", "x\n");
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
