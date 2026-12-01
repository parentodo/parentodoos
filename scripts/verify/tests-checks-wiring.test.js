// Wiring proof for lane tests: the git-hook runner (scripts/verify/run-checks.sh) really calls the three test checks,
// so a skipped test, a fixed sleep or a changed pinned value cannot be committed (review tests-r1 blocker 1).
// The pinned-value case is the real mistake of 948b9395 (402 -> 390 in BottomSheetSideInsetTests with no Figma node).
// No commit ever added a skipped Swift test, so the skip case is synthetic (see check-test-no-skip.test.js).
const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const test = require("node:test");
const { spawnSync } = require("node:child_process");

const HERE = __dirname;
const REPO = path.resolve(HERE, "../..");
const CHECKS = ["60-test-no-skip.sh", "61-test-hygiene.sh", "62-pinned-test-values.sh"];
const FILES = [
  ...CHECKS.map((c) => "scripts/verify/checks.d/" + c),
  "scripts/verify/run-checks.sh",
  "scripts/verify/lib/run-check.sh",
  "scripts/verify/check-test-no-skip.js",
  "scripts/verify/check-test-hygiene.js",
  "scripts/verify/check-pinned-test-values.js",
  "scripts/verify/test-hygiene-lib.js",
  "scripts/verify/test-line-scan.js",
  "scripts/verify/lib/changed-paths.js",
  "scripts/verify/lib/select.js",
  "scripts/verify/lib/tree-bytes.js",
  "scripts/verify/test-skip-baseline.json",
  "scripts/verify/test-hygiene-baseline.json",
];
const PINNED = "parentodo-ios/ParentodoTests/RenderTests/BottomSheetSideInsetTests.swift";
const env = { ...process.env, GIT_CONFIG_GLOBAL: "/dev/null", GIT_CONFIG_NOSYSTEM: "1", GIT_AUTHOR_NAME: "T", GIT_AUTHOR_EMAIL: "t@t.test", GIT_COMMITTER_NAME: "T", GIT_COMMITTER_EMAIL: "t@t.test" };
for (const n of ["GIT_DIR", "GIT_INDEX_FILE", "GIT_WORK_TREE", "GIT_PREFIX", "PARENTODO_CHECK_ROOT", "PARENTODO_FIGMA_NODE"]) delete env[n];

function sandbox(t) {
  const dir = fs.realpathSync(fs.mkdtempSync(path.join(os.tmpdir(), "tests-wiring-")));
  t.after(() => fs.rmSync(dir, { recursive: true, force: true }));
  for (const f of FILES) {
    fs.mkdirSync(path.dirname(path.join(dir, f)), { recursive: true });
    fs.copyFileSync(path.join(REPO, f), path.join(dir, f));
  }
  fs.mkdirSync(path.join(dir, path.dirname(PINNED)), { recursive: true });
  fs.writeFileSync(path.join(dir, PINNED), "let width: CGFloat = 402\n");
  fs.mkdirSync(path.join(dir, "parentodo-ios/ParentodoTests"), { recursive: true });
  fs.writeFileSync(path.join(dir, "parentodo-ios/ParentodoTests/ChildTests.swift"), "import Testing\n");
  const git = (...a) => {
    const r = spawnSync("git", a, { cwd: dir, encoding: "utf8", env });
    assert.equal(r.status, 0, a.join(" ") + ": " + r.stderr);
  };
  git("init", "-q", "-b", "lane");
  git("add", "-A");
  git("commit", "-q", "-m", "chore: seed");
  const run = (...args) => spawnSync("bash", ["scripts/verify/run-checks.sh", ...args], { cwd: dir, encoding: "utf8", env });
  return { dir, git, run };
}

test("every test check is an executable checks.d file with a two-digit name, unique among checks", () => {
  const dir = path.join(HERE, "checks.d");
  const names = fs.readdirSync(dir).filter((n) => n !== "README");
  for (const c of CHECKS) {
    assert.match(c, /^[0-9]{2}-[a-z0-9-]+\.sh$/);
    assert.ok(fs.statSync(path.join(dir, c)).mode & 0o111, c + " is not executable");
    assert.equal(names.filter((n) => n.slice(0, 2) === c.slice(0, 2)).length, 1, "number clash for " + c);
    assert.match(fs.readFileSync(path.join(dir, c), "utf8"), /PARENTODO_CHECK_ROOT/);
  }
});

test("only the pinned-value check asks for the commit message", () => {
  for (const c of CHECKS) {
    const head = fs.readFileSync(path.join(HERE, "checks.d", c), "utf8").split("\n").slice(0, 10).join("\n");
    assert.equal(/^# run-checks: commit-msg$/m.test(head), c === "62-pinned-test-values.sh", c);
  }
});

test("the runner blocks a staged .disabled test and a staged Task.sleep, with a fix in the message", (t) => {
  const { dir, git, run } = sandbox(t);
  fs.writeFileSync(
    path.join(dir, "parentodo-ios/ParentodoTests/ChildTests.swift"),
    'import Testing\n@Test("x", .disabled("later"))\nfunc x() { #expect(1 + 1 == 2) }\n@Test func y() async throws { try await Task.sleep(nanoseconds: 1_000_000_000); #expect(true == false) }\n',
  );
  git("add", "-A");
  const r = run("--staged");
  assert.equal(r.status, 1, r.stdout + r.stderr);
  assert.match(r.stdout + r.stderr, /TEST_NO_SKIP: .*ChildTests\.swift:2\. Fix: /);
  assert.match(r.stdout + r.stderr, /TEST_NO_SLEEP: .*ChildTests\.swift:4\. Fix: /);
});

test("the runner passes a staged change that has no test mistake", (t) => {
  const { dir, git, run } = sandbox(t);
  fs.writeFileSync(path.join(dir, "parentodo-ios/ParentodoTests/ChildTests.swift"), "import Testing\n@Test func ok() { #expect(2 > 1) }\n");
  git("add", "-A");
  const r = run("--staged");
  assert.equal(r.status, 0, r.stdout + r.stderr);
});

test("commit-msg: the 948b9395 change 402 -> 390 is blocked without a Figma node and passes with one", (t) => {
  const { dir, git, run } = sandbox(t);
  fs.writeFileSync(path.join(dir, PINNED), "let width: CGFloat = 390\n");
  git("add", "-A");
  const msg = path.join(dir, "..", path.basename(dir) + ".msg");
  t.after(() => fs.rmSync(msg, { force: true }));
  fs.writeFileSync(msg, "test(ds): sheet inset 390\n");
  const blocked = run("--commit-msg", msg);
  assert.equal(blocked.status, 1, blocked.stdout + blocked.stderr);
  assert.match(blocked.stdout + blocked.stderr, /TEST_PINNED_VALUE: .*402 -> 390.*BottomSheetSideInsetTests\.swift:1\. Fix: .*Figma-Node: 123:456/);
  fs.writeFileSync(msg, "test(ds): sheet inset 390\n\nFigma-Node: 123:456\n");
  const ok = run("--commit-msg", msg);
  assert.equal(ok.status, 0, ok.stdout + ok.stderr);
});

// scripts/review/lib/self-eligible.sh: a self receipt must be refused when a pinned value changed, or the checker is gone.
function selfEligible(t, { keepChecker }) {
  const { dir, git } = sandbox(t);
  const lib = path.join(dir, "scripts/review/lib");
  fs.mkdirSync(lib, { recursive: true });
  fs.copyFileSync(path.join(REPO, "scripts/review/lib/self-eligible.sh"), path.join(lib, "self-eligible.sh"));
  fs.copyFileSync(path.join(REPO, "scripts/verify/risk-tier.js"), path.join(dir, "scripts/verify/risk-tier.js"));
  fs.writeFileSync(path.join(dir, "scripts/verify/check-split-equivalence.js"), "process.exit(0);\n");
  if (!keepChecker) fs.rmSync(path.join(dir, "scripts/verify/check-pinned-test-values.js"));
  git("add", "-A");
  git("commit", "-q", "-m", "chore: review helpers");
  const from = spawnSync("git", ["rev-parse", "HEAD"], { cwd: dir, encoding: "utf8", env }).stdout.trim();
  fs.writeFileSync(path.join(dir, PINNED), "let width: CGFloat = 390\n");
  git("add", "-A");
  git("commit", "-q", "-m", "test(ds): width");
  const script = 'SPLIT_CHECK="$PWD/scripts/verify/check-split-equivalence.js"; source scripts/review/lib/self-eligible.sh; self_eligible ' + from + ' HEAD && echo ELIGIBLE || { echo "$SELF_REASON"; exit 1; }';
  return spawnSync("bash", ["-c", script], { cwd: dir, encoding: "utf8", env });
}

test("self receipt: a changed pinned value needs an independent receipt", (t) => {
  const r = selfEligible(t, { keepChecker: true });
  assert.equal(r.status, 1, r.stdout + r.stderr);
  assert.match(r.stdout, /independent receipt is required: .* changes 1 pinned design value/);
});

test("self receipt: a missing pinned-value checker fails closed", (t) => {
  const r = selfEligible(t, { keepChecker: false });
  assert.equal(r.status, 1, r.stdout + r.stderr);
  assert.match(r.stdout, /independent receipt is required: .*check-pinned-test-values\.js is missing/);
});
