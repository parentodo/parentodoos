"use strict";
const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const { changedPaths, isHarness, symlinkProblems } = require("./changed-paths");

const env = { ...process.env, GIT_CONFIG_GLOBAL: "/dev/null", GIT_CONFIG_NOSYSTEM: "1", GIT_AUTHOR_NAME: "t", GIT_AUTHOR_EMAIL: "t@example.test", GIT_COMMITTER_NAME: "t", GIT_COMMITTER_EMAIL: "t@example.test" };
for (const name of ["GIT_DIR", "GIT_INDEX_FILE", "GIT_WORK_TREE"]) delete env[name];

// A repo whose second commit moves Sources/A.swift out of Sources, edits b.md and deletes c.md, with the same change
// also staged on top of the first commit in a second checkout of it.
function repo(t) {
  const root = fs.realpathSync(fs.mkdtempSync(path.join(os.tmpdir(), "changed-paths-")));
  t.after(() => fs.rmSync(root, { recursive: true, force: true }));
  const git = (...args) => {
    const run = spawnSync("git", args, { cwd: root, encoding: "utf8", env });
    assert.equal(run.status, 0, args.join(" ") + ": " + run.stderr);
    return run.stdout.trim();
  };
  const put = (rel, text) => {
    fs.mkdirSync(path.dirname(path.join(root, rel)), { recursive: true });
    fs.writeFileSync(path.join(root, rel), text);
  };
  git("init", "-q");
  put("Sources/A.swift", "struct A {}\n".repeat(20));
  put("b.md", "b\n");
  put("c.md", "c\n");
  git("add", "-A");
  git("commit", "-qm", "base");
  fs.mkdirSync(path.join(root, "Moved"));
  git("mv", "Sources/A.swift", "Moved/A.swift");
  put("b.md", "b2\n");
  git("add", "b.md");
  git("rm", "-q", "c.md");
  return { root, git };
}

// Review r5 of hooks-targeted: "git mv" out of a folder listed only the new path, and a check that triggers on the
// folder passed --staged.
test("a rename counts as its old and its new path, staged and between commits", (t) => {
  const { root, git } = repo(t);
  const every = ["Moved/A.swift", "Sources/A.swift", "b.md", "c.md"];
  assert.deepEqual(changedPaths({ root, staged: true }).sort(), every);
  git("commit", "-qm", "move");
  assert.deepEqual(changedPaths({ root, from: "HEAD^", to: "HEAD" }).sort(), every);
  assert.deepEqual(changedPaths({ root, from: "HEAD^..HEAD" }).sort(), every);
  assert.deepEqual(changedPaths({ root, from: "HEAD^" }).sort(), every, "from alone compares the working tree");
});

test("side present keeps what the new side holds, deleted the paths that left, and pathspecs limit both", (t) => {
  const { root } = repo(t);
  assert.deepEqual(changedPaths({ root, staged: true, side: "present" }).sort(), ["Moved/A.swift", "b.md"]);
  assert.deepEqual(changedPaths({ root, staged: true, side: "deleted" }).sort(), ["Sources/A.swift", "c.md"]);
  assert.deepEqual(changedPaths({ root, staged: true, paths: ["Sources/*.swift"] }), ["Sources/A.swift"]);
});

test("the command line prints the same list, one per line or NUL-separated, and refuses an unknown argument", (t) => {
  const { root } = repo(t);
  const cli = (...args) => spawnSync(process.execPath, [path.join(__dirname, "changed-paths.js"), ...args], { cwd: root, encoding: "utf8", env });
  assert.equal(cli("--staged", "--", "*.md").stdout, "b.md\nc.md\n");
  assert.equal(cli("--staged", "--deleted", "-z").stdout, "Sources/A.swift\0c.md\0");
  const bad = cli("--cached");
  assert.equal(bad.status, 2);
  assert.match(bad.stderr, /^CHANGED_PATHS: changed-paths\.js: unknown argument --cached/);
  assert.equal(cli("--from", "NOT-A-REV").status, 2, "a git failure is an error, never an empty list");
});

// Review r6 of hooks-targeted: a change to scripts/build/build-paths.sh, which checks 11 and 50 run, passed a lane push
// because no trigger list named it. Everything a check can load is harness, and a harness change runs every check.
test("isHarness takes every script but the script tests and scripts/tools, the hooks, package files, agent settings and functions tooling", () => {
  for (const rel of ["scripts/build/build-paths.sh", "scripts/build/lib/functions-deps.sh", "scripts/tools/generate-tokens.js", "scripts/verify/checks.d/10-swiftlint.sh",
    "scripts/build/git-hooks/pre-push", "scripts/build/git-hooks.fixture.js", ".githooks/pre-commit", "package.json", "package-lock.json", "scripts/package.json",
    ".claude/settings.json", ".claude/settings.local.json", "functions/tools/unit-tests.js", "scripts/tools/package.json"]) assert.ok(isHarness(rel), rel);
  for (const rel of ["scripts/verify/run-checks.test.js", "functions/src/index.js", "functions/test/a.test.js", "functions/package.json", "docs/a.md", "parentodo-ios/project.yml", ".claude/skills/x/SKILL.md", "README.md"]) {
    assert.ok(!isHarness(rel), rel);
  }
});

// The imac pre-push of feat/guide-unsubscribe-script (343a161a) changed only scripts/tools/unsubscribe-legacy-guides-order.js,
// its test and a docs file, and ran every functions test for 36+ minutes: all of scripts/tools counted as harness, although
// no check, hook or check helper names that file. Only the scripts/tools files that one of them names are harness.
test("a scripts/tools file that no check, hook or check helper names is not harness, and one that a check runs is", () => {
  for (const rel of ["scripts/tools/unsubscribe-legacy-guides-order.js", "scripts/tools/migrate-inclusive-window-end.js", "scripts/tools/calendar-oracle/ops.py", "scripts/tools/new-tool.js"]) {
    assert.ok(!isHarness(rel), rel);
  }
  for (const rel of ["scripts/tools/generate-tokens.js", "scripts/tools/validate-siri-artifact.js"]) assert.ok(isHarness(rel), rel);
});

// Every file reachable from a check by a path it names (a node or shell script it runs or sources, a module it
// requires, "$(dirname "$0")/.." or "$root/" forms included) is harness. The reach stops at files the checks judge.
const SUBJECTS = [
  { re: /^functions\/(src|test)\//, why: "the functions code that check 50 tests and its tracer names" },
  { re: /^\.claude\/hooks\//, why: "the agent hooks that check 72 reads as data" },
];
// Named paths that are no file, each read on purpose. A new one fails the walk: a helper that moved, or a name the walk
// reads wrong, would hide everything that helper runs.
const KNOWN_MISSING = [
  { path: "scripts/verify/src/telemetry", namedBy: "scripts/verify/check-functions-telemetry.js",
    why: "the check searches functions/index.js for the text require(\"./src/telemetry\") and prints it in a finding; it requires nothing" },
];
test("every file a check, the runner, a hook or the agent settings run, source or require is in the harness", () => {
  const repo = path.resolve(__dirname, "../../..");
  const LITERAL = /(?<!(?:\$HOME|\$IOS_DIR|\.claude|parentodo-ios)\/)((?:scripts|functions|\.githooks|\.claude)\/[A-Za-z0-9_.\/-]+?\.(?:sh|cjs|mjs|js))(?![\w.\/-])/g;
  const RELATIVE = /(?:\$\(dirname "(?:\$0|\$\{BASH_SOURCE\[0\]\})"\)|\$SCRIPT_DIR|\$\{SCRIPT_DIR\})\/([A-Za-z0-9_.\/-]+\.(?:sh|js))/g;
  const REQUIRE = /require\((["'])(\.{1,2}\/[^"']+)\1\)/g;
  const isFile = (rel) => fs.existsSync(path.join(repo, rel)) && fs.statSync(path.join(repo, rel)).isFile();
  const resolve = (dir, spec) => {
    const base = path.relative(repo, path.resolve(repo, dir, spec));
    return [base, base + ".js", base + ".json", base + "/index.js"].find(isFile) || base;
  };
  // In a sourced helper "$SCRIPT_DIR" and "$(dirname "$0")" are the folder of a script that sources it, so the name is
  // tried against the helper's own folder and then each folder up the chain of files that named it.
  const relative = (file, spec) => {
    const tried = [];
    for (let at = file; from.has(at); at = from.get(at)) tried.push(resolve(path.dirname(at), spec));
    return tried.find(isFile) || tried[0];
  };
  const checks = fs.readdirSync(path.join(repo, "scripts/verify/checks.d")).filter((n) => /^\d\d-.*\.sh$/.test(n)).map((n) => "scripts/verify/checks.d/" + n);
  const hooks = fs.readdirSync(path.join(repo, "scripts/build/git-hooks")).map((n) => "scripts/build/git-hooks/" + n);
  const seeds = [...checks, "scripts/verify/run-checks.sh", ...hooks, ".claude/settings.json"];
  const from = new Map(seeds.map((c) => [c, "a seed"]));
  const queue = [...seeds];
  const missing = [];
  while (queue.length) {
    const file = queue.shift();
    if (SUBJECTS.some((s) => s.re.test(file))) continue;
    if (!isFile(file)) {
      missing.push(file + " (named by " + from.get(file) + ")");
      continue;
    }
    const text = fs.readFileSync(path.join(repo, file), "utf8");
    const named = [...[...text.matchAll(LITERAL)].map((m) => m[1]), ...[...text.matchAll(RELATIVE)].map((m) => relative(file, m[1])), ...[...text.replace(/^\s*(?:\/\/|\*).*$/gm, "").matchAll(REQUIRE)].map((m) => resolve(path.dirname(file), m[2]))];
    for (const rel of named) {
      if (/node_modules|\.test\.js$/.test(rel) || from.has(rel)) continue;
      from.set(rel, file);
      queue.push(rel);
    }
  }
  const outside = [...from].filter(([rel]) => !isHarness(rel) && !SUBJECTS.some((s) => s.re.test(rel))).map(([rel, by]) => rel + " (named by " + by + ")");
  assert.deepEqual(outside, [], "add these to HARNESS in scripts/verify/lib/changed-paths.js");
  assert.deepEqual(missing.sort(), KNOWN_MISSING.map((k) => k.path + " (named by " + k.namedBy + ")").sort(),
    "a named path that is no file: fix the name or the walk, or list it in KNOWN_MISSING with the reason");
  // scripts/tools is harness only where something names it. The scan reads every file the walk reached and every tracked
  // file under scripts (but scripts/tools), .agents/skills, .claude/hooks and functions/tools that something can run (by
  // extension, or a "#!" first line), whether the walk reached it or not; the script tests are left to their own reads.
  // It reads a tools file written as "scripts/tools/<name>" or "../tools/<name>" after any prefix ("$ROOT/",
  // "$SCRIPT_DIR/"). A grep alternation such as "scripts/tools/(a|b)" makes every tools file that starts with a or b
  // harness. Any other pattern ("scripts/tools/$name", "scripts/tools/*") and the folder named whole as a string
  // ("scripts/tools") fail, because no list could follow them. It does not read a cd into a folder and then a relative
  // name, a path built from segments (path.join(__dirname, "..", "tools")), a subfolder named whole
  // ("scripts/tools/calendar-oracle"), or a name followed directly by a shell character ("x.py>/dev/null"); these are
  // follow-up issue #117.
  const tools = [];
  const toolFiles = spawnSync("git", ["ls-files", "scripts/tools"], { cwd: repo, encoding: "utf8", env }).stdout.split("\n").filter(Boolean);
  const runnable = spawnSync("git", ["ls-files", "-z", "scripts", ".agents/skills", ".claude/hooks", "functions/tools"], { cwd: repo, encoding: "utf8", env }).stdout.split("\0")
    .filter((f) => f && !f.startsWith("scripts/tools/") && !f.endsWith(".test.js") && isFile(f)
      && (/\.(?:sh|bash|js|cjs|mjs|py|rb|pl)$/.test(f) || (!path.extname(f) && fs.readFileSync(path.join(repo, f), "utf8").startsWith("#!"))));
  for (const file of new Set([...[...from.keys()].filter((f) => isFile(f) && !SUBJECTS.some((s) => s.re.test(f))), ...runnable])) {
    const text = fs.readFileSync(path.join(repo, file), "utf8");
    if (/["'`](?:scripts|\.\.)\/tools\/?["'`]/.test(text)) tools.push("scripts/tools (the whole folder, named by " + file + ")");
    for (const m of text.matchAll(/(?:scripts|\.\.)\/tools\/([^\s"'`)]*\)?)/g)) {
      const alternation = /^\(([\w.|-]+)\)/.exec(m[1]);
      if (alternation) {
        const prefixes = alternation[1].split("|");
        for (const rel of toolFiles.filter((f) => prefixes.some((p) => f.startsWith("scripts/tools/" + p)) && !f.endsWith(".test.js") && !isHarness(f))) tools.push(rel + " (named by " + file + ")");
        continue;
      }
      if (/^[$*{(\[?]/.test(m[1])) tools.push("scripts/tools/" + m[1] + " (a pattern, named by " + file + ")");
      const rel = "scripts/tools/" + m[1].replace(/[.,;:)]+$/, "");
      if (isFile(rel) && !isHarness(rel)) tools.push(rel + " (named by " + file + ")");
    }
  }
  assert.deepEqual(tools, [], "add these to the scripts/tools rule of HARNESS in scripts/verify/lib/changed-paths.js");
  for (const needed of ["scripts/build/build-paths.sh", "scripts/build/lib/functions-deps.sh", "scripts/verify/check-require-exports.js", "functions/tools/js-tokens.js", "functions/tools/check-functions.js",
    "scripts/tools/generate-tokens.js", "scripts/tools/validate-siri-artifact.js", "scripts/install-git-hooks.sh", "scripts/build/lib/render-skip.sh"]) {
    assert.ok(from.has(needed), "the walk reaches " + needed);
  }
});

// Review r7 of hooks-targeted: a Sources .swift file that is a symlink passed --range when only its target changed (the
// link's own entry did not), while --commit failed check 10. The repo holds symlinks of two shapes only; any other is
// refused, so no check has to follow a link to see a change.
test("symlinkProblems allows only <dir>/CLAUDE.md -> AGENTS.md and .claude/skills/<n> -> ../../.agents/skills/<n>", (t) => {
  const root = fs.realpathSync(fs.mkdtempSync(path.join(os.tmpdir(), "changed-paths-links-")));
  t.after(() => fs.rmSync(root, { recursive: true, force: true }));
  const git = (...args) => assert.equal(spawnSync("git", args, { cwd: root, env }).status, 0, args.join(" "));
  const link = (rel, target) => {
    fs.mkdirSync(path.dirname(path.join(root, rel)), { recursive: true });
    fs.symlinkSync(target, path.join(root, rel));
  };
  git("init", "-q");
  link("CLAUDE.md", "AGENTS.md");
  link("docs/CLAUDE.md", "AGENTS.md");
  link(".claude/skills/local-dev", "../../.agents/skills/local-dev");
  git("add", "-A");
  assert.deepEqual(symlinkProblems(root), []);
  link("parentodo-ios/Parentodo/Sources/Probe.swift", "../../Shared/Probe.swift");
  link("docs/CLAUDE2.md", "AGENTS.md");
  link("docs/x/CLAUDE.md", "../AGENTS.md");
  link(".claude/skills/a", "../../.agents/skills/b");
  git("add", "-A");
  const found = symlinkProblems(root);
  assert.deepEqual(found.map((p) => / at (\S+):1\./.exec(p)[1]).sort(), [".claude/skills/a", "docs/CLAUDE2.md", "docs/x/CLAUDE.md", "parentodo-ios/Parentodo/Sources/Probe.swift"]);
  assert.match(found.find((p) => p.includes("Probe.swift")), /^SYMLINK: parentodo-ios\/Parentodo\/Sources\/Probe\.swift is a symlink to \.\.\/\.\.\/Shared\/Probe\.swift, .* Fix: .*git rm --cached/);
});

test("today's index holds only the two allowed symlink shapes", () => {
  assert.deepEqual(symlinkProblems(path.resolve(__dirname, "../../..")), []);
});
