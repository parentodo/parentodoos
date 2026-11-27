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
const HELPERS = ["scripts/verify/lib/select.js", "scripts/verify/lib/select.sh", "scripts/verify/lib/changed-paths.js"];
const REPO = path.join(VERIFY, "..", "..");

// The scripts a check runs or sources, read here from its text and not through select.js: every word outside a comment
// line that ends in .js, .mjs or .sh. A word this test cannot place in the repo fails the test, so a new way of
// writing a script path cannot leave that script out of the list unnoticed.
// A path written from a folder the check changed into first, which neither reading can place by itself.
const AFTER_CD = { "50-functions-tests.sh": { "tools/unit-tests.js": "functions/tools/unit-tests.js" } };
function logicOf(check) {
  const code = fs.readFileSync(path.join(CHECKS, check), "utf8").split("\n").filter((line) => !/^\s*#/.test(line)).join("\n");
  const found = new Set();
  for (const word of code.match(/[^\s"'`=<>|&;:()$]+\.(?:js|mjs|sh)(?![\w-])/g) || []) {
    const inRepo = /(?:^|\/)((?:scripts|functions)\/.*)$/.exec(word);
    if (inRepo) found.add(inRepo[1]);
    else if (AFTER_CD[check]?.[word]) found.add(AFTER_CD[check][word]);
    // "$(dirname "$0")/../x.js": a path from the check's folder.
    else if (word.startsWith("/")) found.add(path.posix.join("scripts/verify/checks.d", word));
    // A bare check name is a mention in a message ("usage: 12-project-yml.sh"), not a path the shell can run.
    else assert.ok(fs.existsSync(path.join(CHECKS, word)), `${check} names the script ${word} in a form this test cannot place in the repo`);
  }
  found.delete(`scripts/verify/checks.d/${check}`);
  for (const helper of HELPERS) found.delete(helper);
  return [...found].filter((file) => fs.existsSync(path.join(REPO, file))).sort();
}
// A check's derived cache goes to a temp folder (11 builds its checker under the build volume).
const VOLUME = fs.mkdtempSync(path.join(os.tmpdir(), "parentodo-select-own-volume-"));
test.after(() => fs.rmSync(VOLUME, { recursive: true, force: true }));
const env = { ...process.env, PARENTODO_BUILD_VOLUME_ROOT: VOLUME, GIT_CONFIG_GLOBAL: "/dev/null", GIT_CONFIG_NOSYSTEM: "1", GIT_AUTHOR_NAME: "Test", GIT_AUTHOR_EMAIL: "test@example.test", GIT_COMMITTER_NAME: "Test", GIT_COMMITTER_EMAIL: "test@example.test" };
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
  for (const file of new Set([`scripts/verify/checks.d/${check}`, edited])) {
    fs.mkdirSync(path.dirname(path.join(repo, file)), { recursive: true });
    fs.copyFileSync(path.join(REPO, file), path.join(repo, file), fs.constants.COPYFILE_FICLONE);
    fs.chmodSync(path.join(repo, file), fs.statSync(path.join(REPO, file)).mode & 0o777);
  }
  git("add", "-A");
  git("commit", "-q", "-m", "base");
  // A comment valid in the file's language: a syntax error would make the check fail, which is a verdict of its own.
  fs.appendFileSync(path.join(repo, edited), /\.m?js$/.test(edited) ? "\n// edited\n" : "\n# edited\n");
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

// Pre-review attack A5 (2026-11-27): a commit that staged only the node file a check runs skipped the check.
test("the scripts a check runs or sources are read from its text", () => {
  const known = {
    "13-doc-source-paths.sh": "scripts/verify/check-doc-source-paths.sh",
    "30-verify-arch-parity.sh": "scripts/verify/check-verify-arch-parity.js",
    "31-arch-ratchet-raise.sh": "scripts/verify/check-arch-ratchet-raise.js",
    "32-arch-baseline-sites.sh": "scripts/verify/checks.d/11-architecture.sh",
    "71-skill-links.sh": "scripts/verify/check-skill-links.js",
    "72-claude-settings.sh": "scripts/verify/check-claude-settings.js",
  };
  for (const [check, logic] of Object.entries(known)) assert.ok(logicOf(check).includes(logic), `${check}: ${logic} in ${logicOf(check).join(" ")}`);
});

for (const check of callers) {
  for (const edited of [`scripts/verify/checks.d/${check}`, ...HELPERS, ...logicOf(check)]) {
    for (const runner of [false, true]) {
      test(`${check} judges when only ${edited === `scripts/verify/checks.d/${check}` || HELPERS.includes(edited) ? path.basename(edited) : edited} is staged (${runner ? "under the runner" : "run by hand"})`, (t) => {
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
