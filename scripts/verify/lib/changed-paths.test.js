"use strict";
const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const { changedPaths, isHarness, symlinkProblems } = require("./changed-paths");
const { pinProblems } = require("./pin-walk");

const REPO = process.env.PARENTODO_PIN_ROOT ? path.resolve(process.env.PARENTODO_PIN_ROOT) : path.resolve(__dirname, "../../..");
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

// A gitlink is a change like any other: config that hides it (diff.ignoreSubmodules, a .gitmodules ignore) or lists
// paths relative to a subfolder (diff.relative) must not shrink the list a gate judges (attack r2 of land-ff).
test("lists a gitlink change and full paths whatever the config says", (t) => {
  const { root, git } = repo(t);
  git("commit", "-qm", "move");
  fs.writeFileSync(path.join(root, ".gitmodules"), '[submodule "v"]\n\tpath = v\n\turl = ./v\n\tignore = all\n');
  git("add", ".gitmodules");
  git("commit", "-qm", "gitmodules");
  git("update-index", "--add", "--cacheinfo", "160000," + git("rev-parse", "HEAD") + ",v");
  git("commit", "-qm", "gitlink");
  git("config", "diff.ignoreSubmodules", "all");
  git("config", "diff.relative", "true");
  assert.deepEqual(changedPaths({ root, from: "HEAD^", to: "HEAD" }), ["v"]);
  assert.deepEqual(changedPaths({ root: path.join(root, "Moved"), from: "HEAD~2", to: "HEAD" }).sort(), [".gitmodules", "v"]);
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

// Review round 1 of silent-green-guards: with GIT_NOGLOB_PATHSPECS or GIT_LITERAL_PATHSPECS exported, a pathspec with a
// "*" named one file, the list came back empty, and checks 41 and 70 skipped --staged where the base judged.
test("an exported git pathspec switch does not change what a pathspec matches", (t) => {
  const { root } = repo(t);
  const list = (name, ...paths) => {
    const run = spawnSync(process.execPath, [path.join(__dirname, "changed-paths.js"), "--staged", "--", ...paths], { cwd: root, encoding: "utf8", env: { ...env, [name]: "1" } });
    assert.equal(run.status, 0, name + ": " + run.stderr);
    return run.stdout;
  };
  for (const name of ["GIT_NOGLOB_PATHSPECS", "GIT_LITERAL_PATHSPECS"]) assert.equal(list(name, "*.md", "Sources/*.swift"), "Sources/A.swift\nb.md\nc.md\n", name);
  assert.equal(list("GIT_GLOB_PATHSPECS", "*.swift"), "Moved/A.swift\nSources/A.swift\n", "a * still crosses folders");
  assert.equal(list("GIT_ICASE_PATHSPECS", "SOURCES/*.swift", "b.md"), "b.md\n", "case still counts");
});

// Review r6 of hooks-targeted: a change to the code that picks how the checks run cannot be judged by a targeted run.
// The imac pre-push of feat/guide-unsubscribe-script (343a161a) ran every functions test for one operator tool.
test("isHarness takes only the runner, the lister, the pass store, the hooks, their installer and the package files", () => {
  for (const rel of ["scripts/verify/run-checks.sh", "scripts/verify/lib/changed-paths.js", "scripts/verify/lib/tree-bytes.js", "scripts/verify/check-stamps.js", "scripts/build/git-hooks/pre-push",
    ".githooks/pre-commit", "scripts/install-git-hooks.sh", "scripts/build/install-git-hooks.sh", "package.json", "package-lock.json", "scripts/package.json", "scripts/tools/package.json"]) {
    assert.ok(isHarness(rel), rel);
  }
  for (const rel of ["scripts/build/build-paths.sh", "scripts/build/lib/functions-deps.sh", "scripts/verify/nightly-status.sh",
    "scripts/tools/generate-tokens.js", "scripts/tools/unsubscribe-legacy-guides-order.js", "scripts/verify/run-checks.test.js", "functions/tools/unit-tests.js",
    ".claude/settings.json", "functions/src/index.js", "functions/package.json", "docs/a.md", "README.md"]) {
    assert.ok(!isHarness(rel), rel);
  }
});
// The gate's own scripts and the checks themselves decide every verdict, so a change to one is harness: the checks
// that are changed cannot be the ones that judge the change, and the whole tree runs instead.
test("isHarness takes the gate tools and checks.d", () => {
  for (const rel of ["scripts/verify/risk-tier.js", "scripts/verify/merge-gate.js", "scripts/verify/diff-risk.js", "scripts/verify/gate-runner.js",
    "scripts/verify/run-merge-gate.sh", "scripts/verify/land-ff.sh", "scripts/verify/lib/gate-stamp.js", "scripts/verify/check-stamps.js",
    "scripts/verify/two-track-gate.js", "scripts/verify/lib/track-select.sh", "scripts/verify/lib/flaky-quarantine.js", "scripts/verify/flaky-quarantine.txt", "scripts/verify/lib/impact-manifest.js", "scripts/verify/preflight/quarantine-tests.sh",
    "scripts/verify/checks.d/50-functions-tests.sh", "scripts/verify/checks.d/README"]) {
    assert.ok(isHarness(rel), rel);
  }
  for (const rel of ["scripts/verify/nightly-status.sh", "scripts/verify/risk-tier.test.js", "scripts/verify/lib/changed-paths.test.js"]) assert.ok(!isHarness(rel), rel);
});

// The staged-selection helper decides which files every selecting check judges, so a change to it is harness too.
test("isHarness takes the staged-selection helper the selecting checks load", () => {
  for (const rel of ["scripts/verify/lib/select.js", "scripts/verify/lib/select.sh"]) assert.ok(isHarness(rel), rel);
});

const JUDGED = {
  "scripts/verify/run-checks.sh": [
    { re: /^scripts\/verify\/checks\.d\/\d\d-[a-z0-9-]+\.sh$/, why: "the checks: a push-range one is on its own runner list, any other runs --all on every lane push", via: ["scripts/verify/lib/run-check.sh:23"], opaque: "each check is a seed of its own, walked by this test with its own lists" },
    { re: /^scripts\/verify\/nightly-status\.sh$/, why: "it only prints the nightly state, before the snapshot exists, and run-checks.sh ignores its exit", via: ["scripts/verify/run-checks.sh:125"], opaque: "it reads the nightly records and sets no verdict" },
    { re: /^scripts\/build\/lib\/gate-hold-check\.sh$/, why: "the gate-hold probe before a --all run; it only reads this Mac's dev/build lock and starts no work", via: ["scripts/verify/run-checks.sh:123"], opaque: "it reads the lock state and runs nothing else" },
  ],
  "scripts/verify/checks.d/43-formal-model.sh": [{ re: /^\.agents\/skills\/formal-date-scheduler\//, why: "the model folder, whose scripts the checker runs; any change there triggers its --staged (check-formal-model.js triggers)", via: ["scripts/verify/check-formal-model.js:96"] }],
  "scripts/verify/checks.d/50-functions-tests.sh": [
    { re: /^functions\/(src|test)\//, why: "the functions code it tests; its --staged selects the tests that read a changed file (functions-test-deps.txt)", via: ["scripts/verify/functions-test-deps.js:157", "functions/tools/unit-tests.js:27"], opaque: "the read tracer records what each test reads, and functions-test-deps.js selects the full set when the tracer or the selector changes" },
  ],
  ...Object.fromEntries(["pre-commit", "pre-merge-commit"].map((hook) => ["scripts/build/git-hooks/" + hook, [{ re: /^scripts\/tools\//, why: "merge-gate.js --staged loads diff-risk.js, whose text names scripts/tools as data (the TEST_SOURCES folder, the design gate row); diff-risk.js runs only git, and gate-runner.js runs the rows in the merge gate, not in the hook", via: ["scripts/verify/diff-risk.js#text"] }]])),
};
const MUST_REACH = {
  "scripts/verify/checks.d/32-arch-baseline-sites.sh": ["scripts/verify/checks.d/11-architecture.sh", "scripts/build/build-paths.sh"],
  "scripts/verify/checks.d/43-formal-model.sh": ["scripts/verify/check-formal-model.js"],
  "scripts/verify/checks.d/50-functions-tests.sh": ["scripts/build/lib/functions-deps.sh", "scripts/build/build-paths.sh", "functions/tools/unit-tests.js"],
  "scripts/verify/run-checks.sh": ["scripts/verify/check-stamps.js", "scripts/verify/lib/changed-paths.js"],
};

test("every file a push-range check or the runner runs, sources or requires is on its runner list, in the harness or judged by it", () => {
  assert.deepEqual(pinProblems(REPO, { judged: JUDGED, mustReach: MUST_REACH }), []);
});

// Review r3 of harness-scope: each form below loaded or ran a new file that was on no runner list, and the pin test
// stayed green.
const PROBE = "scripts/verify/checks.d/46-probe.sh";
const PROBE_HEAD = "#!/usr/bin/env bash\n# run-checks: push-range\n# run-checks: runner scripts/verify/probe.js\n# run-checks: runner scripts/verify/lib/helper.sh\n";
function pinRepo(t, edits = {}) {
  const root = fs.realpathSync(fs.mkdtempSync(path.join(os.tmpdir(), "changed-paths-pin-")));
  t.after(() => fs.rmSync(root, { recursive: true, force: true }));
  const files = {
    "scripts/verify/run-checks.sh": "#!/usr/bin/env bash\nset -euo pipefail\n",
    [PROBE]: PROBE_HEAD + 'set -euo pipefail\nnode "$(dirname "$0")/../probe.js"\nsource scripts/verify/lib/helper.sh\n',
    "scripts/verify/probe.js": '"use strict";\nconst path = require("node:path");\nconst { execFileSync, spawnSync } = require("node:child_process");\nconst n = "./peek-new";\n',
    "scripts/verify/lib/helper.sh": "probe_helper() { :; }\n",
    "scripts/verify/peek-new.js": "module.exports = 1;\n",
    "scripts/verify/peek-new.mjs": "export default 1;\n",
    "scripts/verify/peek-new.sh": "true\n",
    "functions/src/peek-new.js": "module.exports = 1;\n",
  };
  for (const [rel, text] of Object.entries({ ...files, ...edits })) {
    fs.mkdirSync(path.dirname(path.join(root, rel)), { recursive: true });
    fs.writeFileSync(path.join(root, rel), typeof text === "function" ? text(files[rel]) : text, { mode: 0o755 });
  }
  for (const args of [["init", "-q"], ["add", "-A"]]) assert.equal(spawnSync("git", args, { cwd: root, env }).status, 0, args.join(" "));
  return root;
}
const FUNCTIONS_JUDGED = { judged: { [PROBE]: [{ re: /^functions\/(src|test)\//, why: "the code the probe check tests" }] } };
const append = (line) => (text) => text + line + "\n";

test("the pin fixture passes as it is", (t) => {
  assert.deepEqual(pinProblems(pinRepo(t), FUNCTIONS_JUDGED), []);
});

// The lock forms the runner and the slots take pass (lockf -s -t 0 9, flock -n 9); a word after the descriptor is a
// command of its own, and a trailing operand must not hide it.
test("lockf and flock pass with their descriptor alone and fail with any command after it", (t) => {
  for (const form of ["lockf -s -t 0 9", "flock -n 9"]) assert.deepEqual(pinProblems(pinRepo(t, { [PROBE]: append(form) }), FUNCTIONS_JUDGED), [], form);
  for (const form of ['lockf -s -t 0 9 bash "$TARGET"', 'lockf -s -t 0 9 bash "$TARGET" 0', 'flock 9 bash "$TARGET" 0']) {
    assert.ok(pinProblems(pinRepo(t, { [PROBE]: append(form) }), FUNCTIONS_JUDGED).some((p) => /\b(?:lockf|flock)\b/.test(p)), form);
  }
});

test("a site whose file is not one string literal fails the pin test unless its check lists it on a dynamic line", (t) => {
  const js = "scripts/verify/probe.js";
  const DYNAMIC = /names no file the walk can read/;
  const UNLISTED = (rel) => new RegExp("^" + PROBE + ": " + rel.replace(/[.]/g, "\\.") + " \\(named by [^)]+\\) is on no list");
  const cases = [
    ["M2a: a require of a variable", { [js]: append("require(n);") }, DYNAMIC],
    ["a require of a concatenation", { [js]: append('require("./" + "peek-new");') }, DYNAMIC],
    ["a require of path.join", { [js]: append('require(path.join(__dirname, "peek-new.js"));') }, DYNAMIC],
    ["a require of a backtick string", { [js]: append("require(\x60./peek-new\x60);") }, DYNAMIC],
    ["require.resolve of a variable", { [js]: append("require.resolve(n);") }, DYNAMIC],
    ["import() of a variable", { [js]: append("import(n);") }, DYNAMIC],
    ["execFileSync of bash and a built path", { [js]: append('execFileSync("bash", [__dirname + "/peek-new.sh"]);') }, DYNAMIC],
    ["spawnSync of node and path.join", { [js]: append('spawnSync(process.execPath, [path.join(__dirname, "peek-new.js")]);') }, DYNAMIC],
    ["M3d: a source of a variable folder", { "scripts/verify/lib/helper.sh": append('D="$root/scripts/verify"\nsource "$D/peek-new.sh"') }, DYNAMIC],
    ["a command word held in a variable", { [PROBE]: append('tool="$1"\n"$tool" --check') }, DYNAMIC],
    ["a cd and then a relative name", { [PROBE]: append("cd scripts/verify && bash peek-new.sh") }, DYNAMIC],
    ["a require with spaces in the parentheses", { [js]: append('require( "./peek-new" );') }, UNLISTED("scripts/verify/peek-new.js")],
    ["import() of a literal", { [js]: append('import("./peek-new.mjs");') }, UNLISTED("scripts/verify/peek-new.mjs")],
    ["require.resolve of a literal", { [js]: append('require.resolve("./peek-new");') }, UNLISTED("scripts/verify/peek-new.js")],
    ["M4: bash of a folder and a name in two quoted parts", { [PROBE]: append('bash "$(dirname "$0")/../"peek-new.sh') }, UNLISTED("scripts/verify/peek-new.sh")],
    ["module.require of a variable", { [js]: append("module.require(n);") }, /module\.require module\.require it can load or run a file the walk cannot name/],
    ["a spawn on another object", { [js]: append('require("node:child_process").spawnSync("bash", [n]);') }, /child_process is used only through const \{ spawnSync, \.\.\. \} = require/],
    ["require under another name", { [js]: append("const load = require;\nload(n);") }, /probe\.js:5 require require require used as a value/],
    ["a spawn function under another name", { [js]: append('const { spawnSync: run } = require("node:child_process");\nrun("bash", [n]);') }, /child_process is used only through const \{ spawnSync, \.\.\. \} = require/],
  ];
  const missed = cases.filter(([, edits, expected]) => !pinProblems(pinRepo(t, edits), FUNCTIONS_JUDGED).some((p) => expected.test(p))).map(([name]) => name);
  assert.deepEqual(missed, []);
});

test("a dynamic line answers its site, and its paths join the walk", (t) => {
  const site = "scripts/verify/probe.js:5";
  const listed = { [PROBE]: PROBE_HEAD + "# run-checks: runner scripts/verify/peek-new.js\nset -euo pipefail\n# run-checks: dynamic " + site + " n -> scripts/verify/peek-new.js\nnode scripts/verify/probe.js\n", "scripts/verify/probe.js": append("require(n);") };
  assert.deepEqual(pinProblems(pinRepo(t, listed), FUNCTIONS_JUDGED), []);
  const unlisted = { ...listed, [PROBE]: listed[PROBE].replace("# run-checks: runner scripts/verify/peek-new.js\n", "") };
  assert.ok(pinProblems(pinRepo(t, unlisted), FUNCTIONS_JUDGED).some((p) => p.startsWith(PROBE + ": scripts/verify/peek-new.js (named by " + site + ") is on no list")));
  const twice = { ...listed, "scripts/verify/probe.js": append("require(n); require(n);") };
  assert.ok(pinProblems(pinRepo(t, twice), FUNCTIONS_JUDGED).some((p) => p.includes(site + " n holds 2 sites, and one dynamic line answers one site")), "one dynamic line answers one site");
});

test("a dynamic line fails when its site is gone or a path on it has the wrong case", (t) => {
  const stale = { [PROBE]: append("# run-checks: dynamic scripts/verify/probe.js:4 n -> scripts/verify/peek-new.js") };
  assert.ok(pinProblems(pinRepo(t, stale), FUNCTIONS_JUDGED).some((p) => /probe\.js:4 n, where the walk finds no such site/.test(p)));
  const cased = { [PROBE]: append("# run-checks: dynamic scripts/verify/probe.js:5 n -> Scripts/verify/peek-new.js"), "scripts/verify/probe.js": append("require(n);") };
  assert.ok(pinProblems(pinRepo(t, cased), FUNCTIONS_JUDGED).some((p) => /names Scripts\/verify\/peek-new\.js, which git ls-files does not list with that exact case/.test(p)));
});

test("M6f: a runner line whose path has the wrong case fails the pin test", (t) => {
  const edits = { [PROBE]: (text) => text.replace("# run-checks: push-range\n", "# run-checks: push-range\n# run-checks: runner Scripts/verify/peek-new.js\n") };
  assert.ok(pinProblems(pinRepo(t, edits), FUNCTIONS_JUDGED).some((p) => p === PROBE + ": the runner line names Scripts/verify/peek-new.js, which git ls-files does not list with that exact case, so run-checks.sh never matches it"));
});

test("M8: JUDGED covers a file the check itself names, never one that a runner requires", (t) => {
  const byRunner = { "scripts/verify/probe.js": append('require("../../functions/src/peek-new");') };
  assert.ok(pinProblems(pinRepo(t, byRunner), FUNCTIONS_JUDGED).some((p) => p.startsWith(PROBE + ": functions/src/peek-new.js (named by scripts/verify/probe.js) is on no list")));
  assert.deepEqual(pinProblems(pinRepo(t, { [PROBE]: append("node --test functions/src/peek-new.js") }), FUNCTIONS_JUDGED), []);
  assert.ok(pinProblems(pinRepo(t, { [PROBE]: append("node functions/src/peek-new.js") }), FUNCTIONS_JUDGED).some((p) => p.startsWith(PROBE + ": functions/src/peek-new.js (named by " + PROBE + ":8) is on no list")), "a plain run by the check");
  const site = "scripts/verify/probe.js:5";
  const listed = (line, arg = "n") => ({ [PROBE]: append("# run-checks: dynamic " + site + " " + arg + " -> functions/src/peek-new.js"), "scripts/verify/probe.js": append(line) });
  assert.ok(pinProblems(pinRepo(t, listed("require(n);")), FUNCTIONS_JUDGED).some((p) => p.startsWith(PROBE + ": functions/src/peek-new.js (named by " + site + ") is on no list")), "a dynamic require of a runner");
  const via = { judged: { [PROBE]: [{ ...FUNCTIONS_JUDGED.judged[PROBE][0], via: [site] }] } };
  assert.deepEqual(pinProblems(pinRepo(t, listed('spawnSync(process.execPath, ["--test", process.argv[2]]);', "process.argv[2]")), via), [], "a run site that JUDGED names by via");
  assert.ok(pinProblems(pinRepo(t, listed("require(n);")), via).some((p) => p.startsWith(PROBE + ": functions/src/peek-new.js (named by " + site + ") is on no list")), "via never covers a require");
});

test("each load or run form of attack 4 fails the pin test", (t) => {
  const js = "scripts/verify/probe.js", helper = "scripts/verify/lib/helper.sh";
  const viaD = (line) => ({ [helper]: append('D="$root/scripts/verify"\n' + line) });
  const UNLISTED = (rel, by) => new RegExp("^" + PROBE + ": " + rel.replace(/[.]/g, "\\.") + " \\(named by " + by.replace(/[.]/g, "\\.") + "\\) is on no list");
  const AT = (key, text) => new RegExp("^" + PROBE + ": " + key.replace(/[.]/g, "\\.") + " " + text);
  const cases = [
    ["A1: a backslash-newline after an assignment", viaD('FOO=1 \\\n  bash "$D/peek-new.sh"'), AT(helper + ":4", 'bash "\\$D/peek-new\\.sh" names no file the walk can read')],
    ["A1: a backslash-newline before a literal file", { [helper]: append("FOO=1 \\\n  bash scripts/verify/peek-new.sh") }, UNLISTED("scripts/verify/peek-new.sh", helper + ":3")],
    ["A14: env and a backslash-newline", viaD('env \\\n  bash "$D/peek-new.sh"'), AT(helper + ":3", "env env is a command the walk does not know")],
    ["A2: timeout", viaD('timeout 600 bash "$D/peek-new.sh"'), AT(helper + ":3", "timeout timeout is a command the walk does not know")],
    ["A13: nice -n 5", viaD('nice -n 5 bash "$D/peek-new.sh"'), AT(helper + ":3", "nice nice is a command the walk does not know")],
    ["A3: xargs", viaD("printf '%s\\n' \"$D/peek-new.sh\" | xargs bash"), AT(helper + ":3", "xargs xargs is a command the walk does not know")],
    ["A4: find -exec", viaD('find "$D" -name peek-new.sh -exec bash {} \\;'), AT(helper + ":3", "bash \\{\\} names no file the walk can read")],
    ["A5: eval", viaD('eval "source $D/peek-new.sh"'), AT(helper + ":3", "eval eval is a command the walk does not know")],
    ["A6: /bin/bash", viaD('/bin/bash "$D/peek-new.sh"'), AT(helper + ":3", "/bin/bash /bin/bash names no file the walk can read")],
    ["A6: /bin/bash of a literal file", { [helper]: append("/bin/bash scripts/verify/peek-new.sh") }, UNLISTED("scripts/verify/peek-new.sh", helper)],
    ["A7: /usr/bin/env bash", viaD('/usr/bin/env bash "$D/peek-new.sh"'), AT(helper + ":3", "/usr/bin/env /usr/bin/env names no file the walk can read")],
    ["A8: a cd and then ./name", viaD('(cd "$D" && ./peek-new.sh)'), AT(helper + ":3", "\\./peek-new\\.sh \\./peek-new\\.sh names no file the walk can read")],
    ["A9: backticks inside double quotes", viaD('v="\x60bash $D/peek-new.sh\x60"'), AT(helper + ":3", "bash \\$D/peek-new\\.sh names no file the walk can read")],
    ["A9: backticks inside double quotes, a literal file", { [helper]: append('v="\x60bash scripts/verify/peek-new.sh\x60"') }, UNLISTED("scripts/verify/peek-new.sh", helper + ":2")],
    ["A10: an apostrophe in a heredoc body", { [helper]: append("cat <<EOF >/dev/null\nit's a note\nEOF\nsource scripts/verify/peek-new.sh") }, UNLISTED("scripts/verify/peek-new.sh", helper)],
    ["A11: node -r and a second operand", { [PROBE]: append("node -r ./scripts/verify/probe.js scripts/verify/peek-new.js") }, UNLISTED("scripts/verify/peek-new.js", PROBE + ":8")],
    ["A11: node --require= before a listed file", { [PROBE]: append("node --require=./scripts/verify/peek-new scripts/verify/probe.js") }, AT(PROBE + ":8", "node --require=\\./scripts/verify/peek-new names no file the walk can read")],
    ["A12: trap", { [helper]: append("trap 'source scripts/verify/peek-new.sh' EXIT") }, UNLISTED("scripts/verify/peek-new.sh", helper)],
    ["B1: createRequire", { [js]: append('require("node:module").createRequire(__filename)(n);') }, AT(js + ":5", "createRequire createRequire it can load or run a file the walk cannot name")],
    ["B2: module[...]", { [js]: append('module["require"]("./peek-new");') }, AT(js + ":5", "module\\[ module\\[ it can load or run a file the walk cannot name")],
    ["B3: a Worker", { [js]: append('new (require("node:worker_threads").Worker)(path.join(__dirname, "peek-new.js"));') }, AT(js + ":5", "Worker Worker it can load or run a file the walk cannot name")],
    ["B4: eval of file text", { [js]: append('eval(require("node:fs").readFileSync(path.join(__dirname, "peek-new.js"), "utf8"));') }, AT(js + ":5", "eval\\( eval\\( it can load or run a file the walk cannot name")],
    ["B5: child_process.exec through the module object", { [js]: append('require("node:child_process").exec("bash " + path.join(__dirname, "peek-new.sh"));') }, AT(js + ":5", '"node:child_process" "node:child_process" child_process is used only through')],
    ["B6: spawnSync of /bin/bash", { [js]: append('spawnSync("/bin/bash", [path.join(__dirname, "peek-new.sh")]);') }, AT(js + ":5", 'spawnSync "/bin/bash" names no file the walk can read')],
    ["B7: spawnSync of ./name", { [js]: append('spawnSync("./peek-new.sh", [], { cwd: __dirname });') }, UNLISTED("scripts/verify/peek-new.sh", js + ":5")],
    ["B8: new Function of file text", { [js]: append('new Function(require("node:fs").readFileSync(path.join(__dirname, "peek-new.js"), "utf8"))();') }, AT(js + ":5", "Function\\( Function\\( it can load or run a file the walk cannot name")],
    ["D4: a toolchain line runs a repo file", { [PROBE]: (text) => text.replace("# run-checks: push-range\n", "# run-checks: push-range\n# run-checks: toolchain bash scripts/verify/peek-new.sh\n") }, UNLISTED("scripts/verify/peek-new.sh", PROBE + ":3")],
    ["V2: the check sources a judged file", { [PROBE]: append("source functions/src/peek-new.sh"), "functions/src/peek-new.sh": "true\n" }, UNLISTED("functions/src/peek-new.sh", PROBE)],
    ["V2: the check runs a judged file with node", { [PROBE]: append("node functions/src/peek-new.js") }, UNLISTED("functions/src/peek-new.js", PROBE + ":8")],
  ];
  const missed = cases.filter(([, edits, expected]) => !pinProblems(pinRepo(t, edits), FUNCTIONS_JUDGED).some((p) => expected.test(p))).map(([name]) => name);
  assert.deepEqual(missed, []);
});

test("honest forms pass the pin test: F1-F3 of attack 4, awk alternation, find -exec rm, node --test of a judged file", (t) => {
  const js = "scripts/verify/probe.js", helper = "scripts/verify/lib/helper.sh";
  const cases = [
    ["F1: a listed file after a backslash-newline", { [PROBE]: (text) => text.replace('node "$(dirname "$0")/../probe.js"', 'node \\\n  "$(dirname "$0")/../probe.js"') }],
    ["F2: require( inside a string", { [js]: append('console.error("hint: require(name) needs a literal");') }],
    ["F3: require( inside a trailing comment", { [js]: append("const z = 1; // see require(n) above") }],
    ["an awk program with an alternation", { [helper]: append("awk '/(error|warning)/ { print }' /dev/null") }],
    ["find -exec of a command on ALLOW", { [helper]: append("find /tmp -name x -exec rm {} \\;") }],
    ["node --test of a judged file", { [PROBE]: append("node --test functions/src/peek-new.js") }],
  ];
  const failed = cases.map(([name, edits]) => [name, pinProblems(pinRepo(t, edits), FUNCTIONS_JUDGED)]).filter(([, problems]) => problems.length);
  assert.deepEqual(failed, []);
});

test("a dynamic line keys on the argument as written, so an edit of the site turns it stale", (t) => {
  const listed = (code) => ({ [PROBE]: (text) => text.replace("set -euo pipefail\n", "set -euo pipefail\n# run-checks: runner scripts/verify/peek-new.js\n# run-checks: dynamic scripts/verify/probe.js:5 n -> scripts/verify/peek-new.js\n"), "scripts/verify/probe.js": append(code) });
  assert.deepEqual(pinProblems(pinRepo(t, listed("require(n);")), FUNCTIONS_JUDGED), []);
  const changed = pinProblems(pinRepo(t, listed("require(n + \".js\");")), FUNCTIONS_JUDGED);
  assert.ok(changed.some((p) => p === PROBE + ":7: the dynamic line names scripts/verify/probe.js:5 n, where the walk finds no such site. Fix: point it at the site's file:line and argument now, or remove it"), changed.join("\n"));
  const bare = { [PROBE]: append("# run-checks: dynamic scripts/verify/probe.js:5 -> scripts/verify/peek-new.js"), "scripts/verify/probe.js": append("require(n);") };
  assert.ok(pinProblems(pinRepo(t, bare), FUNCTIONS_JUDGED).some((p) => p.startsWith(PROBE + ":8: a dynamic line reads \"# run-checks: dynamic <file>:<line> <the argument as written")));
});

test("a listed dynamic site fails when a value it uses comes from a site the walk cannot compute (D1, D2 of attack 4)", (t) => {
  const site = (assignment) => ({ [PROBE]: (text) => text.replace("set -euo pipefail\n", "set -euo pipefail\n# run-checks: runner scripts/verify/peek-new.js\n# run-checks: dynamic scripts/verify/checks.d/46-probe.sh:11 \"$x\" -> scripts/verify/peek-new.js\n") + assignment + '\nnode "$x"\n' });
  assert.deepEqual(pinProblems(pinRepo(t, site('x="scripts/verify/peek-new.js"')), FUNCTIONS_JUDGED), []);
  const computed = pinProblems(pinRepo(t, site('x="scripts/verify/peek-$(printf new).js"')), FUNCTIONS_JUDGED);
  assert.ok(computed.some((p) => p.startsWith(PROBE + ": " + PROBE + ':10 x= "scripts/verify/peek-$(printf new).js" sets $x (used at ' + PROBE + ":11) to a value that is not a literal")), computed.join("\n"));
  const wrapper = { [PROBE]: (text) => text.replace("set -euo pipefail\n", "set -euo pipefail\n# run-checks: runner scripts/verify/peek-new.sh\n# run-checks: dynamic scripts/verify/probe.js:5 p -> scripts/verify/peek-new.sh\n# run-checks: dynamic scripts/verify/probe.js:6 'path.join(__dirname, \"peek-new.sh\")' -> scripts/verify/peek-new.sh\n"), "scripts/verify/probe.js": append('function run(p) { return spawnSync("bash", [p]); }\nrun(path.join(__dirname, "peek-new.sh"));') };
  assert.deepEqual(pinProblems(pinRepo(t, wrapper), FUNCTIONS_JUDGED), []);
  const caller = pinProblems(pinRepo(t, { ...wrapper, "scripts/verify/probe.js": append('function run(p) { return spawnSync("bash", [p]); }\nrun(path.join(__dirname, "peek-new.sh"));\nrun(process.env.X);') }), FUNCTIONS_JUDGED);
  assert.ok(caller.some((p) => p.startsWith(PROBE + ": scripts/verify/probe.js:7 the value process.env.X sets a value of p (used at scripts/verify/probe.js:5) that the walk cannot compute")), caller.join("\n"));
});

test("a judged file that is run is still walked for the loads it makes outside its folder (finding 5 of attack 4)", (t) => {
  const judged = { judged: { [PROBE]: [{ re: /^functions\/(src|test)\//, why: "the code the probe check tests", via: ["scripts/verify/probe.js:6"] }] } };
  const tree = (inner) => ({
    [PROBE]: (text) => text.replace("set -euo pipefail\n", "set -euo pipefail\n# run-checks: dynamic scripts/verify/probe.js:6 'path.join(__dirname, rel)' -> functions/src/run.sh\n"),
    "scripts/verify/probe.js": append('const rel = "../../functions/src/run.sh";\nspawnSync("bash", [path.join(__dirname, rel)]);'),
    "functions/src/run.sh": "bash functions/src/two.sh\n",
    "functions/src/two.sh": inner,
  });
  assert.deepEqual(pinProblems(pinRepo(t, tree("true\n")), judged), []);
  assert.deepEqual(pinProblems(pinRepo(t, tree("source scripts/verify/peek-new.sh\n")), judged), [PROBE + ": scripts/verify/peek-new.sh (named by functions/src/two.sh) is on no list. Fix: add the line \"# run-checks: runner scripts/verify/peek-new.sh\" in the first 10 lines of " + PROBE + ", or a JUDGED entry with the reason when the check judges that file"]);
});

test("class 3 of attack 5: a code operand of node -e, node -p, bash -c or trap is read as code in double quotes too, a node require from the repo top, and an expansion inside node code fails", (t) => {
  const helper = "scripts/verify/lib/helper.sh";
  const UNLISTED = (rel, by) => new RegExp("^" + PROBE + ": " + rel.replace(/[.]/g, "\\.") + " \\(named by " + by.replace(/[.]/g, "\\.") + "\\) is on no list");
  const AT = (key, text) => new RegExp("^" + PROBE + ": " + key.replace(/[.]/g, "\\.") + " " + text);
  const cases = [
    ["node -e, single quotes inside double quotes", { [helper]: append("node -e \"require('./scripts/verify/peek-new')\"") }, UNLISTED("scripts/verify/peek-new.js", helper)],
    ["node -e, escaped double quotes inside double quotes", { [helper]: append('node -e "require(\\"./scripts/verify/peek-new\\")"') }, UNLISTED("scripts/verify/peek-new.js", helper)],
    ["node -p in double quotes", { [helper]: append("node -p \"require('./scripts/verify/peek-new')\"") }, UNLISTED("scripts/verify/peek-new.js", helper)],
    ["node -e of process.argv in double quotes", { [helper]: append('node -e "require(process.argv[1])" "$root/scripts/verify/"peek-new.js') }, AT(helper + ":2", "require process\\.argv\\[1\\] names no file the walk can read")],
    ["node -e with an expansion inside double quotes", { [helper]: append("node -e \"require('$root/scripts/verify/peek-new')\"") }, AT(helper + ":2", "node \"require\\('\\$root/scripts/verify/peek-new'\\)\" names no file the walk can read")],
    ["node -e reads a relative require from the repo top, not the shell file's folder", { [helper]: append("node -e 'require(\"./helper.sh\")'"), "helper.sh": "true\n" }, UNLISTED("helper.sh", helper)],
    ["bash -c in double quotes", { [helper]: append('bash -c "bash scripts/verify/peek-new.sh"') }, UNLISTED("scripts/verify/peek-new.sh", helper + ":2")],
    ["trap in double quotes", { [helper]: append('trap "bash scripts/verify/peek-new.sh" EXIT') }, UNLISTED("scripts/verify/peek-new.sh", helper + ":2")],
    ["node --eval= before a listed file", { [helper]: append("node --eval=\"require('./scripts/verify/peek-new')\" scripts/verify/probe.js") }, AT(helper + ":2", "node --eval=")],
  ];
  const missed = cases.filter(([, edits, expected]) => !pinProblems(pinRepo(t, edits), FUNCTIONS_JUDGED).some((p) => expected.test(p))).map(([name]) => name);
  assert.deepEqual(missed, []);
});

test("class 8 of attack 5: sort, head, false and a here= folder set by cd and pwd pass the pin test", (t) => {
  const helper = "scripts/verify/lib/helper.sh";
  const cases = [
    ["sort", { [helper]: append("git ls-files | sort -u") }],
    ["head", { [helper]: append("printf '%s\\n' a b | head -n 1") }],
    ["false", { [helper]: append("false || true") }],
    ["a here= folder from BASH_SOURCE", { [PROBE]: append('here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"\nnode "$here/../probe.js"') }],
    ["a here= folder from $0", { [PROBE]: append('here="$(cd "$(dirname "$0")" && pwd)"\nsource "$here/../lib/helper.sh"') }],
  ];
  const failed = cases.map(([name, edits]) => [name, pinProblems(pinRepo(t, edits), FUNCTIONS_JUDGED)]).filter(([, problems]) => problems.length);
  assert.deepEqual(failed, []);
});

test("class 8 of attack 5: sort --compress-program (or a --co prefix) and a here= of any other value fail the pin test", (t) => {
  const helper = "scripts/verify/lib/helper.sh";
  const AT = (key, text) => new RegExp("^" + PROBE + ": " + key.replace(/[.]/g, "\\.") + " " + text);
  const cases = [
    ["sort --compress-program", { [helper]: append("git ls-files | sort --compress-program=bash") }, AT(helper + ":2", "sort sort is sort in a form that can run a file or code")],
    ["sort --co, a prefix of --compress-program", { [helper]: append("git ls-files | sort --co=bash") }, AT(helper + ":2", "sort sort is sort in a form that can run a file or code")],
    ["a here= of another value", { [PROBE]: append('here="$root/scripts/verify"\nbash "$here/peek-new.sh"') }, AT(PROBE + ":9", 'bash "\\$here/peek-new\\.sh" names no file the walk can read')],
    ["a here= set twice, once by the idiom", { [PROBE]: append('here="$(cd "$(dirname "$0")" && pwd)"\nhere="$root/scripts/verify"\nbash "$here/peek-new.sh"') }, AT(PROBE + ":10", 'bash "\\$here/peek-new\\.sh" names no file the walk can read')],
  ];
  const missed = cases.filter(([, edits, expected]) => !pinProblems(pinRepo(t, edits), FUNCTIONS_JUDGED).some((p) => expected.test(p))).map(([name]) => name);
  assert.deepEqual(missed, []);
});

// Pre-review attack 6 of harness-scope: each form below ran or loaded a file on no list, or a form that
// checks.d/README says fails passed, and the pin test stayed green.
test("attack 6: a load by a judged run file, a folder require, awk -fFILE, sed -nf, a function of another process, a ./ spawn, npm run, node load options, process.execve, a cd, tee and chmod fail the pin test", (t) => {
  const js = "scripts/verify/probe.js", helper = "scripts/verify/lib/helper.sh";
  const UNLISTED = (rel, by) => new RegExp("^" + PROBE + ": " + rel.replace(/[.]/g, "\\.") + " \\(named by " + by.replace(/[.]/g, "\\.") + "\\) is on no list");
  const AT = (key, text) => new RegExp("^" + PROBE + ": " + key.replace(/[.]/g, "\\.") + " " + text);
  const judgedRun = { judged: { [PROBE]: [{ ...FUNCTIONS_JUDGED.judged[PROBE][0], via: [PROBE + ":8"] }] } };
  const peekAwk = { "scripts/verify/peek.awk": 'BEGIN { system("bash scripts/verify/peek-new.sh") }\n' };
  const cases = [
    ["X1: a source by a judged run file", { [PROBE]: append("bash functions/src/run.sh"), "functions/src/run.sh": "source functions/src/helper.sh\n", "functions/src/helper.sh": "bash scripts/verify/peek-new.sh\n" }, UNLISTED("scripts/verify/peek-new.sh", "functions/src/helper.sh:1"), judgedRun],
    ["X1b: a . by a judged run file", { [PROBE]: append("bash functions/src/run.sh"), "functions/src/run.sh": ". functions/src/helper.sh\n", "functions/src/helper.sh": "bash scripts/verify/peek-new.sh\n" }, UNLISTED("scripts/verify/peek-new.sh", "functions/src/helper.sh:1"), judgedRun],
    ["X1: a require by a judged run file", { [PROBE]: append("node functions/src/run.js"), "functions/src/run.js": 'require("./helper");\n', "functions/src/helper.js": 'require("../../scripts/verify/peek-new");\n' }, UNLISTED("scripts/verify/peek-new.js", "functions/src/helper.js"), judgedRun],
    ["X1: a dynamic source by a judged run file", { [PROBE]: append("bash functions/src/run.sh\n# run-checks: dynamic functions/src/run.sh:1 \"$HELPER\" -> functions/src/helper.sh"), "functions/src/run.sh": 'source "$HELPER"\n', "functions/src/helper.sh": "bash scripts/verify/peek-new.sh\n" }, UNLISTED("scripts/verify/peek-new.sh", "functions/src/helper.sh:1"), judgedRun],
    ["X2: require(\"..\")", { [js]: append('require("..");'), "scripts/index.js": "module.exports = 1;\n" }, UNLISTED("scripts/index.js", js)],
    ["X2b: require(\".\")", { [js]: append('require(".");'), "scripts/verify/index.js": "module.exports = 1;\n" }, UNLISTED("scripts/verify/index.js", js)],
    ["X2: a folder require through package.json main", { [js]: append('require("./pkg");'), "scripts/verify/pkg/package.json": '{ "main": "main.js" }\n', "scripts/verify/pkg/main.js": "module.exports = 1;\n" }, UNLISTED("scripts/verify/pkg/main.js", js)],
    ["X7: awk -fFILE", { [helper]: append("awk -fscripts/verify/peek.awk /dev/null"), ...peekAwk }, AT(helper + ":2", "awk awk is awk in a form that can run a file or code")],
    ["X7: awk --file=FILE", { [helper]: append("awk --file=scripts/verify/peek.awk /dev/null"), ...peekAwk }, AT(helper + ":2", "awk awk is awk in a form that can run a file or code")],
    ["X8: sed -nf FILE", { [helper]: append("sed -nf scripts/verify/peek.sed /dev/null"), "scripts/verify/peek.sed": "p\n" }, AT(helper + ":2", "sed sed is sed in a form that can run a file or code")],
    ["X9: a function of the check hides a command in another bash process", { [PROBE]: append("arch() { uname -m; }\nbash scripts/verify/lib/other.sh"), "scripts/verify/lib/other.sh": "arch -arm64 bash scripts/verify/peek-new.sh\n" }, AT("scripts/verify/lib/other.sh:1", "arch arch is a command the walk does not know")],
    ["X9: a function of a sourced file inside bash -c", { [PROBE]: append("bash -c 'probe_helper'") }, AT(PROBE + ":8", "probe_helper probe_helper is a command the walk does not know")],
    ["X9: a helper sourced by two processes shares no function between them", { [PROBE]: append("arch() { uname -m; }\nbash scripts/verify/lib/other.sh"), "scripts/verify/lib/other.sh": "source scripts/verify/lib/helper.sh\narch -arm64 bash scripts/verify/peek-new.sh\n" }, AT("scripts/verify/lib/other.sh:2", "arch arch is a command the walk does not know")],
    ["X9: a file that the check both sources and runs", { [PROBE]: append("arch() { uname -m; }\nsource scripts/verify/lib/other.sh\nbash scripts/verify/lib/other.sh"), "scripts/verify/lib/other.sh": 'v="$root/scripts/verify"\narch -arm64 bash "$v/peek-new.sh"\n' }, AT("scripts/verify/lib/other.sh:2", "arch arch is a command the walk does not know")],
    ["X9: command never runs a function", { [PROBE]: append('arch() { uname -m; }\nv="$root/scripts/verify"\ncommand arch -arm64 bash "$v/peek-new.sh"') }, AT(PROBE + ":10", "arch command is a command the walk does not know")],
    ["X3: a spawn operand ./x resolves from the repo top", { [js]: append('spawnSync(process.execPath, ["./peek-new.js"]);'), "peek-new.js": "module.exports = 1;\n" }, UNLISTED("peek-new.js", js + ":5")],
    ["X3: a spawn operand ./x with a cwd option", { [js]: append('spawnSync(process.execPath, ["./peek-new.js"], { cwd: path.join(__dirname, "lib") });') }, AT(js + ":5", 'node "\\./peek-new\\.js" names no file the walk can read')],
    ["X3: a spawn operand ./x with a quoted cwd key", { [js]: append('spawnSync(process.execPath, ["./peek-new.js"], { "cwd": "lib" });'), "peek-new.js": "module.exports = 1;\n" }, AT(js + ":5", 'node "\\./peek-new\\.js" names no file the walk can read')],
    ["X4: npm --ignore-scripts run", { [PROBE]: append("npm --ignore-scripts --prefix scripts/verify run peek") }, AT(PROBE + ":8", "npm npm is npm in a form that can run a file or code")],
    ["X4: npm test --ignore-scripts", { [PROBE]: append("npm test --ignore-scripts") }, AT(PROBE + ":8", "npm npm is npm in a form that can run a file or code")],
    ["X4: npm start --ignore-scripts", { [PROBE]: append("npm start --ignore-scripts") }, AT(PROBE + ":8", "npm npm is npm in a form that can run a file or code")],
    ["X5: node --env-file=", { [helper]: append("node --env-file=scripts/verify/peek.env scripts/verify/probe.js") }, AT(helper + ":2", "node --env-file=scripts/verify/peek\\.env names no file the walk can read")],
    ["X6: node --test --test-reporter= of a file", { [PROBE]: append("node --test --test-reporter=./peek-reporter.mjs functions/src/peek-new.js") }, AT(PROBE + ":8", "node --test-reporter=\\./peek-reporter\\.mjs names no file the walk can read")],
    ["X12: an indirect eval", { [js]: append('(0, eval)("1");') }, AT(js + ":5", "eval eval it can load or run a file the walk cannot name")],
    ["X13: process.execve", { [js]: append('process.execve("/bin/bash", ["bash"]);') }, AT(js + ":5", "process\\.execve process\\.execve it can load or run a file the walk cannot name")],
    ["X10: a cd and then a relative name that is also at the repo top", { [PROBE]: append("cd functions && bash scripts/verify/lib/helper.sh"), "functions/scripts/verify/lib/helper.sh": "true\n" }, AT(PROBE + ":8", "bash scripts/verify/lib/helper\\.sh names no file the walk can read")],
    ["X10: a cd and then a relative require in node -e", { [PROBE]: append("cd functions && node -e 'require(\"./scripts/verify/probe\")'") }, AT(PROBE + ":8", 'require "\\./scripts/verify/probe" names no file the walk can read')],
    ["X10: a file that a spawn with a cwd runs, through a dynamic line", { [PROBE]: (text) => text.replace("set -euo pipefail\n", "# run-checks: runner scripts/verify/lib/other.sh\nset -euo pipefail\n") + "# run-checks: dynamic scripts/verify/probe.js:5 process.argv[2] -> scripts/verify/lib/other.sh\n", [js]: append('spawnSync("bash", [process.argv[2]], { cwd: path.join(__dirname, "lib") });'), "scripts/verify/lib/other.sh": "bash scripts/verify/lib/helper.sh\n" }, AT("scripts/verify/lib/other.sh:1", "bash scripts/verify/lib/helper\\.sh names no file the walk can read")],
    ["X10: a file walked from the repo top first and then reached after a cd", { [PROBE]: append("bash scripts/verify/lib/other.sh"), "scripts/verify/lib/other.sh": "bash scripts/verify/lib/third.sh\nbash scripts/verify/lib/helper.sh\n", "scripts/verify/lib/third.sh": 'cd functions && bash "$root/scripts/verify/lib/other.sh"\n' }, AT("scripts/verify/lib/other.sh:2", "bash scripts/verify/lib/helper\\.sh names no file the walk can read")],
    ["X10: a sourced file that changes the folder outside a subshell", { [helper]: append("cd functions") }, new RegExp("^" + PROBE + ": scripts/verify/lib/helper\\.sh changes the folder outside a subshell and " + PROBE + " sources it")],
    ["tee to a name with no extension", { [helper]: append('printf x | tee "$log"') }, AT(helper + ":2", "tee tee is tee in a form that can run a file or code")],
    ["tee to a script path", { [helper]: append("printf x | tee scripts/verify/peek-new.sh") }, AT(helper + ":2", "tee tee is tee in a form that can run a file or code")],
    ["chmod +x of a file the walk does not follow", { [helper]: append('chmod +x "$work/run-me"') }, AT(helper + ":2", "chmod chmod is chmod in a form that can run a file or code")],
  ];
  const missed = cases.filter(([, edits, expected, opts]) => !pinProblems(pinRepo(t, edits), opts || FUNCTIONS_JUDGED).some((p) => expected.test(p))).map(([name]) => name);
  assert.deepEqual(missed, []);
});

test("attack 6: date, ls, tee, wait, chmod, seq, npm ci, a built-in test reporter, a function of a sourced file, a cd in a subshell and a here= from pwd -P pass the pin test", (t) => {
  const helper = "scripts/verify/lib/helper.sh";
  const cases = [
    ["date", { [helper]: append('started="$(date +%s)"') }],
    ["ls", { [helper]: append("ls functions >/dev/null") }],
    ["tee to /dev/null", { [helper]: append("printf x | tee /dev/null >/dev/null") }],
    ["tee to a log", { [helper]: append('printf x | tee -a "$root/out.log" >/dev/null') }],
    ["wait", { [helper]: append("sleep 0 & wait") }],
    ["chmod +x of a file the walk follows", { [helper]: append("chmod +x scripts/verify/lib/helper.sh") }],
    ["chmod without x", { [helper]: append('chmod 644 "$root/out.log"') }],
    ["seq", { [helper]: append("seq 1 3 >/dev/null") }],
    ["npm ci --ignore-scripts", { [PROBE]: append("npm ci --ignore-scripts --prefix functions") }],
    ["node --test --test-reporter=spec", { [PROBE]: append("node --test --test-reporter=spec functions/src/peek-new.js") }],
    ["a function of a file the check sources", { [PROBE]: append("probe_helper") }],
    ["a cd inside a subshell", { [PROBE]: append("(cd functions && pwd)\nbash scripts/verify/lib/helper.sh") }],
    ["a here= folder from pwd -P", { [PROBE]: append('here="$(cd "$(dirname "$0")" && pwd -P)"\nsource "$here/../lib/helper.sh"') }],
  ];
  const failed = cases.map(([name, edits]) => [name, pinProblems(pinRepo(t, edits), FUNCTIONS_JUDGED)]).filter(([, problems]) => problems.length);
  assert.deepEqual(failed, []);
});

// Pre-review attack 7 of harness-scope: node --test with no file ran every test file under its folder, a file that a
// node --test site of the check runs was never walked, and plain df, du, pgrep, plutil and id were refused.
const PEEK_TEST = { "functions/src/peek.test.js": 'require("../../scripts/verify/peek-new");\n' };
test("attack 7: node --test with no file and a file that a node --test site runs fail the pin test, and perl -ne still fails", (t) => {
  const js = "scripts/verify/probe.js", helper = "scripts/verify/lib/helper.sh";
  const AT = (key, text) => new RegExp("^" + PROBE + ": " + key.replace(/[.]/g, "\\.") + " " + text);
  const cases = [
    ["A1: node --test with no file", { [PROBE]: append("node --test >/dev/null") }, AT(PROBE + ":8", "node --test runs every test file under its folder")],
    ["A1b: node --test with a name pattern and no file", { [PROBE]: append("node --test --test-name-pattern=x") }, AT(PROBE + ":8", "node --test runs every test file under its folder")],
    ["A1c: a spawn of node --test with no file", { [js]: append('spawnSync(process.execPath, ["--test"]);') }, AT(js + ":5", "node --test runs every test file under its folder")],
    ["B: a file that a node --test site runs requires a file outside its entry", { [PROBE]: append("node --test functions/src/peek.test.js"), ...PEEK_TEST }, new RegExp("^" + PROBE + ": scripts/verify/peek-new\\.js \\(named by functions/src/peek\\.test\\.js\\) is on no list")],
    ["perl -ne", { [helper]: append("printf 'x\\n' | perl -ne 'print if -f $_'") }, AT(helper + ":2", "perl perl is perl in a form that can run a file or code")],
  ];
  const missed = cases.filter(([, edits, expected]) => !pinProblems(pinRepo(t, edits), FUNCTIONS_JUDGED).some((p) => expected.test(p))).map(([name]) => name);
  assert.deepEqual(missed, []);
});

test("attack 7: plain df, du, pgrep, plutil and id pass the pin test, and a node --test file of an opaque entry is not walked", (t) => {
  const helper = "scripts/verify/lib/helper.sh";
  const opaque = { judged: { [PROBE]: [{ ...FUNCTIONS_JUDGED.judged[PROBE][0], opaque: "the probe check judges what its tests load" }] } };
  const cases = [
    ["df", { [helper]: append('df -k "$root" >/dev/null') }],
    ["du", { [helper]: append("du -sk functions >/dev/null") }],
    ["pgrep", { [helper]: append("pgrep -f run-merge-gate >/dev/null || true") }],
    ["plutil", { [helper]: append('plutil -lint "$root/parentodo-ios/Parentodo/Info.plist" >/dev/null') }],
    ["id", { [helper]: append('me="$(id -un)"') }],
    ["node --test of a file in an opaque entry", { [PROBE]: append("node --test functions/src/peek.test.js"), ...PEEK_TEST }, opaque],
  ];
  const failed = cases.map(([name, edits, opts]) => [name, pinProblems(pinRepo(t, edits), opts || FUNCTIONS_JUDGED)]).filter(([, problems]) => problems.length);
  assert.deepEqual(failed, []);
});

// Review r4 of harness-scope: a -v, -h, --help or --version anywhere on a node line dropped every site on it, though
// node runs the script named before such an option; and plutil passed in forms that write a file.
test("r4: a node line with -v, -h, --help or --version after its script still has its sites, and plutil fails in every form that writes a file", (t) => {
  const js = "scripts/verify/probe.js", helper = "scripts/verify/lib/helper.sh";
  const DYN = (file, text) => (p) => p.startsWith(PROBE + ": " + file + ":") && p.includes(text) && /names no file the walk can read/.test(p);
  const AT = (key, text) => (p) => p.startsWith(PROBE + ": " + key + " " + text);
  const WRITES = AT(helper + ":2", "plutil plutil is plutil in a form that can run a file or code");
  const JS_WRITES = (p) => p.startsWith(PROBE + ": " + js + ":") && p.includes(" is plutil in a form that can run a file or code");
  const NO_LIST = (p) => p.startsWith(PROBE + ": scripts/verify/peek-new.js (named by functions/src/peek.test.js) is on no list");
  const cases = [
    ["node <var path> -v", { [PROBE]: append('D="scripts/verify"\nnode "$D/peek-new.js" -v') }, DYN(PROBE, "peek-new.js")],
    ["node <var path> --version", { [PROBE]: append('D="scripts/verify"\nnode "$D/peek-new.js" --version') }, DYN(PROBE, "peek-new.js")],
    ["a spawn of node <built path> --help", { [js]: append('spawnSync(process.execPath, [path.join(__dirname, "peek-new.js"), "--help"]);') }, DYN(js, "path.join")],
    ["node --test <file> -h", { [PROBE]: append("node --test functions/src/peek.test.js -h"), ...PEEK_TEST }, NO_LIST],
    ["node --test <file> -v <file>", { [PROBE]: append("node --test functions/src/peek-new.js -v functions/src/peek.test.js"), ...PEEK_TEST }, NO_LIST],
    ["node --test <file> --help <file>", { [PROBE]: append("node --test functions/src/peek-new.js --help functions/src/peek.test.js"), ...PEEK_TEST }, NO_LIST],
    ["node --test <file> -e <file>", { [PROBE]: append("node --test functions/src/peek-new.js -e functions/src/peek.test.js"), ...PEEK_TEST }, AT(PROBE + ":8", "node -e names no file the walk can read")],
    ["a spawn of node --test <file> -h <file>", { [js]: append('spawnSync(process.execPath, ["--test", "functions/src/peek-new.js", "-h", "functions/src/peek.test.js"]);'), ...PEEK_TEST }, NO_LIST],
    ["plutil $'\\x2dconvert'", { [helper]: append("plutil $'\\x2dconvert' json parentodo-ios/Parentodo/Info.plist") }, WRITES],
    ["plutil with an option in a variable", { [helper]: append('op=-convert; plutil "$op" json parentodo-ios/Parentodo/Info.plist') }, WRITES],
    ["plutil \"$@\"", { [helper]: append('pl() { plutil "$@"; }') }, WRITES],
    ["sort $'\\x2d-compress-program=sh'", { [helper]: append("sort $'\\x2d-compress-program=sh' /dev/null") }, AT(helper + ":2", "sort sort is sort in a form that can run a file or code")],
    ["plutil with an unquoted variable, which splits", { [helper]: append('x="-convert xml1 parentodo-ios/Parentodo/Info.plist"; plutil $x') }, WRITES],
    ["plutil \"\"$v, which splits", { [helper]: append('v="-convert json f"; plutil ""$v') }, WRITES],
    ["plutil ''$(...)", { [helper]: append("plutil ''$(echo -convert json f)") }, WRITES],
    ["plutil <file>\"\"$v", { [helper]: append('v=" -o scripts/verify/peek-new.js"; plutil -convert json -o - f""$v') }, WRITES],
    ["plutil {a,b} brace expansion", { [helper]: append("plutil {-convert,json,f}") }, WRITES],
    ["a JS plutil spread", { [js]: append('const a = ["-convert", "json", "f"]; execFileSync("plutil", [...a]);') }, JS_WRITES],
    ["a JS plutil args list that is not one array literal", { [js]: append('const a = ["-convert", "json", "f"]; execFileSync("plutil", [].concat(a));') }, JS_WRITES],
    ["a JS shell string with plutil \"\"$1", { [js]: (text) => text.replace("{ execFileSync, spawnSync }", "{ execFileSync, execSync, spawnSync }") + "execSync('plutil \"\"$1');\n" }, (p) => p.startsWith(PROBE + ": " + js + ":") && /plutil/.test(p)],
    ["a JS sort with an args list that is not one array literal", { [js]: append('execFileSync("sort", ["--compress-program=sh"].concat(n));') }, (p) => p.startsWith(PROBE + ": " + js + ":") && p.includes(" is sort in a form that can run a file or code")],
    ["a JS tee with an args list that is not one array literal", { [js]: append('execFileSync("tee", ["out"].concat(n));') }, (p) => p.startsWith(PROBE + ": " + js + ":") && p.includes(" is tee in a form that can run a file or code")],
    ["a JS spawn with a quoted shell key", { [js]: append('execFileSync("ls", ["f"], { "shell": true });') }, (p) => p.startsWith(PROBE + ": " + js + ":") && /shell/.test(p)],
    ["a JS spawn with the shell shorthand", { [js]: append('const shell = true; execFileSync("ls", ["f"], { shell });') }, (p) => p.startsWith(PROBE + ": " + js + ":") && /shell/.test(p)],
    ["plutil \"${a[@]}\"", { [helper]: append('a=(-convert json f); plutil "${a[@]}"') }, WRITES],
    ["plutil \"${a[@]:0}\"", { [helper]: append('a=(-convert json f); plutil "${a[@]:0}"') }, WRITES],
    ["plutil $'\\u002do', which bash 3.2 does not decode", { [helper]: append("plutil -convert json $'\\u002do' - parentodo-ios/Parentodo/Info.plist") }, WRITES],
    ["plutil $'\\UFFFFFFFF'", { [helper]: append("plutil $'\\UFFFFFFFF' parentodo-ios/Parentodo/Info.plist") }, WRITES],
    ["sort $'--compress-program=\\u0073h'", { [helper]: append("sort $'--compress-program=\\u0073h' /dev/null") }, AT(helper + ":2", "sort sort is sort in a form that can run a file or code")],
    ["tee $'out\\0.txt', which bash 3.2 ends at the NUL", { [helper]: append("printf x | tee $'out\\0.txt' >/dev/null") }, AT(helper + ":2", "tee tee is tee in a form that can run a file or code")],
    ["awk 'BEGIN{sys'$'\\0''tem(...)}', a NUL split inside one word", { [helper]: append("awk 'BEGIN{sys'$'\\0''tem(\"x\")}' /dev/null") }, (p) => p.startsWith(helper + ":2") || p.includes(" " + helper + ":2 ")],
    ["sort -$'\\0'-compress-program=sh", { [helper]: append("sort -$'\\0'-compress-program=sh /dev/null") }, AT(helper + ":2", "sort sort is sort in a form that can run a file or code")],
    ["a JS spawn with an escaped shell key", { [js]: append('execFileSync("ls", ["f"], { "sh\\x65ll": true });') }, (p) => p.startsWith(PROBE + ": " + js + ":") && /shell/.test(p)],
    ["a JS spawn with a unicode-escaped shell key", { [js]: append('execFileSync("ls", ["f"], { \\u0073hell: true });') }, (p) => p.startsWith(PROBE + ": " + js + ":") && /shell/.test(p)],
    ["a JS spawn with a computed shell key", { [js]: append('execFileSync("ls", ["f"], { ["sh" + "ell"]: true });') }, (p) => p.startsWith(PROBE + ": " + js + ":") && /shell/.test(p)],
    ["a JS spawn with a code-point-escaped shell key", { [js]: append('execFileSync("ls", ["f"], { shel\\u{6c}: true });') }, (p) => p.startsWith(PROBE + ": " + js + ":") && /shell/.test(p)],
    ["a JS spawn with shell: true", { [js]: append('execFileSync("plutil", ["-p", "f"], { shell: true });') }, (p) => p.startsWith(PROBE + ": " + js + ":") && /shell/.test(p)],
    ["a JS plutil args array in a variable", { [js]: append('const a = ["-convert", "json", "f"]; execFileSync("plutil", a);') }, JS_WRITES],
    ["a JS plutil option in a variable", { [js]: append('const op = "-convert"; execFileSync("plutil", [op, "json", "f"]);') }, JS_WRITES],
    ["plutil -convert in place", { [helper]: append("plutil -convert xml1 parentodo-ios/Parentodo/Info.plist") }, WRITES],
    ["plutil -insert", { [helper]: append("plutil -insert k -string v parentodo-ios/Parentodo/Info.plist") }, WRITES],
    ["plutil -replace", { [helper]: append("plutil -replace k -string v parentodo-ios/Parentodo/Info.plist") }, WRITES],
    ["plutil -remove", { [helper]: append("plutil -remove k parentodo-ios/Parentodo/Info.plist") }, WRITES],
    ["plutil -create", { [helper]: append("plutil -create xml1 scripts/verify/peek-new.sh") }, WRITES],
    ["plutil -extract to a format other than raw, in place", { [helper]: append("plutil -extract k xml1 parentodo-ios/Parentodo/Info.plist") }, WRITES],
    ["plutil -o <path>", { [helper]: append("plutil -convert json -o scripts/verify/peek-new.js parentodo-ios/Parentodo/Info.plist") }, WRITES],
    ["plutil -e <extension>", { [helper]: append("plutil -convert json -e js parentodo-ios/Parentodo/Info.plist") }, WRITES],
    ["plutil with an option it does not know", { [helper]: append("plutil -x parentodo-ios/Parentodo/Info.plist") }, WRITES],
  ];
  const missed = cases.filter(([, edits, expected]) => !pinProblems(pinRepo(t, edits), FUNCTIONS_JUDGED).some(expected)).map(([name]) => name);
  assert.deepEqual(missed, []);
});

test("r4: node -v and node --version alone, and the read forms of plutil, pass the pin test", (t) => {
  const js = "scripts/verify/probe.js", helper = "scripts/verify/lib/helper.sh";
  const cases = [
    ["node -v", { [helper]: append('v="$(node -v)"') }],
    ["node --version", { [helper]: append("node --version >/dev/null") }],
    ["plutil -p", { [helper]: append('plutil -p "$root/parentodo-ios/Parentodo/Info.plist" >/dev/null') }],
    ["plutil -type", { [helper]: append('plutil -type k "$root/parentodo-ios/Parentodo/Info.plist" >/dev/null') }],
    ["plutil -extract raw", { [helper]: append('w="$(plutil -extract WorkspacePath raw "$plist" 2>/dev/null || echo "")"') }],
    ["plutil -extract raw -o -", { [helper]: append('b="$(plutil -extract CFBundleIdentifier raw -o - "$plist_path")"') }],
    ["bash -c $'...' with an escaped line break", { [helper]: append("bash -c $'echo a\\necho b' >/dev/null") }],
    ["plutil -convert -o - in JS", { [js]: append('execFileSync("plutil", ["-convert", "json", "-o", "-", path.join(__dirname, "Info.plist")], { encoding: "utf8" });') }],
  ];
  const failed = cases.map(([name, edits]) => [name, pinProblems(pinRepo(t, edits), FUNCTIONS_JUDGED)]).filter(([, problems]) => problems.length);
  assert.deepEqual(failed, []);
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
  assert.deepEqual(symlinkProblems(REPO), []);
});
