// The hook tiers: the commit hook (run-checks.sh --staged and --commit-msg) leaves the checks that
// scripts/verify/check-tiers.txt lists to pre-push; --commit, --range and --all run every check.
const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const test = require("node:test");

const TIERS = "scripts/verify/check-tiers.txt";
const env = { ...process.env, GIT_CONFIG_GLOBAL: "/dev/null", GIT_CONFIG_NOSYSTEM: "1", GIT_AUTHOR_NAME: "Test", GIT_AUTHOR_EMAIL: "test@example.test", GIT_COMMITTER_NAME: "Test", GIT_COMMITTER_EMAIL: "test@example.test" };
for (const name of ["GIT_DIR", "GIT_INDEX_FILE", "GIT_WORK_TREE", "GIT_PREFIX", "PARENTODO_CHECK_ROOT", "PARENTODO_HOOK", "PARENTODO_CHECK_JOBS"]) delete env[name];

const CONTENT_CHECK = 'if grep -q FORBIDDEN "$PARENTODO_CHECK_ROOT/data.txt"; then echo "DEMO: forbidden text at data.txt:1. Fix: remove it."; exit 1; fi';
const MARK = (name) => 'echo "' + name + ' $1" >> "$RAN"';

// A git repo with a copy of the runner, a checks.d of its own and the given files, all committed.
function sandbox(t, checks, files = {}) {
  const root = fs.realpathSync(fs.mkdtempSync(path.join(os.tmpdir(), "parentodo-hook-tiers-")));
  t.after(() => fs.rmSync(root, { recursive: true, force: true }));
  const repo = path.join(root, "repo");
  const ran = path.join(root, "ran.txt");
  const verify = path.join(repo, "scripts", "verify");
  fs.mkdirSync(path.join(verify, "checks.d"), { recursive: true });
  fs.mkdirSync(path.join(verify, "lib"));
  for (const file of ["run-checks.sh", "lib/changed-paths.js"]) fs.copyFileSync(path.join(__dirname, file), path.join(verify, file));
  fs.writeFileSync(path.join(verify, "checks.d", "README"), "contract\n");
  fs.writeFileSync(path.join(repo, "data.txt"), "clean\n");
  for (const [name, body] of Object.entries(checks)) fs.writeFileSync(path.join(verify, "checks.d", name), "#!/usr/bin/env bash\n" + body + "\n", { mode: 0o755 });
  const put = (rel, text) => {
    fs.mkdirSync(path.dirname(path.join(repo, rel)), { recursive: true });
    fs.writeFileSync(path.join(repo, rel), text);
  };
  for (const [rel, text] of Object.entries(files)) put(rel, text);
  const git = (...args) => {
    const result = spawnSync("git", args, { cwd: repo, encoding: "utf8", env });
    assert.equal(result.status, 0, "git " + args.join(" ") + ": " + result.stderr);
    return result.stdout.trim();
  };
  git("init", "-q", "-b", "lane");
  git("add", "-A");
  git("commit", "-q", "-m", "chore: seed");
  const run = (args, extra = {}) => spawnSync("bash", [path.join(verify, "run-checks.sh"), ...args], { cwd: repo, encoding: "utf8", env: { ...env, RAN: ran, ...extra } });
  const lines = () => (fs.existsSync(ran) ? fs.readFileSync(ran, "utf8").trim().split("\n") : []);
  return { root, repo, git, run, lines, put };
}

const listed = (text) => text.split("\n").filter((line) => line && !line.startsWith("#")).map((line) => line.split("\t")[0]);

// A check that moves to the push tier no longer stops a commit, so the set is pinned here, apart from the file.
test("check-tiers.txt leaves exactly the build, checker, model and test checks to pre-push", () => {
  const ids = listed(fs.readFileSync(path.join(__dirname, "check-tiers.txt"), "utf8"));
  assert.deepEqual(ids.sort(), ["11-architecture", "32-arch-baseline-sites", "43-formal-model", "50-functions-tests"]);
  for (const id of ids) assert.ok(fs.existsSync(path.join(__dirname, "checks.d", id + ".sh")), id);
});

test("--staged refuses a staged violation of a commit-tier check, leaves a listed check to pre-push and names it; --commit and --range run it", (t) => {
  const { repo, git, run, lines } = sandbox(t, { "10-content.sh": CONTENT_CHECK, "50-slow.sh": MARK("slow") }, { [TIERS]: "# id<TAB>reason\n50-slow\truns tests\n" });
  const base = git("rev-parse", "HEAD");
  fs.writeFileSync(path.join(repo, "data.txt"), "FORBIDDEN\n");
  git("add", "data.txt");
  const refused = run(["--staged"]);
  assert.equal(refused.status, 1, refused.stdout);
  assert.match(refused.stderr, /DEMO: forbidden text at data\.txt:1/);

  fs.writeFileSync(path.join(repo, "data.txt"), "second\n");
  git("add", "data.txt");
  const staged = run(["--staged"]);
  assert.equal(staged.status, 0, staged.stderr);
  assert.equal(staged.stdout, "run-checks: pre-push runs 50-slow (scripts/verify/check-tiers.txt)\nrun-checks: 1 checks passed (--staged on the staged content)\n");
  assert.deepEqual(lines(), [], "the listed check ran at --staged");

  git("commit", "-q", "-m", "feat: second");
  const commit = run(["--commit", "HEAD"]);
  assert.equal(commit.status, 0, commit.stderr);
  assert.match(commit.stdout, /run-checks: 2 checks passed \(--commit on commit /);
  assert.doesNotMatch(commit.stdout, /pre-push runs/);
  const range = run(["--range", base, "HEAD"]);
  assert.equal(range.status, 0, range.stderr);
  assert.match(range.stdout, /run-checks: 2 checks passed \(--range on range /);
  assert.deepEqual(lines(), ["slow --all", "slow --all"]);
});

test("--commit-msg leaves a listed check to pre-push too", (t) => {
  const reads = (name) => "# run-checks: commit-msg\n" + MARK(name);
  const { repo, run, lines } = sandbox(t, { "50-slow.sh": reads("slow"), "80-message.sh": reads("message") }, { [TIERS]: "50-slow\truns tests\n" });
  fs.writeFileSync(path.join(repo, "msg.txt"), "feat: a\n");
  const result = run(["--commit-msg", "msg.txt"]);
  assert.equal(result.status, 0, result.stderr);
  assert.deepEqual(lines(), ["message --commit-msg"]);
});

test("a tree without check-tiers.txt runs every check at --staged", (t) => {
  const { run, lines } = sandbox(t, { "10-content.sh": CONTENT_CHECK, "50-slow.sh": MARK("slow") });
  const result = run(["--staged"]);
  assert.equal(result.status, 0, result.stderr);
  assert.deepEqual(lines(), ["slow --staged"]);
});

test("check-tiers.txt that names no check, or holds a line of another form, fails every run with the line to fix", (t) => {
  const bad = {
    "10-content\treads data\n99-gone\truns tests\n": /^RUN-CHECKS: check-tiers\.txt names 99-gone, but .* has no scripts\/verify\/checks\.d\/99-gone\.sh.* at scripts\/verify\/check-tiers\.txt:2\. Fix: /m,
    "# why\n\n10-content reads data\n": /^RUN-CHECKS: .*"<check-id><TAB><reason>".* at scripts\/verify\/check-tiers\.txt:3\. Fix: /m,
    "10-content\t\n": /^RUN-CHECKS: .* at scripts\/verify\/check-tiers\.txt:1\. Fix: /m,
  };
  for (const [text, message] of Object.entries(bad)) {
    const { run } = sandbox(t, { "10-content.sh": CONTENT_CHECK, "20-other.sh": "exit 0" }, { [TIERS]: text });
    for (const args of [["--staged"], ["--commit", "HEAD"], ["--range", "HEAD", "HEAD"], ["--all"]]) {
      const result = run(args);
      assert.equal(result.status, 1, JSON.stringify(text) + " " + args[0] + ": " + result.stdout);
      assert.match(result.stderr, message, args[0]);
      assert.doesNotMatch(result.stdout, /checks passed/);
    }
  }
});
