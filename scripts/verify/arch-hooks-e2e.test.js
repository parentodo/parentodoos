// End-to-end proof that checks.d entries 30, 31 and 32 run from the real git hooks (review swiftrules-r2, should-fix 4).
// Each test makes a real "git commit" in a scratch worktree of HEAD. core.hooksPath is relative, so the worktree
// runs scripts/build/git-hooks, which call scripts/verify/run-checks.sh. A refused commit leaves HEAD where it was.
// Check 32 needs the architecture checker: it runs only when this version of the rules is already built
// (scripts/verify/checks.d/11-architecture.sh builds it once, about 5 minutes) and is skipped with a reason otherwise.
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
  tree = path.join(scratch, "tree");
  execFileSync("git", ["worktree", "add", "--quiet", "--detach", tree, "HEAD"], { cwd: repo });
  assert.equal(git(["config", "core.hooksPath"]).stdout.trim(), "scripts/build/git-hooks", "hooks must be armed: run scripts/install-git-hooks.sh");
});

after(() => {
  execFileSync("git", ["worktree", "remove", "--force", tree], { cwd: repo });
  fs.rmSync(scratch, { recursive: true, force: true });
});

test("30: a commit that drops --strict from verify-arch.sh is refused by the pre-commit hook", () => {
  const file = path.join(tree, "scripts/verify/verify-arch.sh");
  const text = fs.readFileSync(file, "utf8");
  assert.ok(text.includes("swiftlint lint --strict "), "fixture line is gone from verify-arch.sh");
  fs.writeFileSync(file, text.replace("swiftlint lint --strict ", "swiftlint lint "));
  git(["add", "scripts/verify/verify-arch.sh"]);
  const before = git(["rev-parse", "HEAD"]).stdout;
  const result = commit("test(e2e): drop strict from verify-arch");
  assert.equal(result.status, 1, result.text);
  assert.match(result.text, /VERIFY_ARCH_PARITY: .*Fix:/);
  assert.equal(git(["rev-parse", "HEAD"]).stdout, before);
  git(["reset", "--hard", "-q", "HEAD"]);
});

test("31: a baseline-only commit that raises a count is refused by the pre-commit hook", () => {
  editBaseline((entry) => { entry.count += 1; });
  git(["add", BASELINE]);
  const result = commit("test(e2e): raise a baseline count");
  assert.equal(result.status, 1, result.text);
  assert.match(result.text, /ARCH_RATCHET_RAISED: .*Fix:/);
  git(["reset", "--hard", "-q", "HEAD"]);
});

const built = (() => {
  try {
    const out = execFileSync(path.join(repo, "scripts/build/build-paths.sh"), ["derived-data-root"], { cwd: repo, encoding: "utf8" }).trim();
    const dir = path.join(out, "architecture-check");
    return fs.existsSync(dir) && fs.readdirSync(dir).some((key) => fs.existsSync(path.join(dir, key, "architecture-check")));
  } catch { return false; }
})();

test("32: a baseline-only commit is checked against the sources, a lowered count below the real sites is refused", { skip: built ? false : "architecture checker not built yet: run scripts/verify/checks.d/11-architecture.sh --all once" }, () => {
  editBaseline((entry) => { entry.count -= 1; });
  git(["add", BASELINE]);
  const result = commit("test(e2e): lower a baseline count below the real sites");
  assert.equal(result.status, 1, result.text);
  assert.match(result.text, /ARCH_RATCHET_GREW/);
  assert.match(result.text, /FAILED .*32-arch-baseline-sites\.sh/);
  git(["reset", "--hard", "-q", "HEAD"]);
});

test("a valid baseline-only commit passes every hook", { skip: built ? false : "architecture checker not built yet" }, () => {
  editBaseline((entry) => { entry.reason += " (e2e)"; });
  git(["add", BASELINE]);
  const result = commit("test(e2e): edit a baseline reason");
  assert.equal(result.status, 0, result.text);
});
