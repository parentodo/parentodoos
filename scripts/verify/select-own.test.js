const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const test = require("node:test");

// A check that calls select_staged judges its own script and the helper: staging only the check, select.js or select.sh
// must never record "skipped: ...". 12, 32 and 41 did, because their pathspecs named the files they read and not
// themselves (a commit that edited the check was green without a verdict). The list of callers comes from checks.d.
const VERIFY = __dirname;
const CHECKS = path.join(VERIFY, "checks.d");
const callers = fs.readdirSync(CHECKS).filter((name) => name.endsWith(".sh") && /\bselect_staged\b/.test(fs.readFileSync(path.join(CHECKS, name), "utf8"))).sort();
const HELPERS = ["scripts/verify/lib/select.js", "scripts/verify/lib/select.sh"];
const env = { ...process.env, GIT_CONFIG_GLOBAL: "/dev/null", GIT_CONFIG_NOSYSTEM: "1", GIT_AUTHOR_NAME: "Test", GIT_AUTHOR_EMAIL: "test@example.test", GIT_COMMITTER_NAME: "Test", GIT_COMMITTER_EMAIL: "test@example.test" };
for (const name of ["GIT_DIR", "GIT_INDEX_FILE", "GIT_WORK_TREE", "GIT_PREFIX", "PARENTODO_CHECK_ROOT", "PARENTODO_CHECK_SKIP_DIR", "PARENTODO_CHECK_NAME"]) delete env[name];

// A repo that holds the check and the lib folder, committed, with one tracked file edited and staged.
function repoWith(t, check, edited) {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "parentodo-select-own-"));
  t.after(() => fs.rmSync(dir, { recursive: true, force: true }));
  const repo = fs.realpathSync(dir);
  const git = (...args) => {
    const result = spawnSync("git", args, { cwd: repo, encoding: "utf8", env });
    assert.equal(result.status, 0, "git " + args.join(" ") + ": " + result.stderr);
  };
  git("init", "-q", "-b", "lane");
  fs.mkdirSync(path.join(repo, "scripts/verify/lib"), { recursive: true });
  fs.mkdirSync(path.join(repo, "scripts/verify/checks.d"), { recursive: true });
  for (const file of fs.readdirSync(path.join(VERIFY, "lib")).filter((f) => !f.endsWith(".test.js"))) fs.copyFileSync(path.join(VERIFY, "lib", file), path.join(repo, "scripts/verify/lib", file));
  fs.copyFileSync(path.join(CHECKS, check), path.join(repo, "scripts/verify/checks.d", check), fs.constants.COPYFILE_FICLONE);
  fs.chmodSync(path.join(repo, "scripts/verify/checks.d", check), 0o755);
  git("add", "-A");
  git("commit", "-q", "-m", "base");
  // A comment valid in the file's language: a syntax error would make the check fail, which is a verdict of its own.
  fs.appendFileSync(path.join(repo, edited), edited.endsWith(".js") ? "\n// edited\n" : "\n# edited\n");
  git("add", edited);
  return repo;
}

// The check runs by hand (no runner variables) and under the runner's skip folder; either way no skip may be recorded.
function skipsOf(repo, check, runner) {
  const skips = fs.mkdtempSync(path.join(os.tmpdir(), "parentodo-select-skips-"));
  const extra = runner ? { PARENTODO_CHECK_SKIP_DIR: skips, PARENTODO_CHECK_NAME: check.replace(/\.sh$/, "") } : {};
  const result = spawnSync("bash", [path.join(repo, "scripts/verify/checks.d", check), "--staged"], { cwd: repo, encoding: "utf8", env: { ...env, ...extra, PARENTODO_CHECK_ROOT: repo }, stdio: ["ignore", "pipe", "pipe", "pipe"], timeout: 600000 });
  const recorded = fs.readdirSync(skips).map((name) => fs.readFileSync(path.join(skips, name), "utf8")).join("");
  fs.rmSync(skips, { recursive: true, force: true });
  return [result.stdout, result.stderr, result.output[3] ? result.output[3].toString() : "", recorded].join("");
}

test("the callers of select_staged are found in checks.d", () => {
  for (const known of ["12-project-yml.sh", "32-arch-baseline-sites.sh", "41-tokens.sh"]) assert.ok(callers.includes(known), known + " in " + callers.join(" "));
});

for (const check of callers) {
  for (const edited of [`scripts/verify/checks.d/${check}`, ...HELPERS]) {
    for (const runner of [false, true]) {
      test(`${check} judges when only ${path.basename(edited)} is staged (${runner ? "under the runner" : "run by hand"})`, (t) => {
        const repo = repoWith(t, check, edited);
        const out = skipsOf(repo, check, runner);
        assert.doesNotMatch(out, /skipped:/, out);
      });
    }
  }
}

test("a staged file that is none of the check's own, nor under its pathspecs, is still a skip", (t) => {
  const repo = repoWith(t, "12-project-yml.sh", "scripts/verify/checks.d/12-project-yml.sh");
  spawnSync("git", ["reset", "-q"], { cwd: repo, env });
  fs.writeFileSync(path.join(repo, "unrelated.txt"), "x\n");
  spawnSync("git", ["add", "unrelated.txt"], { cwd: repo, env });
  assert.match(skipsOf(repo, "12-project-yml.sh", true), /skipped: PROJECT-YML: nothing staged under parentodo-ios\/project\.yml/);
});
