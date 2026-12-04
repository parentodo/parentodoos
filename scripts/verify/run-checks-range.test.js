// Issue 124: run-checks.sh --range and a check whose runner file the range changes. The upgraded check must keep its
// --staged run over the whole range as well as --all on the pushed tree, and a case variant of a runner path must not
// hide the change.
const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const test = require("node:test");

const env = { ...process.env, GIT_CONFIG_GLOBAL: "/dev/null", GIT_CONFIG_NOSYSTEM: "1", GIT_AUTHOR_NAME: "Test", GIT_AUTHOR_EMAIL: "test@example.test", GIT_COMMITTER_NAME: "Test", GIT_COMMITTER_EMAIL: "test@example.test", PARENTODO_CHECK_JOBS: "1" };
for (const name of ["GIT_DIR", "GIT_INDEX_FILE", "GIT_WORK_TREE", "GIT_PREFIX", "PARENTODO_CHECK_ROOT"]) delete env[name];

// The real runner in a scratch repo, with one check that appends what it judged to $RAN.
function sandbox(t, check) {
  const dir = fs.realpathSync(fs.mkdtempSync(path.join(os.tmpdir(), "parentodo-run-checks-range-")));
  t.after(() => fs.rmSync(dir, { recursive: true, force: true }));
  const repo = path.join(dir, "repo");
  const ran = path.join(dir, "ran.txt");
  const verify = path.join(repo, "scripts", "verify");
  fs.mkdirSync(path.join(verify, "checks.d"), { recursive: true });
  fs.mkdirSync(path.join(verify, "lib"));
  fs.copyFileSync(path.join(__dirname, "run-checks.sh"), path.join(verify, "run-checks.sh"));
  for (const lib of ["changed-paths.js", "run-check.sh", "tree-bytes.js"]) fs.copyFileSync(path.join(__dirname, "lib", lib), path.join(verify, "lib", lib));
  fs.writeFileSync(path.join(verify, "checks.d", "README"), "contract\n");
  fs.writeFileSync(path.join(verify, "checks.d", "50-ranged.sh"), `#!/usr/bin/env bash\n${check}\n`, { mode: 0o755 });
  fs.writeFileSync(path.join(repo, "data.txt"), "clean\n");
  const runEnv = { ...env, RAN: ran };
  const git = (...args) => {
    const result = spawnSync("git", args, { cwd: repo, encoding: "utf8", env: runEnv });
    assert.equal(result.status, 0, `git ${args.join(" ")}: ${result.stderr}`);
    return result.stdout.trim();
  };
  git("init", "-q", "-b", "lane");
  git("add", "-A");
  git("commit", "-q", "-m", "chore: seed");
  const run = (...args) => spawnSync("bash", [path.join(verify, "run-checks.sh"), ...args], { cwd: repo, encoding: "utf8", env: runEnv });
  const lines = () => (fs.existsSync(ran) ? fs.readFileSync(ran, "utf8").trim().split("\n") : []);
  return { repo, git, run, lines };
}

const RANGE_CHECK = "# run-checks: push-range\n# run-checks: runner scripts/build/build-paths.sh\n";

// The range changes the covered file two commits before the runner file, so the pushed commit's first parent holds
// neither: only the --staged run over the whole range can see docs/covered.md.
test("--range: an upgraded check still runs --staged over the range, so an earlier commit's covered change is seen", (t) => {
  const probe = RANGE_CHECK + [
    'echo "$1 head=$(git rev-parse HEAD) staged=$(git diff --cached --name-only | tr "\\n" ",")" >> "$RAN"',
    'if [ "$1" = --staged ] && git diff --cached --name-only | grep -qx docs/covered.md; then echo "COVERED-SEEN" >> "$RAN"; fi',
  ].join("\n");
  const { repo, git, run, lines } = sandbox(t, probe);
  fs.mkdirSync(path.join(repo, "scripts/build"), { recursive: true });
  fs.writeFileSync(path.join(repo, "scripts/build/build-paths.sh"), "#!/usr/bin/env bash\n");
  git("add", "-A");
  git("commit", "-q", "-m", "chore: build-paths");
  const base = git("rev-parse", "HEAD");
  for (const file of ["docs/covered.md", "docs/noise.md"]) {
    fs.mkdirSync(path.join(repo, "docs"), { recursive: true });
    fs.writeFileSync(path.join(repo, file), file + "\n");
    git("add", "-A");
    git("commit", "-q", "-m", "docs: " + file);
  }
  fs.appendFileSync(path.join(repo, "scripts/build/build-paths.sh"), "# a change\n");
  git("commit", "-q", "-am", "fix: build-paths");
  const tip = git("rev-parse", "HEAD");
  const result = run("--range", base, tip);
  assert.equal(result.status, 0, result.stderr);
  assert.ok(result.stderr.includes("run-checks: scripts/build/build-paths.sh changes how 50-ranged runs"), result.stderr);
  assert.deepEqual(lines(), [
    `--staged head=${base} staged=docs/covered.md,docs/noise.md,scripts/build/build-paths.sh,`,
    "COVERED-SEEN",
    `--all head=${tip} staged=`,
  ]);
});

test("--range: a case variant of a runner path still upgrades its check, so it cannot hide how the check runs", (t) => {
  const record = RANGE_CHECK + 'echo "${0##*/} $1 head=$(git rev-parse HEAD)" >> "$RAN"';
  const { repo, git, run, lines } = sandbox(t, record);
  const base = git("rev-parse", "HEAD");
  fs.mkdirSync(path.join(repo, "scripts/build"), { recursive: true });
  fs.writeFileSync(path.join(repo, "scripts/build/Build-Paths.sh"), "#!/usr/bin/env bash\n");
  git("add", "-A");
  git("commit", "-q", "-m", "fix(build): a case variant of build-paths");
  const tip = git("rev-parse", "HEAD");
  const result = run("--range", base, tip);
  assert.equal(result.status, 0, result.stderr);
  assert.match(result.stderr, /run-checks: scripts\/build\/Build-Paths\.sh changes how 50-ranged runs \(it is on its runner list\)/);
  assert.ok(lines().includes(`50-ranged.sh --all head=${tip}`), "the check did not run --all on the pushed commit: " + lines().join(" | "));
});
