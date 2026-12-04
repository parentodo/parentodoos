// End-to-end proof that checks.d entries 30 and 31 run from the real commit hooks and 32 from the pre-push path.
// Each test makes a real "git commit" in a scratch worktree of HEAD. core.hooksPath is relative, so the worktree
// runs scripts/build/git-hooks, which call scripts/verify/run-checks.sh. A refused commit leaves HEAD where it was.
// Checks 31 and 32 run the architecture checker (31's commit stages the baseline, so check 32 runs 11-architecture.sh).
// Preflight runs every scripts/**/*.test.js under a 600 s limit (1200 s on Intel) and no script test may lease a real build
// (scripts/verify/preflight/checks-scripts.sh), so those tests run only when the checker for exactly this version of
// the rules is already cached, and are skipped with the command that builds it otherwise. They run on every machine
// that has committed a Swift file or run "make setup" (both build the cache), and after any rules change once the
// scripts/verify/verify-arch.sh run or a Swift commit has rebuilt it. Test 30 needs no build and always runs.
"use strict";

const { test, before, after } = require("node:test");
const assert = require("node:assert/strict");
const { execFileSync, spawnSync } = require("node:child_process");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");

const repo = execFileSync("git", ["rev-parse", "--show-toplevel"], { cwd: __dirname, encoding: "utf8" }).trim();
const BASELINE = "scripts/verify/arch-ratchet-baseline.json";
let scratch;
let tree;
let skipBuilt = "architecture checker not checked yet";

function cleanup() {
  spawnSync("git", ["worktree", "remove", "--force", tree], { cwd: repo });
  spawnSync("git", ["worktree", "prune"], { cwd: repo });
  fs.rmSync(scratch, { recursive: true, force: true });
}

// The binary that 11-architecture.sh --all would use in the scratch tree: same cache folder, same key (the check prints
// it with --key). false means built, otherwise the skip reason.
function checkerBuilt() {
  const hint = "architecture checker for this version of the rules is not built, so this test is skipped: run scripts/verify/checks.d/11-architecture.sh --all once (about 5 minutes), then run it again";
  try {
    const cache = path.join(execFileSync(path.join(repo, "scripts/build/build-paths.sh"), ["derived-data-root"], { cwd: repo, encoding: "utf8" }).trim(), "architecture-check");
    const key = execFileSync(path.join(tree, "scripts/verify/checks.d/11-architecture.sh"), ["--key"], { cwd: tree, encoding: "utf8" }).trim();
    fs.accessSync(path.join(cache, key, "architecture-check"), fs.constants.X_OK);
    return false;
  } catch { return hint; }
}

function git(args, opts = {}) {
  return spawnSync("git", args, { cwd: tree, encoding: "utf8", ...opts });
}

function editBaseline(change) {
  const file = path.join(tree, BASELINE);
  const json = JSON.parse(fs.readFileSync(file, "utf8"));
  const rule = Object.keys(json.rules)[0];
  const entry = json.rules[rule][Object.keys(json.rules[rule])[0]];
  change(entry);
  fs.writeFileSync(file, JSON.stringify(json, null, 2) + "\n");
}

function commit(message) {
  const result = git(["commit", "-m", message]);
  return { status: result.status, text: result.stdout + result.stderr };
}

before(() => {
  scratch = fs.mkdtempSync(path.join(os.tmpdir(), "swiftrules-e2e-"));
  // These commits run the real hooks of this clone: their times, two of them refusals, stay out of its timing log.
  process.env.PARENTODO_HOOK_TIMING_LOG = path.join(scratch, "hook-timing.log");
  tree = path.join(scratch, "tree");
  execFileSync("git", ["worktree", "add", "--quiet", "--detach", tree, "HEAD"], { cwd: repo });
  try {
    assert.equal(git(["config", "core.hooksPath"]).stdout.trim(), "scripts/build/git-hooks", "hooks must be armed: run scripts/install-git-hooks.sh");
    skipBuilt = checkerBuilt();
  } catch (error) {
    cleanup();
    throw error;
  }
});

after(cleanup);

// The strict SwiftLint run moved from verify-arch.sh into check 10, which verify-arch.sh runs through run-checks.sh; the
// name stays because the split-equivalence guard keys tests by name.
test("30: a commit that drops --strict from verify-arch.sh is refused by the pre-commit hook", () => {
  const rel = "scripts/verify/checks.d/10-swiftlint.sh";
  const file = path.join(tree, rel);
  const text = fs.readFileSync(file, "utf8");
  assert.ok(text.includes("--strict --quiet"), "fixture flags are gone from " + rel);
  fs.writeFileSync(file, text.replace("--strict --quiet", "--quiet"));
  git(["add", rel]);
  const before = git(["rev-parse", "HEAD"]).stdout;
  const result = commit("test(e2e): drop strict from check 10");
  assert.equal(result.status, 1, result.text);
  assert.match(result.text, /VERIFY_ARCH_PARITY: .*Fix:/);
  assert.equal(git(["rev-parse", "HEAD"]).stdout, before);
  git(["reset", "--hard", "-q", "HEAD"]);
});

test("31: a baseline-only commit that raises a count is refused by the pre-commit hook", (t) => {
  if (skipBuilt) return t.skip(skipBuilt);
  editBaseline((entry) => { entry.count += 1; });
  git(["add", BASELINE]);
  const result = commit("test(e2e): raise a baseline count");
  assert.equal(result.status, 1, result.text);
  assert.match(result.text, /ARCH_RATCHET_RAISED: .*Fix:/);
  git(["reset", "--hard", "-q", "HEAD"]);
});

// Checks 11 and 32 are in scripts/verify/check-tiers.txt: the commit hook names them and pre-push runs them. The
// baseline is a file of the check harness, so the push of this commit runs every check on the whole tree
// (run-checks.sh --commit); --only keeps this test to the checker and off the functions tests.
test("32: a baseline-only commit is checked against the sources, a lowered count below the real sites is refused", (t) => {
  if (skipBuilt) return t.skip(skipBuilt);
  const before = git(["rev-parse", "HEAD"]).stdout.trim();
  editBaseline((entry) => { entry.count -= 1; });
  git(["add", BASELINE]);
  const result = commit("test(e2e): lower a baseline count below the real sites");
  assert.equal(result.status, 0, result.text);
  assert.match(result.text, /run-checks: pre-push runs 11-architecture, 32-arch-baseline-sites, .*\(scripts\/verify\/check-tiers\.txt\)/);
  const pushed = spawnSync(path.join(tree, "scripts/verify/run-checks.sh"), ["--commit", "HEAD", "--only", "11-architecture,32-arch-baseline-sites"], { cwd: tree, encoding: "utf8" });
  assert.equal(pushed.status, 1, pushed.stdout + pushed.stderr);
  assert.match(pushed.stderr, /ARCH_RATCHET_GREW/);
  assert.match(pushed.stderr, /FAILED .*11-architecture\.sh/);
  git(["reset", "--hard", "-q", before]);
});

test("a valid baseline-only commit passes every hook", (t) => {
  if (skipBuilt) return t.skip(skipBuilt);
  editBaseline((entry) => { entry.reason += " (e2e)"; });
  git(["add", BASELINE]);
  const result = commit("test(e2e): edit a baseline reason");
  assert.equal(result.status, 0, result.text);
});

// Mutant 5 of the Guide park design: a View that calls ScheduleResolver must be refused. Check 11 is pre-push tier,
// so the commit that adds the View passes and the refusal comes from the whole-tree run that a push would make.
test("33: a View that calls ScheduleResolver is refused by check 11", (t) => {
  if (skipBuilt) return t.skip(skipBuilt);
  const rel = "parentodo-ios/Parentodo/Sources/Views/LeakyView.swift";
  fs.mkdirSync(path.dirname(path.join(tree, rel)), { recursive: true });
  fs.writeFileSync(path.join(tree, rel), [
    "struct LeakyView: View {",
    "    var body: some View {",
    "        Text(ScheduleResolver.resolve(anchor: anchor, rule: rule).start)",
    "    }",
    "}",
    "",
  ].join("\n"));
  git(["add", rel]);
  const added = commit("test(e2e): add a View that calculates a Guide window");
  assert.equal(added.status, 0, added.text);
  const checked = spawnSync(
    path.join(tree, "scripts/verify/run-checks.sh"),
    ["--commit", "HEAD", "--only", "11-architecture"],
    { cwd: tree, encoding: "utf8" }
  );
  assert.equal(checked.status, 1, checked.stdout + checked.stderr);
  assert.match(checked.stderr, /\[ARCH:UI_NO_DOMAIN_CALC\]/);
});
