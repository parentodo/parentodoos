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

// Review r6 of hooks-targeted: a change to the code that picks how the checks run cannot be judged by a targeted run.
// The imac pre-push of feat/guide-unsubscribe-script (343a161a) ran every functions test for one operator tool.
test("isHarness takes only the runner, the lister, the pass store, the hooks, their installer and the package files", () => {
  for (const rel of ["scripts/verify/run-checks.sh", "scripts/verify/lib/changed-paths.js", "scripts/verify/check-stamps.js", "scripts/build/git-hooks/pre-push",
    ".githooks/pre-commit", "scripts/install-git-hooks.sh", "scripts/build/install-git-hooks.sh", "package.json", "package-lock.json", "scripts/package.json", "scripts/tools/package.json"]) {
    assert.ok(isHarness(rel), rel);
  }
  for (const rel of ["scripts/build/build-paths.sh", "scripts/build/lib/functions-deps.sh", "scripts/verify/checks.d/50-functions-tests.sh", "scripts/verify/nightly-status.sh",
    "scripts/tools/generate-tokens.js", "scripts/tools/unsubscribe-legacy-guides-order.js", "scripts/verify/run-checks.test.js", "functions/tools/unit-tests.js",
    ".claude/settings.json", "functions/src/index.js", "functions/package.json", "docs/a.md", "README.md"]) {
    assert.ok(!isHarness(rel), rel);
  }
});

// The walk does not read a path held in a variable, a cd and then a relative name, path.join segments, a data file or
// a heredoc line that starts with # or // (issue #117).
const JUDGED = {
  "scripts/verify/run-checks.sh": [
    { re: /^scripts\/verify\/checks\.d\/\d\d-[a-z0-9-]+\.sh$/, why: "the checks: a push-range one is on its own runner list, any other runs --all on every lane push" },
    { re: /^scripts\/verify\/nightly-status\.sh$/, why: "it only prints the nightly state, before the snapshot exists, and run-checks.sh ignores its exit" },
  ],
  "scripts/verify/checks.d/50-functions-tests.sh": [
    { re: /^functions\/(src|test)\//, why: "the functions code it tests; its --staged selects the tests that read a changed file (functions-test-deps.txt)" },
  ],
};
const MUST_REACH = {
  "scripts/verify/checks.d/32-arch-baseline-sites.sh": ["scripts/verify/checks.d/11-architecture.sh", "scripts/build/build-paths.sh"],
  "scripts/verify/checks.d/43-formal-model.sh": ["scripts/verify/check-formal-model.js"],
  "scripts/verify/checks.d/50-functions-tests.sh": ["scripts/build/lib/functions-deps.sh", "scripts/build/build-paths.sh", "functions/tools/unit-tests.js"],
  "scripts/verify/run-checks.sh": ["scripts/verify/check-stamps.js", "scripts/verify/lib/changed-paths.js"],
};
test("every file a push-range check or the runner runs, sources or requires is on its runner list, in the harness or judged by it", () => {
  const repo = path.resolve(__dirname, "../../..");
  const LITERAL = /(?<!(?:\$HOME|\.claude)\/)((?:scripts|functions|\.githooks|\.claude)\/[A-Za-z0-9_.\/-]*[A-Za-z0-9_-])(?![\w\/-])/g;
  const RELATIVE = /(?:\$\(dirname "(?:\$0|\$\{BASH_SOURCE\[0\]\})"\)|\$\{BASH_SOURCE\[0\]%\/\*\}|\$SCRIPT_DIR|\$\{SCRIPT_DIR\})\/([A-Za-z0-9_.\/-]*[A-Za-z0-9_-])/g;
  const REQUIRE = /require\((["'])(\.{1,2}\/[^"']+)\1\)/g;
  const isFile = (rel) => fs.existsSync(path.join(repo, rel)) && fs.statSync(path.join(repo, rel)).isFile();
  const runnable = (rel) => /\.(?:sh|bash|zsh|js|cjs|mjs|py|rb|pl)$/.test(rel) || (!path.basename(rel).includes(".") && isFile(rel));
  const resolve = (dir, spec) => {
    const base = path.relative(repo, path.resolve(repo, dir, spec));
    return [base, base + ".js", base + ".json", base + "/index.js"].find(isFile) || base;
  };
  const head = (rel) => fs.readFileSync(path.join(repo, rel), "utf8").split("\n");
  const checks = fs.readdirSync(path.join(repo, "scripts/verify/checks.d")).filter((n) => /^\d\d-.*\.sh$/.test(n)).map((n) => "scripts/verify/checks.d/" + n);
  assert.deepEqual(checks.filter((c) => head(c).slice(10).some((l) => l.startsWith("# run-checks: "))), [], "run-checks.sh reads the # run-checks: lines of a check in its first 10 lines only");
  const problems = [];
  for (const seed of [...checks.filter((c) => head(c).slice(0, 10).includes("# run-checks: push-range")), "scripts/verify/run-checks.sh"]) {
    const runners = head(seed).slice(0, 10).filter((l) => l.startsWith("# run-checks: runner ")).map((l) => l.slice("# run-checks: runner ".length));
    for (const rel of runners.filter((r) => !isFile(r))) problems.push(seed + ": the runner line names " + rel + ", which is no file");
    const judged = (JUDGED[seed] || []).map((j) => j.re);
    const from = new Map([[seed, "a seed"]]);
    // In a sourced helper "$SCRIPT_DIR" and "$(dirname "$0")" are the folder of a script that sources it.
    const relative = (file, spec) => {
      const tried = [];
      for (let at = file; from.has(at); at = from.get(at)) tried.push(resolve(path.dirname(at), spec));
      return tried.find(isFile) || tried[0];
    };
    for (const queue = [seed]; queue.length;) {
      const file = queue.shift();
      if (file !== seed && judged.some((re) => re.test(file))) continue;
      if (!isFile(file)) {
        problems.push(seed + ": " + file + " (named by " + from.get(file) + ") is no file; fix the name or the walk");
        continue;
      }
      const text = fs.readFileSync(path.join(repo, file), "utf8").replace(/\.[cm]?js$/.test(file) ? /^\s*\/\/.*$/gm : /^\s*#(?!!).*$/gm, "");
      const named = [...[...text.matchAll(LITERAL)].map((m) => m[1]), ...[...text.matchAll(RELATIVE)].map((m) => relative(file, m[1]))].filter(runnable);
      for (const rel of [...named, ...[...text.matchAll(REQUIRE)].map((m) => resolve(path.dirname(file), m[2]))]) {
        if (/node_modules|\.test\.js$/.test(rel) || from.has(rel)) continue;
        from.set(rel, file);
        queue.push(rel);
      }
    }
    for (const [rel, by] of from) {
      if (rel === seed || runners.includes(rel) || isHarness(rel) || judged.some((re) => re.test(rel)) || !isFile(rel)) continue;
      problems.push(seed + ": " + rel + " (named by " + by + ") is on no list. Fix: " + (seed.includes("/checks.d/")
        ? 'add the line "# run-checks: runner ' + rel + '" in the first 10 lines of ' + seed + ", or a JUDGED entry with the reason when the check judges that file"
        : "add it to HARNESS in scripts/verify/lib/changed-paths.js"));
    }
    for (const rel of (MUST_REACH[seed] || []).filter((r) => !from.has(r))) problems.push(seed + ": the walk no longer reaches " + rel);
  }
  assert.deepEqual(problems, []);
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
