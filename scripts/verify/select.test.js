const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const test = require("node:test");
const { SEALED } = require("../build/lib/test-env");

// select_staged is the one way a check says "nothing staged for me to judge" (scripts/verify/lib/select.sh, the shell
// adapter of select.js). These tests run bash and the real check scripts in a small git repo, so a missing helper
// fails an assertion and not the load of this file.
const VERIFY = __dirname;
const env = { ...process.env, GIT_CONFIG_GLOBAL: "/dev/null", GIT_CONFIG_NOSYSTEM: "1", GIT_AUTHOR_NAME: "Test", GIT_AUTHOR_EMAIL: "test@example.test", GIT_COMMITTER_NAME: "Test", GIT_COMMITTER_EMAIL: "test@example.test" };
for (const name of ["GIT_DIR", "GIT_INDEX_FILE", "GIT_WORK_TREE", "GIT_PREFIX", "PARENTODO_CHECK_ROOT", "PARENTODO_CHECK_SKIP_DIR", "PARENTODO_CHECK_NAME"]) delete env[name];

// A git repo (base files committed), then the given changes staged. checks: checks.d files to copy in; the whole lib
// folder is copied, so the repo works before and after the helper exists.
function sandbox(t, { base = {}, staged = {}, removed = [], checks = [] } = {}) {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "parentodo-select-"));
  t.after(() => fs.rmSync(dir, { recursive: true, force: true }));
  const repo = fs.realpathSync(dir);
  const put = (files) => {
    for (const [file, content] of Object.entries(files)) {
      fs.mkdirSync(path.dirname(path.join(repo, file)), { recursive: true });
      fs.writeFileSync(path.join(repo, file), content);
    }
  };
  const git = (...args) => {
    const result = spawnSync("git", args, { cwd: repo, encoding: "utf8", env });
    assert.equal(result.status, 0, "git " + args.join(" ") + ": " + result.stderr);
    return result.stdout;
  };
  git("init", "-q", "-b", "lane");
  fs.mkdirSync(path.join(repo, "scripts/verify/lib"), { recursive: true });
  for (const file of fs.readdirSync(path.join(VERIFY, "lib")).filter((f) => !f.endsWith(".test.js"))) {
    fs.copyFileSync(path.join(VERIFY, "lib", file), path.join(repo, "scripts/verify/lib", file));
  }
  for (const check of checks) {
    fs.mkdirSync(path.join(repo, "scripts/verify/checks.d"), { recursive: true });
    fs.copyFileSync(path.join(VERIFY, "checks.d", check), path.join(repo, "scripts/verify/checks.d", check));
  }
  put(base);
  git("add", "-A");
  git("commit", "-q", "-m", "base");
  put(staged);
  for (const file of removed) fs.rmSync(path.join(repo, file));
  git("add", "-A");
  return { repo, git, put };
}

// Runs a bash script that sources the helper from the repo. stdio 3 is the terminal descriptor the runner provides.
function bash(repo, body, extraEnv = {}) {
  const script = ["set -euo pipefail", "source scripts/verify/lib/select.sh", body, "echo AFTER"].join("\n");
  const result = spawnSync("bash", ["-c", script], { cwd: repo, encoding: "utf8", env: { ...env, ...extraEnv }, stdio: ["ignore", "pipe", "pipe", "pipe"] });
  return { status: result.status, stdout: result.stdout, stderr: result.stderr, fd3: result.output[3] ? result.output[3].toString() : "" };
}
const LIST = 'printf "[%s]\\n" "$' + '{SELECTED[@]}"';

const BASE = { "a.txt": "a\n", "dir/b.txt": "b\n", "dir/c.txt": "c\n", "other/d.txt": "d\n" };
const CHANGE = { "dir/b.txt": "b2\n", "other/d.txt": "d2\n", "dir/new file.txt": "n\n" };

test("select_staged returns the staged paths under the pathspecs in SELECTED, spaces kept, deletions only without --present", (t) => {
  const { repo } = sandbox(t, { base: BASE, staged: CHANGE, removed: ["dir/c.txt"] });
  const all = bash(repo, "select_staged DEMO -- dir/\n" + LIST);
  assert.equal(all.status, 0, all.stdout + all.stderr);
  assert.equal(all.stdout, "[dir/b.txt]\n[dir/c.txt]\n[dir/new file.txt]\nAFTER\n");
  assert.equal(all.fd3, "", "a selection records no skip");
  const present = bash(repo, "select_staged DEMO --present -- dir/\n" + LIST);
  assert.equal(present.stdout, "[dir/b.txt]\n[dir/new file.txt]\nAFTER\n");
  const deleted = bash(repo, "select_staged DEMO --deleted -- dir/\n" + LIST);
  assert.equal(deleted.stdout, "[dir/c.txt]\nAFTER\n");
  const everything = bash(repo, 'select_staged DEMO\nprintf "%s\\n" "$' + '{#SELECTED[@]}"');
  assert.equal(everything.stdout, "4\nAFTER\n", "no pathspec lists every staged path");
});

test("select_staged with nothing staged under the pathspecs ends the check with exit 0 and records the skip on descriptor 3", (t) => {
  const { repo } = sandbox(t, { base: BASE, staged: CHANGE });
  const result = bash(repo, "select_staged DEMO -- none/ docs/");
  assert.equal(result.status, 0, result.stdout + result.stderr);
  assert.equal(result.stdout, "", "the check ended before AFTER");
  assert.equal(result.fd3, "skipped: DEMO: nothing staged under none/ docs/\n");
});

test("a skip without descriptor 3 goes to stderr, so it is never silent", (t) => {
  const { repo } = sandbox(t, { base: BASE, staged: CHANGE });
  const script = "set -euo pipefail\nsource scripts/verify/lib/select.sh\nselect_staged DEMO -- none/\necho AFTER";
  const result = spawnSync("bash", ["-c", script], { cwd: repo, encoding: "utf8", env });
  assert.equal(result.status, 0, result.stdout + result.stderr);
  assert.equal(result.stdout, "");
  assert.equal(result.stderr, "skipped: DEMO: nothing staged under none/\n");
});

test("under the runner a skip is one file per check, overwritten on a rerun, and the terminal stays quiet", (t) => {
  const { repo } = sandbox(t, { base: BASE, staged: CHANGE });
  const skips = fs.mkdtempSync(path.join(os.tmpdir(), "parentodo-skips-"));
  t.after(() => fs.rmSync(skips, { recursive: true, force: true }));
  const runner = { PARENTODO_CHECK_SKIP_DIR: skips, PARENTODO_CHECK_NAME: "12-demo" };
  for (const round of [1, 2]) {
    const result = bash(repo, "select_staged DEMO -- none/", runner);
    assert.equal(result.status, 0, "round " + round + ": " + result.stdout + result.stderr);
    assert.equal(result.fd3 + result.stderr, "", "round " + round);
    assert.equal(fs.readFileSync(path.join(skips, "12-demo"), "utf8"), "skipped: DEMO: nothing staged under none/\n");
  }
  assert.deepEqual(fs.readdirSync(skips), ["12-demo"]);
  const selected = bash(repo, "select_staged DEMO -- dir/", runner);
  assert.equal(selected.status, 0);
  assert.equal(fs.readFileSync(path.join(skips, "12-demo"), "utf8"), "skipped: DEMO: nothing staged under none/\n", "a selection writes nothing");
});

// The listing fails: the index is garbage, so git cannot say what is staged. "git diff --cached --quiet && exit 0" falls
// through to the whole check on that error; the helper stops and says why.
test("a git failure fails the check closed with the check's ID, and records no skip", (t) => {
  const { repo } = sandbox(t, { base: BASE, staged: CHANGE });
  fs.writeFileSync(path.join(repo, ".git", "index"), "not an index\n");
  const skips = fs.mkdtempSync(path.join(os.tmpdir(), "parentodo-skips-"));
  t.after(() => fs.rmSync(skips, { recursive: true, force: true }));
  const result = bash(repo, "select_staged DEMO -- none/", { PARENTODO_CHECK_SKIP_DIR: skips, PARENTODO_CHECK_NAME: "12-demo" });
  assert.equal(result.status, 1, result.stdout + result.stderr);
  assert.match(result.stdout, /^DEMO: the staged paths could not be listed \(.+\) at scripts\/verify\/lib\/select\.js:1\. Fix: .+/m);
  assert.doesNotMatch(result.stdout, /AFTER/);
  assert.deepEqual(fs.readdirSync(skips), []);
});

test("a missing select.js is a finding too, not an exit 0", (t) => {
  const { repo } = sandbox(t, { base: BASE, staged: CHANGE });
  fs.rmSync(path.join(repo, "scripts/verify/lib/select.js"), { force: true });
  const result = bash(repo, "select_staged DEMO -- none/");
  assert.equal(result.status, 1, result.stdout + result.stderr);
  assert.match(result.stdout, /^DEMO: .+ at scripts\/verify\/lib\/select\.js:1\. Fix: /m);
  assert.doesNotMatch(result.stdout, /AFTER/);
});

test("the node twin returns run or skip and throws a finding on a git failure", (t) => {
  const { repo } = sandbox(t, { base: BASE, staged: CHANGE });
  const call = (pathspecs) => spawnSync(process.execPath, ["-e", "const { selectStaged } = require(process.argv[1]); try { console.log(JSON.stringify(selectStaged({ root: process.argv[2], id: 'DEMO', pathspecs: JSON.parse(process.argv[3]), env: {} }))); } catch (e) { console.log('THROWN ' + e.message); }", path.join(repo, "scripts/verify/lib/select.js"), repo, JSON.stringify(pathspecs)], { encoding: "utf8", env, stdio: ["ignore", "pipe", "pipe", "pipe"] });
  assert.deepEqual(JSON.parse(call(["dir/"]).stdout), { kind: "run", paths: ["dir/b.txt", "dir/new file.txt"], scope: "staged" });
  const skipped = call(["none/"]);
  assert.deepEqual(JSON.parse(skipped.stdout), { kind: "skip", reason: "DEMO: nothing staged under none/" });
  assert.equal(skipped.output[3].toString(), "skipped: DEMO: nothing staged under none/\n", "the node twin records the skip on descriptor 3");
  fs.writeFileSync(path.join(repo, ".git", "index"), "not an index\n");
  assert.match(call(["none/"]).stdout, /^THROWN DEMO: the staged paths could not be listed \(.+\) at scripts\/verify\/lib\/select\.js:1\. Fix: /);
});

// Second attack (2026-11-27): 21, 73 and 75 handed SELECTED to their logic as the files to judge, so a commit that
// staged only that logic, or this helper, judged the staged file as a subject and nothing that was in the tree.
test("SELECT_SCOPE is all when a selected path is the helper's or the check's own, with or without pathspecs, and staged otherwise", (t) => {
  const SCOPE = 'printf "scope=%s\\n" "$SELECT_SCOPE"';
  const plain = sandbox(t, { base: BASE, staged: CHANGE });
  assert.equal(bash(plain.repo, SCOPE).stdout, "scope=staged\nAFTER\n", "set when the helper is sourced, so set -u can read it before any call");
  assert.equal(bash(plain.repo, "select_staged DEMO -- dir/\n" + SCOPE).stdout, "scope=staged\nAFTER\n");
  assert.equal(bash(plain.repo, "select_staged DEMO\n" + SCOPE).stdout, "scope=staged\nAFTER\n");

  for (const helper of ["scripts/verify/lib/select.js", "scripts/verify/lib/select.sh", "scripts/verify/lib/changed-paths.js"]) {
    const own = sandbox(t, { base: BASE, staged: CHANGE, removed: ["dir/c.txt"] });
    fs.appendFileSync(path.join(own.repo, helper), helper.endsWith(".sh") ? "\n# edited\n" : "\n// edited\n");
    own.git("add", helper);
    assert.equal(bash(own.repo, "select_staged DEMO -- dir/\n" + SCOPE).stdout, "scope=all\nAFTER\n", helper + " with pathspecs");
    assert.equal(bash(own.repo, "select_staged DEMO\n" + SCOPE).stdout, "scope=all\nAFTER\n", helper + " with no pathspec");
    // Every call sets it: the second selection holds only the deleted file, which is none of the check's own.
    assert.equal(bash(own.repo, "select_staged DEMO -- dir/\nselect_staged DEMO --deleted -- dir/\n" + LIST + "\n" + SCOPE).stdout, "[dir/c.txt]\nscope=staged\nAFTER\n", helper + " on a second call");
  }
});

test("the node twin says scope all for a staged script that the check's logic loads in turn", (t) => {
  const check = "scripts/verify/checks.d/40-demo.sh";
  const base = {
    ...BASE,
    [check]: "#!/usr/bin/env bash\nset -euo pipefail\nexec node scripts/verify/check-demo.js\n",
    "scripts/verify/check-demo.js": 'const rules = require("./demo-rules");\nconsole.log(rules.length);\n',
    "scripts/verify/demo-rules.js": 'module.exports = require("./demo/words.json");\n',
    "scripts/verify/demo/words.json": "[]\n",
  };
  const call = (repo) => JSON.parse(spawnSync(process.execPath, ["-e", "const { selectStaged } = require(process.argv[1]); console.log(JSON.stringify(selectStaged({ root: process.argv[2], id: 'DEMO', own: [process.argv[3]], env: {} })));", path.join(repo, "scripts/verify/lib/select.js"), repo, check], { encoding: "utf8", env }).stdout);
  for (const [staged, scope] of [["scripts/verify/demo-rules.js", "all"], ["scripts/verify/demo/words.json", "all"], ["scripts/verify/check-demo.js", "all"], [check, "all"], ["dir/b.txt", "staged"]]) {
    const { repo } = sandbox(t, { base, staged: { [staged]: staged.endsWith(".json") ? "[1]\n" : staged.endsWith(".txt") ? "b2\n" : base[staged] + (staged.endsWith(".sh") ? "# edited\n" : "// edited\n") } });
    assert.deepEqual(call(repo), { kind: "run", paths: [staged], scope }, staged);
  }
});

// Third attack (2026-11-27): --present drops a deleted path, so a commit that deleted a check's logic selected nothing
// and the check skipped. A deleted own path is a run with scope all, whatever side the check asked for.
test("a staged deletion of an own path is a run with scope all under --present, though it selects no path", (t) => {
  const check = "scripts/verify/checks.d/40-demo.sh";
  const base = {
    ...BASE,
    [check]: "#!/usr/bin/env bash\nset -euo pipefail\nexec node scripts/verify/check-demo.js\n",
    "scripts/verify/check-demo.js": 'const rules = require("./demo-rules");\nconsole.log(rules.length);\n',
    "scripts/verify/demo-rules.js": 'module.exports = require("./demo/words.json");\n',
    "scripts/verify/demo/words.json": "[]\n",
  };
  const call = (repo, side) => JSON.parse(spawnSync(process.execPath, ["-e", "const { selectStaged } = require(process.argv[1]); console.log(JSON.stringify(selectStaged({ root: process.argv[2], id: 'DEMO', own: [process.argv[3]], side: process.argv[4], env: {} })));", path.join(repo, "scripts/verify/lib/select.js"), repo, check, side], { encoding: "utf8", env, stdio: ["ignore", "pipe", "pipe", "pipe"] }).stdout);
  const COUNT = 'printf "paths=%s scope=%s\\n" "$' + '{#SELECTED[@]}" "$SELECT_SCOPE"';
  for (const gone of ["scripts/verify/check-demo.js", "scripts/verify/demo-rules.js", "scripts/verify/demo/words.json", "scripts/verify/lib/changed-paths.js"]) {
    const { repo } = sandbox(t, { base, removed: [gone] });
    // The lister is deleted in the repo, so these calls load the helper of this checkout on that repo.
    const helper = (side) => JSON.parse(spawnSync(process.execPath, ["-e", "const { selectStaged } = require(process.argv[1]); console.log(JSON.stringify(selectStaged({ root: process.argv[2], id: 'DEMO', own: [process.argv[3]], side: process.argv[4], env: {} })));", path.join(VERIFY, "lib/select.js"), repo, check, side], { encoding: "utf8", env, stdio: ["ignore", "pipe", "pipe", "pipe"] }).stdout);
    assert.deepEqual(helper("present"), { kind: "run", paths: [], scope: "all" }, gone + ", the paths the commit still has");
    assert.deepEqual(helper("all"), { kind: "run", paths: [gone], scope: "all" }, gone + ", every path");
    assert.deepEqual(helper("deleted"), { kind: "run", paths: [gone], scope: "all" }, gone + ", the deleted paths");
  }
  const logic = sandbox(t, { base, removed: ["scripts/verify/demo-rules.js"] });
  const shell = bash(logic.repo, "select_staged DEMO --present\n" + COUNT, { PARENTODO_CHECK_NAME: "40-demo" });
  assert.equal(shell.stdout, "paths=0 scope=all\nAFTER\n", shell.stderr + shell.fd3);
  const narrowed = bash(logic.repo, "select_staged DEMO --present -- dir/\n" + COUNT, { PARENTODO_CHECK_NAME: "40-demo" });
  assert.equal(narrowed.stdout, "paths=0 scope=all\nAFTER\n", narrowed.stderr + narrowed.fd3);

  // The test beside an own script counts once the commit deletes it; an edit of it does not.
  const tested = { ...base, "scripts/verify/check-demo.test.js": "// a test\n", "scripts/verify/other.test.js": "// a test\n" };
  const beside = sandbox(t, { base: tested, removed: ["scripts/verify/check-demo.test.js"] });
  assert.deepEqual(call(beside.repo, "present"), { kind: "run", paths: [], scope: "all" }, "the deleted test beside the logic");
  const edited = sandbox(t, { base: tested, staged: { "scripts/verify/check-demo.test.js": "// a test, edited\n" } });
  assert.deepEqual(call(edited.repo, "present"), { kind: "run", paths: ["scripts/verify/check-demo.test.js"], scope: "staged" }, "the edited test beside the logic");
  const stray = sandbox(t, { base: tested, removed: ["scripts/verify/other.test.js"] });
  assert.deepEqual(call(stray.repo, "present"), { kind: "skip", reason: "DEMO: nothing staged" }, "a deleted test beside no own script");

  const other = sandbox(t, { base, removed: ["dir/c.txt"] });
  assert.deepEqual(call(other.repo, "present"), { kind: "skip", reason: "DEMO: nothing staged" }, "a deleted path that is none of the check's own is still nothing to judge");
});

test("the runner's skip folder names are sealed from the children of a script test", () => {
  assert.ok(SEALED.includes("PARENTODO_CHECK_SKIP_DIR"), "PARENTODO_CHECK_SKIP_DIR");
  assert.ok(SEALED.includes("PARENTODO_CHECK_NAME"), "PARENTODO_CHECK_NAME");
});

// --- the four checks that selected with "grep ... || exit 0" ---
// grep exits 2 on an error, and "|| exit 0" read that as "nothing triggers". The fixture has a real violation (the
// stubbed judge prints JUDGED and exits 1) and a grep that fails: the check must run its judge.
const JUDGE = (what) => "console.log('" + what + " JUDGED');\nprocess.exit(1);\n";
const TOKEN_DIR = "parentodo-ios/Parentodo/Sources/DesignSystem/Tokens";
const TOKEN_FILES = ["tokens/tokens.json", TOKEN_DIR + "/DSColor.swift", TOKEN_DIR + "/DSFont.swift", TOKEN_DIR + "/DSDimension.swift", "scripts/tools/token-contrast-pairs.json", "scripts/tools/token-contrast-baseline.json"];
const GREP_CHECKS = {
  "41-tokens.sh": {
    base: { ...Object.fromEntries(TOKEN_FILES.map((f) => [f, "{}\n"])), "scripts/tools/generate-tokens.js": JUDGE("TOKENS"), "scripts/tools/check-token-contrast.js": JUDGE("TOKENS") },
    runs: ["tokens/tokens.json", TOKEN_DIR + "/DSColor.swift", TOKEN_DIR + "/Anything.swift", "scripts/tools/generate-tokens.js", "scripts/tools/generate-tokens-extra.js", "scripts/tools/check-token-contrast.js", "scripts/tools/token-contrast.js", "scripts/tools/token-contrast-pairs.json"],
    skips: ["tokens.json", "tokensX/a.json", "parentodo-ios/Parentodo/Sources/DesignSystem/Other.swift", "scripts/tools/generate-other.js", "docs/a.md"],
  },
  "70-skill-references.sh": {
    base: { "scripts/verify/check-skill-references.js": JUDGE("SKILL-REFS") },
    runs: [".agents/skills/x/SKILL.md", "parentodo-ios/ParentodoTests/FooTests.swift", "parentodo-ios/ParentodoUITests/FooUITests.swift", "scripts/a.sh", "parentodo-ios/App.swift"],
    skips: ["parentodo-ios/Parentodo/Sources/a.swift", "parentodo-ios/sub/x.swift", "parentodo-ios/App.swiftx", ".agents/skillsX/a", "docs/a.md"],
  },
  "71-skill-links.sh": {
    base: { "scripts/verify/check-skill-links.js": JUDGE("SKILLS-LINKED") },
    runs: [".agents/skills/x/SKILL.md", ".claude/skills/x"],
    skips: [".claude/settings.json", ".agents/skillsX/a", "docs/a.md"],
  },
  "72-claude-settings.sh": {
    base: { "scripts/verify/check-claude-settings.js": JUDGE("CLAUDE-SETTINGS") },
    runs: [".claude/settings.json", "scripts/verify/agent-command-policy.js", "scripts/verify/agent-command-shell.js", "scripts/verify/agent-command-rules.js"],
    skips: ["scripts/verify/agent-command-policy.js.bak", "scripts/verify/agent-command-policyx.js", ".claudeX/a", "docs/a.md"],
  },
};

function runCheck(repo, check, extraEnv = {}) {
  return spawnSync("bash", [path.join(repo, "scripts/verify/checks.d", check), "--staged"], { cwd: repo, encoding: "utf8", env: { ...env, ...extraEnv } });
}

for (const [check, spec] of Object.entries(GREP_CHECKS)) {
  test(check + " --staged runs its judge on a path of each trigger and skips the near misses", (t) => {
    for (const file of spec.runs) {
      const { repo } = sandbox(t, { base: spec.base, staged: { [file]: "changed\n" }, checks: [check] });
      const result = runCheck(repo, check);
      assert.match(result.stdout + result.stderr, /JUDGED/, file + " must run the check: " + result.stdout + result.stderr);
    }
    for (const file of spec.skips) {
      const { repo } = sandbox(t, { base: spec.base, staged: { [file]: "changed\n" }, checks: [check] });
      const result = runCheck(repo, check);
      assert.equal(result.status, 0, file + " must skip: " + result.stdout + result.stderr);
      assert.doesNotMatch(result.stdout + result.stderr, /JUDGED/, file);
    }
  });

  test(check + " --staged does not read a failing grep as nothing to judge", (t) => {
    const bin = fs.mkdtempSync(path.join(os.tmpdir(), "parentodo-select-bin-"));
    t.after(() => fs.rmSync(bin, { recursive: true, force: true }));
    fs.writeFileSync(path.join(bin, "grep"), "#!/bin/sh\necho 'grep: simulated read error' >&2\nexit 2\n", { mode: 0o755 });
    const { repo } = sandbox(t, { base: spec.base, staged: { [spec.runs[0]]: "changed\n" }, checks: [check] });
    const result = runCheck(repo, check, { PATH: bin + path.delimiter + process.env.PATH });
    assert.equal(result.status, 1, "grep exit 2 used to pass: " + result.stdout + result.stderr);
    assert.match(result.stdout + result.stderr, /JUDGED/);
  });
}

// 12-project-yml.sh: "git diff --cached --quiet -- yml && exit 0" runs the whole check when git fails, and a valid file
// passed. The helper cannot list the staged paths, so the check stops and names the cause.
const VALID_YML = [
  "name: Demo",
  "targets:",
  "  App:",
  "    preBuildScripts:",
  '      - name: "[Hooks] Arm git hooks"',
  '        script: "true"',
  "        basedOnDependencyAnalysis: false",
  "    settings:",
  "      base:",
  "        PRODUCT_BUNDLE_IDENTIFIER: com.example.app",
  "",
].join("\n");

test("12-project-yml.sh --staged fails closed when git cannot list the staged paths, where it used to judge on", (t) => {
  const { repo } = sandbox(t, { base: { "parentodo-ios/project.yml": VALID_YML }, staged: { "parentodo-ios/project.yml": VALID_YML + "# edit\n" }, checks: ["12-project-yml.sh"] });
  const good = runCheck(repo, "12-project-yml.sh");
  assert.equal(good.status, 0, good.stdout + good.stderr);
  fs.writeFileSync(path.join(repo, ".git", "index"), "not an index\n");
  const result = runCheck(repo, "12-project-yml.sh");
  assert.equal(result.status, 1, result.stdout + result.stderr);
  assert.match(result.stdout + result.stderr, /^PROJECT-YML: the staged paths could not be listed \(.+\) at scripts\/verify\/lib\/select\.js:1\. Fix: /m);
});

test("12-project-yml.sh --staged with no staged yml records a skip and --all still judges", (t) => {
  const { repo } = sandbox(t, { base: { "parentodo-ios/project.yml": VALID_YML }, staged: { "docs/a.md": "x\n" }, checks: ["12-project-yml.sh"] });
  const skipped = runCheck(repo, "12-project-yml.sh");
  assert.equal(skipped.status, 0, skipped.stdout + skipped.stderr);
  assert.match(skipped.stderr, /^skipped: PROJECT-YML: nothing staged under parentodo-ios\/project\.yml$/m);
  fs.writeFileSync(path.join(repo, "parentodo-ios/project.yml"), "bundleIdPrefix: x\n");
  const all = spawnSync("bash", [path.join(repo, "scripts/verify/checks.d/12-project-yml.sh"), "--all"], { cwd: repo, encoding: "utf8", env });
  assert.equal(all.status, 1, all.stdout + all.stderr);
  assert.match(all.stdout, /^PROJECT-YML: bundleIdPrefix /m);
});
