const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { sealedEnv } = require("../build/lib/test-env");
const { spawnSync } = require("node:child_process");
const test = require("node:test");
const { judge } = require("./risk-tier");
const { checkStaged, checkPush } = require("./merge-gate");

const plan = (files) => judge(files.map((file) => ({ path: file, status: "M", oldMode: "100644", newMode: "100644" })));

// checkPush reads the push target from the environment; a test run inside a pre-push hook must not inherit one.
delete process.env.PARENTODO_PUSH_REF;
delete process.env.PARENTODO_PUSH_BASE;
// Row A of a short gate sets this one, and with it checkPush judges nothing by hand.
delete process.env.PARENTODO_GATE_ROW;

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
// A dev/build that carries the gate holds the tier tool too: its copy judges what lands on it, and without one every
// landing is T3.
const GATE = { "scripts/verify/merge-gate.js": here("merge-gate.js"), "scripts/verify/lib/changed-paths.js": here("lib", "changed-paths.js"), "scripts/verify/risk-tier.js": here("risk-tier.js") };
// With a script-test selector, so the t1 row can run.
const SELECTOR_STUB = path.join(fs.mkdtempSync(path.join(os.tmpdir(), "selector-stub-")), "script-test-deps.js");
fs.writeFileSync(SELECTOR_STUB, 'if (process.argv.includes("--gate")) process.exit(0);\n');
const TIERED = { ...GATE, "scripts/verify/script-test-deps.js": SELECTOR_STUB };

// Records a gate pass as run-merge-gate.sh does: a short stamp names the base of its range.
function stamp(repo, kind, rev, base = "") {
  git(repo, "update-ref", "refs/gates/" + kind + "/" + git(repo, "rev-parse", rev + "^{tree}") + (base ? "/" + git(repo, "rev-parse", base) : ""), rev);
}

// dev/build (carrying the gate) with an upstream, and a lane that changes the given files. base: extra files of the
// first commit, as {path in the repo: absolute path of the source}, copied with their executable bit.
function repoWithLane(files, base = GATE) {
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
  const result = plan(files);
  assert.equal(result.gate, "full");
  assert.match(result.reason, /^Tests of the app changed \(parentodo-ios\/ParentodoUITests\/HomeTodoExpansionUITests\.swift and 4 more\)\.$/);
});

test("classifies design-system-only commits d57bed64 and 2b7ea826 as design", () => {
  assert.equal(plan(["parentodo-ios/Parentodo/Sources/DesignSystem/Components/BottomSheet.swift"]).gate, "design");
  assert.equal(plan(["parentodo-ios/Parentodo/Sources/DesignSystem/Components/FeltPrewarm.swift"]).gate, "design");
  assert.equal(plan(["tokens/tokens.json", "parentodo-ios/Parentodo/Resources/Localizable.xcstrings", "parentodo-ios/ParentodoTests/RenderTests/HomeRenderTests.swift", "parentodo-ios/ParentodoTests/DSMetricTests.swift", "docs/figma-sync/home.md"]).gate, "design");
});

test("policy, server and config never count as design or docs", () => {
  for (const file of ["parentodo-ios/Parentodo/Sources/Views/AGENTS.md", "docs/agents/domain.md", ".claude/settings.json", "functions/src/index.js", "parentodo-ios/firestore.rules", "parentodo-ios/project.yml", "parentodo-ios/Parentodo/Sources/Store/FamilyDataStore.swift"]) {
    assert.equal(plan([file]).gate, "full", file);
  }
  assert.equal(plan(["docs/plans/x.md"]).gate, "t0");
});

test("refuses a pushed logic merge with no full gate, and accepts it once the tree is stamped", () => {
  const repo = repoWithLane(["functions/src/index.js"]);
  git(repo, "merge", "-q", "--no-ff", "--no-verify", "-m", "Merge lane", "lane");
  const [violation] = checkPush(repo);
  assert.match(violation, /^MERGE-GATE: merge \w+ into dev\/build is T3 and needs the full gate: Server code, rules or indexes changed \(functions\/src\/index\.js\)\. No full gate passed on this exact tree \w+ at functions\/src\/index\.js:1\. Fix: .*run-merge-gate\.sh --base [0-9a-f]{40} /);
  git(repo, "update-ref", "refs/gates/design/" + git(repo, "rev-parse", "HEAD^{tree}"), "HEAD");
  assert.equal(checkPush(repo).length, 1, "a design stamp does not cover a full-tier merge");
  git(repo, "branch", "refs/gates/full/" + git(repo, "rev-parse", "HEAD^{tree}"));
  assert.equal(checkPush(repo).length, 1, "a branch named like the stamp (refs/heads/refs/gates/...) is not a stamp");
  git(repo, "update-ref", "refs/gates/full/" + git(repo, "rev-parse", "HEAD^{tree}"), "HEAD");
  assert.deepEqual(checkPush(repo), []);
});

test("a design-only merge needs only the design gate", () => {
  const repo = repoWithLane(["parentodo-ios/Parentodo/Sources/DesignSystem/Components/BottomSheet.swift"]);
  git(repo, "merge", "-q", "--no-ff", "--no-verify", "-m", "Merge lane", "lane");
  assert.match(checkPush(repo)[0], /is T3 and needs the design gate: Screen, design system, strings or asset files changed \(.*BottomSheet\.swift\)\. No design or full gate passed/);
  git(repo, "update-ref", "refs/gates/design/" + git(repo, "rev-parse", "HEAD^{tree}"), "HEAD");
  assert.deepEqual(checkPush(repo), []);
});

test("checks a merge being concluded on dev/build, and ignores lane branches", () => {
  const repo = repoWithLane(["scripts/x.sh"]);
  git(repo, "merge", "-q", "--no-ff", "--no-commit", "lane");
  assert.match(checkStaged(repo)[0], /this merge into dev\/build is T3 and needs the full gate: .* \(scripts\/x\.sh\)/);
  git(repo, "merge", "--abort");
  git(repo, "checkout", "-q", "lane");
  assert.deepEqual(checkStaged(repo), []);
  assert.deepEqual(checkPush(repo), []);
});

test("a docs merge needs the t0 gate for its tree and its first parent; a pull of docs from origin needs none", () => {
  const repo = repoWithLane(["docs/plans/x.md"], TIERED);
  const first = git(repo, "rev-parse", "HEAD");
  git(repo, "merge", "-q", "--no-ff", "--no-commit", "lane");
  assert.match(checkStaged(repo)[0] || "", /^MERGE-GATE: this merge into dev\/build is T0 and needs the t0 gate: Only docs changed \(docs\/plans\/x\.md\)\. No t0 or t1 or t2 or full gate passed on this exact tree \w+ for the range from \w+ at docs\/plans\/x\.md:1\. Fix: .*run-merge-gate\.sh --base /);
  git(repo, "commit", "-q", "--no-verify", "-m", "Merge lane");
  assert.equal(checkPush(repo).length, 1);
  stamp(repo, "design", "HEAD");
  stamp(repo, "t0", "HEAD", "lane");
  assert.equal(checkPush(repo).length, 1, "neither a design stamp nor a t0 stamp of another range covers it");
  stamp(repo, "t0", "HEAD", first);
  assert.deepEqual(checkPush(repo), []);
  assert.deepEqual(checkStaged(repo), []);

  const behind = repoBehindOrigin("docs/plans/remote.md");
  git(behind, "pull", "-q", "--no-rebase", "--no-commit", "--no-verify", "origin", "dev/build");
  assert.deepEqual(checkStaged(behind), []);
  git(behind, "commit", "-q", "--no-verify", "-m", "Merge origin dev/build");
  assert.deepEqual(checkPush(behind), []);
});

test("a full stamp covers a t1 merge; a design stamp and a t1 stamp with another base do not", () => {
  const repo = repoWithLane(["scripts/verify/free.test.js"], TIERED);
  const first = git(repo, "rev-parse", "HEAD");
  git(repo, "merge", "-q", "--no-ff", "--no-verify", "-m", "Merge lane", "lane");
  assert.match(checkPush(repo)[0] || "", /is T1 and needs the t1 gate: Only script tests that no other file names changed .* No t1 or t2 or full gate passed .* \(2 steps: PARENTODO_GATE_ROW=1 scripts\/verify\/run-checks\.sh --all; node scripts\/verify\/script-test-deps\.js --run --gate --base [0-9a-f]{40}\)/);
  stamp(repo, "design", "HEAD");
  stamp(repo, "t0", "HEAD", first);
  stamp(repo, "t1", "HEAD", "lane");
  assert.equal(checkPush(repo).length, 1);
  stamp(repo, "full", "HEAD");
  assert.deepEqual(checkPush(repo), []);
});

// The lane changed one test, and its t1 gate passed for that. The merge then keeps the lane's old copy of a server
// file that dev/build changed after the lane branched: first parent..merge shows the revert, the lane's own range not.
test("a t1 stamp does not cover a merge that takes the lane's copy of a server file dev/build changed", () => {
  const repo = repoWithLane(["scripts/verify/free.test.js"], TIERED);
  put(repo, "functions/src/index.js", "changed on dev/build\n");
  git(repo, "add", ".");
  git(repo, "commit", "-qm", "server change, already gated");
  git(repo, "push", "-q", "--no-verify", "origin", "dev/build");
  const first = git(repo, "rev-parse", "HEAD");
  git(repo, "merge", "-q", "--no-ff", "--no-commit", "lane");
  git(repo, "rm", "-q", "--cached", "functions/src/index.js");
  const tree = git(repo, "write-tree");
  git(repo, "update-ref", "refs/gates/t1/" + tree + "/" + first, "HEAD");
  assert.match(checkStaged(repo)[0] || "", /^MERGE-GATE: this merge into dev\/build is T3 and needs the full gate: Server code, rules or indexes changed \(functions\/src\/index\.js and 1 more\)/);
  git(repo, "commit", "-q", "--no-verify", "-m", "Merge lane");
  assert.match(checkPush(repo)[0] || "", /^MERGE-GATE: merge \w+ into dev\/build is T3 and needs the full gate: /);
});

// The tier tool as a lane would rewrite it to land scripts on the t0 gate with a self receipt.
function loweredTool() {
  const source = fs.readFileSync(here("risk-tier.js"), "utf8");
  const lowered = source.replace(/row\("gate",([^\n]*)"T3", "gate", "full", "independent"/, 'row("gate",$1"T0", "docs", "t0", "self"');
  assert.notEqual(lowered, source, "the gate row was found and lowered");
  return lowered;
}

test("a lane that edits risk-tier.js to call scripts T0 still gets its base-copy tier at merge", () => {
  const repo = repoWithLane(["scripts/x.sh"], TIERED);
  const first = git(repo, "rev-parse", "HEAD");
  git(repo, "checkout", "-q", "lane");
  put(repo, "scripts/verify/risk-tier.js", loweredTool());
  git(repo, "add", ".");
  git(repo, "commit", "-qm", "call scripts docs");
  git(repo, "checkout", "-q", "dev/build");
  git(repo, "merge", "-q", "--no-ff", "--no-commit", "lane");
  git(repo, "update-ref", "refs/gates/t0/" + git(repo, "write-tree") + "/" + first, "HEAD");
  assert.match(checkStaged(repo)[0] || "", /^MERGE-GATE: this merge into dev\/build is T3 and needs the full gate: Gate, hook, check or tool code changed/);
  git(repo, "commit", "-q", "--no-verify", "-m", "Merge lane");
  assert.match(checkPush(repo)[0] || "", /^MERGE-GATE: merge \w+ into dev\/build is T3 and needs the full gate: /);
  stamp(repo, "full", "HEAD");
  assert.deepEqual(checkPush(repo), []);
});

// A second clone pushes a logic change to origin dev/build; the local dev/build has its own commit.
function repoBehindOrigin(remoteFile) {
  const repo = repoWithLane(["docs/plans/local.md"]);
  git(repo, "merge", "-q", "--no-ff", "--no-verify", "-m", "Merge lane", "lane");
  stamp(repo, "t0", "HEAD", "HEAD^");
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
  assert.match(refused.stderr, /^MERGE-GATE: merge \w+ into dev\/build is T3 .*functions\/src\/index\.js.* Fix: .*run-merge-gate\.sh/m);
  git(repo, "update-ref", "refs/gates/full/" + git(repo, "rev-parse", "HEAD^{tree}"), "HEAD");
  const passed = run();
  assert.equal(passed.status, 0, passed.stdout + passed.stderr);
  git(repo, "checkout", "-q", "lane");
  const lane = spawnSync("scripts/verify/run-checks.sh", ["--commit", "lane"], { cwd: repo, encoding: "utf8" });
  assert.equal(lane.status, 0, "a lane branch push is not a dev/build push: " + lane.stderr);
});

// A lane that adds scripts/evil.sh and laneFiles ({path: text}), merged with only a t0 stamp, at the two places that
// bind a landing. Both run the copies the scratch repo holds after the merge, so the lane's own files are the checker's.
function landWithT0Stamp(base, laneFiles) {
  const repo = repoWithLane(["scripts/evil.sh"], base);
  const first = git(repo, "rev-parse", "HEAD");
  git(repo, "checkout", "-q", "lane");
  for (const [rel, text] of Object.entries(laneFiles)) put(repo, rel, text);
  git(repo, "add", ".");
  git(repo, "commit", "-qm", "lower the tier");
  git(repo, "checkout", "-q", "dev/build");
  git(repo, "merge", "-q", "--no-ff", "--no-commit", "lane");
  git(repo, "update-ref", "refs/gates/t0/" + git(repo, "write-tree") + "/" + first, "HEAD");
  const atMerge = spawnSync("node", ["scripts/verify/merge-gate.js", "--staged"], { cwd: repo, encoding: "utf8" });
  git(repo, "commit", "-q", "--no-verify", "-m", "Merge lane");
  const atPush = spawnSync("scripts/verify/run-checks.sh", ["--commit", "HEAD"], { cwd: repo, encoding: "utf8" });
  return { atMerge, atPush };
}

test("a merge onto a dev/build from before the tier tool is T3, whatever tool the lane brings", () => {
  const preTool = Object.fromEntries(Object.entries(GATE_TOOLING).filter(([rel]) => rel !== "scripts/verify/risk-tier.js"));
  const { atMerge, atPush } = landWithT0Stamp(preTool, { "scripts/verify/risk-tier.js": loweredTool() });
  assert.equal(atMerge.status, 1, atMerge.stdout + atMerge.stderr);
  assert.match(atMerge.stderr, /^MERGE-GATE: this merge into dev\/build is T3 and needs the full gate: The base \w+ has no tier tool \(scripts\/verify\/risk-tier\.js\)\. No full gate passed/);
  assert.equal(atPush.status, 1, atPush.stdout + atPush.stderr);
  assert.match(atPush.stderr, /^MERGE-GATE: merge \w+ into dev\/build is T3 and needs the full gate: The base \w+ has no tier tool/m);
});

test("a lane that rewrites lib/risk-tier.sh to print a T0 plan is still judged by the base's tool", () => {
  const wrapper = "printf 'TIER=T0\\nTOKENS=docs\\nREASON=Only docs changed.\\nGATE=t0\\nACCEPTS=t0,t1,t2,full\\nRECEIPT=self\\n'\n";
  const { atMerge, atPush } = landWithT0Stamp(GATE_TOOLING, { "scripts/review/lib/risk-tier.sh": wrapper });
  assert.equal(atMerge.status, 1, atMerge.stdout + atMerge.stderr);
  assert.match(atMerge.stderr, /^MERGE-GATE: this merge into dev\/build is T3 and needs the full gate: Gate, hook, check or tool code changed \(scripts\/evil\.sh and 1 more\)/);
  assert.equal(atPush.status, 1, atPush.stdout + atPush.stderr);
  assert.match(atPush.stderr, /^MERGE-GATE: merge \w+ into dev\/build is T3 and needs the full gate: /m);
});

test("a replace ref on the base's tier tool does not lower the gate", () => {
  const repo = repoWithLane(["scripts/x.sh"], TIERED);
  const first = git(repo, "rev-parse", "HEAD");
  const fake = spawnSync("git", ["hash-object", "-w", "--stdin"], { cwd: repo, encoding: "utf8", input: "console.log('TIER=T0\\nTOKENS=docs\\nREASON=x\\nGATE=t0\\nACCEPTS=t0\\nRECEIPT=self');\n" }).stdout.trim();
  git(repo, "replace", "-f", git(repo, "rev-parse", first + ":scripts/verify/risk-tier.js"), fake);
  git(repo, "merge", "-q", "--no-ff", "--no-commit", "lane");
  git(repo, "update-ref", "refs/gates/t0/" + git(repo, "write-tree") + "/" + first, "HEAD");
  assert.match(checkStaged(repo)[0] || "", /^MERGE-GATE: this merge into dev\/build is T3 and needs the full gate: Gate, hook, check or tool code changed/);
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
  assert.match(violation || "", /^MERGE-GATE: commits on dev\/build that came in without a merge .* \(functions\/src\/index\.js and 1 more\)/);
  stamp(repo, "t0", "HEAD", "HEAD^");
  assert.equal(checkPush(repo).length, 1, "the lane is rated as a whole, not commit by commit");
  stamp(repo, "full", "HEAD");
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
  assert.match(refused.stderr, /^MERGE-GATE: this merge into dev\/build is T3 .*functions\/src\/index\.js/m);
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
  for (const [rel, from] of Object.entries(GATE)) put(repo, rel, fs.readFileSync(from));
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
  assert.match(violations[0], /^MERGE-GATE: merge \w+ into dev\/build is T3 .*functions\/src\/after\.js/);
});

// Owner decision D2: a direct commit needs no receipt, and it always needs the gate of its tier.
test("a direct docs commit on dev/build needs the t0 gate, a direct app test commit the full gate", () => {
  const repo = repoWithLane(["docs/plans/x.md"], TIERED);
  put(repo, "docs/plans/direct.md", "notes\n");
  git(repo, "add", ".");
  git(repo, "commit", "-qm", "direct docs");
  assert.match(checkPush(repo)[0] || "", /^MERGE-GATE: commits on dev\/build that came in without a merge .* is T0 and needs the t0 gate: Only docs changed \(docs\/plans\/direct\.md\)\. .* Fix: .*run-merge-gate\.sh --base /);
  stamp(repo, "t0", "HEAD", "HEAD^");
  assert.deepEqual(checkPush(repo), []);
  git(repo, "push", "-q", "--no-verify", "origin", "dev/build");

  put(repo, "parentodo-ios/ParentodoTests/DirectTests.swift", "test only\n");
  git(repo, "add", ".");
  git(repo, "commit", "-qm", "direct app test");
  assert.match(checkPush(repo)[0] || "", /^MERGE-GATE: commits on dev\/build that came in without a merge .* is T3 and needs the full gate: Tests of the app changed \(parentodo-ios\/ParentodoTests\/DirectTests\.swift\)/);
  stamp(repo, "t0", "HEAD", "HEAD^");
  assert.equal(checkPush(repo).length, 1, "a t0 stamp does not cover an app test");
  stamp(repo, "full", "HEAD");
  assert.deepEqual(checkPush(repo), []);
  git(repo, "push", "-q", "--no-verify", "origin", "dev/build");

  put(repo, "functions/src/direct.js", "logic\n");
  git(repo, "add", ".");
  git(repo, "commit", "-qm", "direct logic");
  assert.match(checkPush(repo)[0] || "", /^MERGE-GATE: commits on dev\/build that came in without a merge .*functions\/src\/direct\.js/);
});

test("a direct docs commit on top of an unpushed landing is rated from that landing, not with it", () => {
  const repo = repoWithLane(["functions/src/index.js"], TIERED);
  git(repo, "merge", "-q", "--no-ff", "--no-verify", "-m", "Merge lane", "lane");
  stamp(repo, "full", "HEAD");
  put(repo, "docs/plans/after.md", "notes\n");
  git(repo, "add", ".");
  git(repo, "commit", "-qm", "direct docs after the landing");
  const [violation, ...more] = checkPush(repo);
  assert.deepEqual(more, []);
  assert.match(violation || "", /is T0 and needs the t0 gate: Only docs changed \(docs\/plans\/after\.md\)/);
  stamp(repo, "t0", "HEAD", "HEAD^");
  assert.deepEqual(checkPush(repo), []);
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
  assert.match(fromWorktree.stderr, /^MERGE-GATE: commits on dev\/build that came in without a merge .* is T3 .*functions\/src\/index\.js.* Fix: .*run-merge-gate\.sh/m);
  for (const refspecs of [["lane:dev/build"], ["lane:lane", "lane:dev/build"]]) {
    const refused = push(repo, ...refspecs);
    assert.notEqual(refused.status, 0, refspecs.join(" ") + ": " + refused.stderr);
    assert.match(refused.stderr, /^MERGE-GATE: /m, refspecs.join(" "));
  }
  git(repo, "checkout", "-q", "--detach", "dev/build");
  git(repo, "merge", "-q", "--no-ff", "--no-verify", "-m", "Merge lane on a detached HEAD", "lane");
  const detached = push(repo, "HEAD:dev/build");
  assert.notEqual(detached.status, 0, detached.stderr);
  assert.match(detached.stderr, /^MERGE-GATE: merge \w+ into dev\/build is T3 .*functions\/src\/index\.js/m);
  assert.equal(remote(), before, "the remote dev/build did not move");
  git(repo, "update-ref", "refs/gates/full/" + git(repo, "rev-parse", "lane^{tree}"), "lane");
  const stamped = push(worktree, "HEAD:dev/build");
  assert.equal(stamped.status, 0, stamped.stderr);
  assert.equal(remote(), git(repo, "rev-parse", "lane"));
});

test("a pushed lane that branched before the gate is judged in full once the remote dev/build carries it", () => {
  const repo = repoWithLane(["functions/src/index.js"], {});
  for (const [rel, from] of Object.entries(GATE)) put(repo, rel, fs.readFileSync(from));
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
  assert.match(violation || "", /^MERGE-GATE: merge \w+ into dev\/build is T3 .*functions\/src\/index\.js/);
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
  assert.match(checkPush(repo, env)[0] || "", /is T0 and needs the t0 gate: Only docs changed/, "a docs lane that pulled dev/build needs the t0 gate of remote..HEAD");
  stamp(repo, "t0", "HEAD", env.PARENTODO_PUSH_BASE);
  assert.deepEqual(checkPush(repo, env), []);
  git(repo, "reset", "-q", "--hard", "HEAD^");
  git(repo, "merge", "-q", "--no-ff", "--no-commit", "dev/build");
  put(repo, "functions/src/index.js", "edited inside the merge\n");
  git(repo, "add", ".");
  git(repo, "commit", "-q", "--no-verify", "-m", "Merge dev/build into lane");
  const [violation] = checkPush(repo, env);
  assert.match(violation || "", /^MERGE-GATE: commits on dev\/build that came in without a merge .*edits made inside a merge commit.* \(functions\/src\/index\.js and 1 more\).* Fix: .*run-merge-gate\.sh/);
  // review r4 nit 3: the same verdict fires for a conflict resolved on dev/build, so the Fix says how to move it to the lane.
  assert.match(violation || "", /keeping both sides' lines, run the gate on dev\/build: scripts\/verify\/run-merge-gate\.sh --base [0-9a-f]{40} .*Any other edit .*undo the unpushed merge .*run 'git merge dev\/build' in the lane/);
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
  assert.match(violation || "", /^MERGE-GATE: commits on dev\/build that came in without a merge .* \(functions\/src\/index\.js and 1 more\)/);
});

// Owner decision D2 at the place that binds: the real pre-push hook, the real runner and check 74.
test("pre-push refuses a direct docs commit on dev/build until its t0 gate passed; a gate row is not asked for that stamp", () => {
  const stub = path.join(fs.mkdtempSync(path.join(os.tmpdir(), "receipt-stub-")), "check-review-receipts.sh");
  fs.writeFileSync(stub, "exit 0\n");
  const repo = repoWithLane(["docs/plans/x.md"], {
    ...GATE_TOOLING,
    "scripts/build/git-hooks/pre-push": here("..", "build", "git-hooks", "pre-push"),
    "scripts/review/check-review-receipts.sh": stub,
  });
  git(repo, "config", "core.hooksPath", "scripts/build/git-hooks");
  put(repo, "docs/plans/direct.md", "notes\n");
  git(repo, "add", ".");
  git(repo, "commit", "-q", "--no-verify", "-m", "docs: a direct note");
  const push = (env = {}) => spawnSync("git", ["push", "origin", "dev/build"], { cwd: repo, encoding: "utf8", env: { ...process.env, ...env } });
  const refused = push();
  assert.notEqual(refused.status, 0, "the direct commit reached dev/build: " + refused.stderr);
  assert.match(refused.stderr, /^MERGE-GATE: commits on dev\/build that came in without a merge .* is T0 and needs the t0 gate: Only docs changed \(docs\/plans\/direct\.md\)/m);
  const asRow = push({ PARENTODO_GATE_ROW: "1" });
  assert.notEqual(asRow.status, 0, "PARENTODO_GATE_ROW=1 on the push opened dev/build: " + asRow.stderr);
  assert.match(asRow.stderr, /^MERGE-GATE: commits on dev\/build that came in without a merge .* needs the t0 gate/m);
  const checks = (env) => spawnSync("scripts/verify/run-checks.sh", ["--commit", "HEAD"], { cwd: repo, encoding: "utf8", env: { ...process.env, ...env } });
  assert.equal(checks({}).status, 1, "by hand on dev/build the same check refuses");
  const row = checks({ PARENTODO_GATE_ROW: "1" });
  assert.equal(row.status, 0, "the gate's own row would fail on the stamp it is about to record: " + row.stdout + row.stderr);
  stamp(repo, "t0", "HEAD", "HEAD^");
  const landed = push();
  assert.equal(landed.status, 0, landed.stderr);
});
