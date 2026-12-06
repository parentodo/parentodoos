// FUNCTIONS:TESTS --staged with a clean index judges nothing and exits 0 (#190 B1). Before d05592dd2 it set its EXIT
// trap before select_staged, whose "nothing staged" exit then ran that trap with completed unset, so it exited 1.
const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const test = require("node:test");

const SCRIPTS = path.join(__dirname, "..");
const CHECK = "scripts/verify/checks.d/50-functions-tests.sh";
const env = { ...process.env, GIT_CONFIG_GLOBAL: "/dev/null", GIT_CONFIG_NOSYSTEM: "1", GIT_AUTHOR_NAME: "Test", GIT_AUTHOR_EMAIL: "test@example.test", GIT_COMMITTER_NAME: "Test", GIT_COMMITTER_EMAIL: "test@example.test" };
for (const name of ["GIT_DIR", "GIT_INDEX_FILE", "GIT_WORK_TREE", "GIT_PREFIX", "PARENTODO_CHECK_SKIP_DIR", "PARENTODO_CHECK_NAME", "NODE_TEST_CONTEXT"]) delete env[name];

test("50-functions-tests.sh --staged with nothing staged exits 0 and says it skipped", (t) => {
  const repo = fs.realpathSync(fs.mkdtempSync(path.join(os.tmpdir(), "parentodo-functions-staged-")));
  t.after(() => fs.rmSync(repo, { recursive: true, force: true }));
  const copy = (rel) => {
    fs.mkdirSync(path.dirname(path.join(repo, rel)), { recursive: true });
    fs.copyFileSync(path.join(SCRIPTS, "..", rel), path.join(repo, rel));
  };
  for (const file of fs.readdirSync(path.join(SCRIPTS, "verify/lib")).filter((name) => !name.endsWith(".test.js"))) copy(`scripts/verify/lib/${file}`);
  for (const rel of [CHECK, "scripts/build/lib/functions-deps.sh", "scripts/build/lib/proc-start.sh"]) copy(rel);
  const git = (...args) => assert.equal(spawnSync("git", args, { cwd: repo, encoding: "utf8", env }).status, 0, `git ${args.join(" ")}`);
  git("init", "-q", "-b", "lane");
  git("add", "-A");
  git("commit", "-q", "-m", "base");

  const result = spawnSync(path.join(repo, CHECK), ["--staged"], {
    cwd: repo, encoding: "utf8", env: { ...env, PARENTODO_CHECK_ROOT: repo }, stdio: ["ignore", "pipe", "pipe", "pipe"],
  });
  const said = `${result.stdout}${result.stderr}${result.output[3] || ""}`;
  assert.equal(result.status, 0, said);
  assert.match(said, /^skipped: FUNCTIONS/m);
});
