// run-checks.sh --staged while a merge is in progress (MERGE_HEAD set): a merge of trusted dev/build is judged only on
// what it adds beyond both parents, and every lane-side edit inside it, a conflict resolution included, still is.
// The real runner, check 14 (DOC_LINE_DRIFT), check 63 (TEST_RENAME) and a stub tree check, in a scratch repo.
const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const test = require("node:test");
const { env, linkBody, linkScript } = require("../build/git-hooks.fixture.js");

const code = (n, prefix) => Array.from({ length: n }, (_, i) => "let " + prefix + (i + 1) + " = " + (i + 1)).join("\n") + "\n";
const testFile = (names, body = {}) => names.map((name) => 'test("' + name + '", () => {\n  ' + (body[name] || "assert.ok(true);") + "\n});\n").join("\n");
const SWIFT = "parentodo-ios/Parentodo/Sources/App/";
const DOC = "docs/design.md";
const TESTS = "scripts/verify/a.test.js";
const RENAMES = "scripts/verify/split-equivalence-renames.json";
// The tree stub: a staged file under data/ with FORBIDDEN in it is a finding, so it judges only the change.
const DATA_CHECK = [
  "#!/usr/bin/env bash",
  "# run-checks: tree",
  "set -euo pipefail",
  'cd "$PARENTODO_CHECK_ROOT"',
  'files="$(node scripts/verify/lib/changed-paths.js --staged --present -- data)"',
  'for f in $files; do if grep -q FORBIDDEN "$f"; then echo "DEMO: forbidden text at $f:1. Fix: remove it."; exit 1; fi; done',
  "",
].join("\n");

// dev/build with the scripts, four Swift files a doc cites by line, a test file and an empty rename list, and a lane
// branch checked out from it.
function repo(t) {
  const dir = fs.realpathSync(fs.mkdtempSync(path.join(os.tmpdir(), "run-checks-merge-")));
  t.after(() => fs.rmSync(dir, { recursive: true, force: true }));
  const git = (...args) => spawnSync("git", args, { cwd: dir, encoding: "utf8", env });
  const ok = (...args) => { const r = git(...args); assert.equal(r.status, 0, "git " + args.join(" ") + ": " + r.stderr); return r.stdout.trim(); };
  const put = (file, text) => { fs.mkdirSync(path.dirname(path.join(dir, file)), { recursive: true }); fs.writeFileSync(path.join(dir, file), text); };
  const read = (file) => fs.readFileSync(path.join(dir, file), "utf8");
  const edit = (file, change) => put(file, change(read(file)));
  const commit = (message) => { ok("add", "-A"); ok("-c", "core.hooksPath=/dev/null", "commit", "-q", "-m", message); return ok("rev-parse", "HEAD"); };
  const verify = path.join(__dirname);
  for (const file of ["check-doc-line-cites.js", "check-split-equivalence.js", "check-stamps.js", "lib/landing-base.js", "lib/changed-paths.js", "lib/run-check.sh", "lib/tree-bytes.js", "lib/doc-cites-parse.js", "lib/doc-cites-drift.js", "lib/doc-cites-history.js", "lib/doc-cites-stamps.js", "checks.d/README"]) {
    put("scripts/verify/" + file, fs.readFileSync(path.join(verify, file)));
  }
  put("scripts/verify/run-checks.sh", fs.readFileSync(path.join(verify, "run-checks.sh")));
  fs.mkdirSync(path.join(dir, "functions/tools"), { recursive: true });
  fs.copyFileSync(path.join(verify, "..", "..", "functions/tools/js-tokens.js"), path.join(dir, "functions/tools/js-tokens.js"));
  for (const check of ["14-doc-line-cites.sh", "63-test-renames.sh", "80-commit-subject.sh"]) linkScript(path.join(dir, "scripts/verify/checks.d", check), "verify/checks.d/" + check);
  linkBody(path.join(dir, "scripts/verify/checks.d/10-data.sh"), DATA_CHECK);
  for (const name of ["AppState", "Store", "Session", "Untouched"]) put(SWIFT + name + ".swift", code(30, name.toLowerCase()));
  put(DOC, "# Design\n\nSee AppState.swift:5-8.\nSee Store.swift:10.\nSee Session.swift:20.\nSee Untouched.swift:6.\n");
  put(TESTS, testFile(["t1", "t2", "t3"]));
  put(RENAMES, "[]\n");
  put("data/a.txt", "clean\n");
  ok("init", "-q", "-b", "dev/build");
  commit("chore: seed");
  ok("checkout", "-q", "-b", "lane");
  // A rename that a branch commits with its entry: the entry first names "0000000", then the commit that made it.
  const renameTest = (from, to) => {
    edit(TESTS, (text) => text.replace('test("' + from + '"', 'test("' + to + '"'));
    const entry = (sha) => JSON.stringify([...JSON.parse(read(RENAMES)).filter((e) => e.from !== "js: " + from),
      { file: TESTS, from: "js: " + from, to: "js: " + to, reason: "clearer name", commit: sha }], null, 2) + "\n";
    put(RENAMES, entry("0000000"));
    const sha = commit("test: rename " + from);
    put(RENAMES, entry(sha));
    commit("chore: record the rename commit");
  };
  const on = (branch, work) => { const back = ok("rev-parse", "--abbrev-ref", "HEAD"); ok("checkout", "-q", branch); work(); ok("checkout", "-q", back); };
  const merge = (branch) => git("-c", "core.hooksPath=/dev/null", "merge", "--no-commit", "--no-ff", branch);
  const staged = (extra = {}) => {
    ok("add", "-A");
    const r = spawnSync("bash", ["scripts/verify/run-checks.sh", "--staged"], { cwd: dir, encoding: "utf8", env: { ...env, PARENTODO_GATE_NO_CACHE: "1", ...extra } });
    return { status: r.status, out: r.stdout + r.stderr };
  };
  return { dir, git, ok, put, read, edit, commit, renameTest, on, merge, staged };
}
const shiftDown = (lines) => (text) => Array.from({ length: lines }, (_, i) => "// moved " + (i + 1)).join("\n") + "\n" + text;
const lineAt = (at, line) => (text) => { const all = text.split("\n"); all[at - 1] = line; return all.join("\n"); };
const drift = (out) => out.split("\n").filter((line) => line.startsWith("DOC_LINE_DRIFT"));
const renames = (out) => out.split("\n").filter((line) => line.startsWith("TEST_RENAME"));

test("a clean merge of dev/build that moved cited lines, in a file only it changed and in one both sides changed, reports no drift", (t) => {
  const r = repo(t);
  r.edit(SWIFT + "Store.swift", (text) => text + "let laneOnly = 1\n");
  // Lane content the lane's own commits brought: judged when they were made, so the merge leaves it alone too.
  r.put("data/lane.txt", "FORBIDDEN\n");
  r.commit("feat: lane store");
  r.on("dev/build", () => {
    r.edit(SWIFT + "AppState.swift", shiftDown(2));
    r.edit(SWIFT + "Store.swift", shiftDown(3));
    r.commit("refactor: dev/build moves the code");
  });
  assert.equal(r.merge("dev/build").status, 0);
  const run = r.staged();
  assert.deepEqual(drift(run.out), [], run.out);
  assert.equal(run.status, 0, run.out);
});

test("a clean merge of dev/build that renamed a test with its rename entry reports no TEST_RENAME", (t) => {
  const r = repo(t);
  r.on("dev/build", () => r.renameTest("t2", "t2 dev"));
  assert.equal(r.merge("dev/build").status, 0);
  const run = r.staged();
  assert.deepEqual(renames(run.out), [], run.out);
  assert.equal(run.status, 0, run.out);
});

test("an honest conflict resolution passes while dev/build also moved cited lines and renamed a test elsewhere in the merge", (t) => {
  const r = repo(t);
  r.edit(SWIFT + "Session.swift", lineAt(3, "let session3 = 30"));
  r.commit("feat: lane session");
  r.on("dev/build", () => {
    r.edit(SWIFT + "Session.swift", lineAt(3, "let session3 = 300"));
    r.edit(SWIFT + "AppState.swift", shiftDown(2));
    r.renameTest("t2", "t2 dev");
  });
  assert.notEqual(r.merge("dev/build").status, 0, "Session.swift conflicts");
  r.ok("checkout", "--ours", "--", SWIFT + "Session.swift");
  const run = r.staged();
  assert.deepEqual([...drift(run.out), ...renames(run.out)], [], run.out);
  assert.equal(run.status, 0, run.out);
});

test("a doc that dev/build pins to one of its own commits stays pinned to an ancestor through a resolved conflict", (t) => {
  const r = repo(t);
  r.edit(SWIFT + "Session.swift", lineAt(3, "let session3 = 30"));
  r.commit("feat: lane session");
  r.on("dev/build", () => {
    r.edit(SWIFT + "Session.swift", lineAt(3, "let session3 = 300"));
    const pin = r.commit("feat: dev session");
    r.put("docs/research/2026-11-28-snapshot.md", "<!-- cites-at: " + pin + " -->\n# Snapshot\n\nSee Store.swift:10.\n");
    r.commit("docs: dev snapshot");
  });
  assert.notEqual(r.merge("dev/build").status, 0, "Session.swift conflicts");
  r.put(SWIFT + "Session.swift", lineAt(3, "let session3 = 330")(r.ok("show", "HEAD:" + SWIFT + "Session.swift") + "\n"));
  const run = r.staged();
  assert.doesNotMatch(run.out, /DOC_LINE_PIN/, run.out);
  assert.equal(run.status, 0, run.out);
});

test("a conflict resolution that moves cited lines beyond the lane's side is still a drift", (t) => {
  const r = repo(t);
  r.edit(SWIFT + "Session.swift", lineAt(3, "let session3 = 30"));
  r.commit("feat: lane session");
  r.on("dev/build", () => { r.edit(SWIFT + "Session.swift", lineAt(3, "let session3 = 300")); r.commit("feat: dev session"); });
  assert.notEqual(r.merge("dev/build").status, 0, "Session.swift conflicts");
  r.ok("checkout", "--ours", "--", SWIFT + "Session.swift");
  r.edit(SWIFT + "Session.swift", lineAt(3, "let session3 = 30\nlet extra1 = 1\nlet extra2 = 2"));
  const run = r.staged();
  assert.match(drift(run.out).join("\n"), /cites as Session\.swift:20 to line 22 /, run.out);
  assert.equal(run.status, 1, run.out);
});

test("a conflict resolution in a test file that also drops a test still reports the lost test", (t) => {
  const r = repo(t);
  r.put(TESTS, testFile(["t1", "t2", "t3"], { t1: "assert.equal(1, 1);" }));
  r.commit("test: lane t1");
  r.on("dev/build", () => { r.put(TESTS, testFile(["t1", "t2", "t3"], { t1: "assert.equal(2, 2);" })); r.commit("test: dev t1"); });
  assert.notEqual(r.merge("dev/build").status, 0, "the test file conflicts");
  r.put(TESTS, testFile(["t1", "t2"], { t1: "assert.equal(1, 1);" }));
  const run = r.staged();
  assert.match(renames(run.out).join("\n"), /test 'js: t3' is in HEAD but gone from the staged change/, run.out);
  assert.equal(run.status, 1, run.out);
});

test("a lane edit staged into a clean merge, in a file neither side touched or in one only dev/build changed, is still judged", (t) => {
  const r = repo(t);
  r.edit(SWIFT + "Store.swift", (text) => text + "let laneOnly = 1\n");
  r.commit("feat: lane store");
  r.on("dev/build", () => { r.renameTest("t2", "t2 dev"); });
  assert.equal(r.merge("dev/build").status, 0);
  r.edit(SWIFT + "Untouched.swift", shiftDown(1));
  r.edit(TESTS, (text) => text.replace(/test\("t3"[\s\S]*$/, ""));
  const run = r.staged();
  assert.match(drift(run.out).join("\n"), /cites as Untouched\.swift:6 to line 7 /, run.out);
  assert.match(renames(run.out).join("\n"), /test 'js: t3' is in HEAD but gone from the staged change/, run.out);
  assert.equal(run.status, 1, run.out);
});

test("a merge of dev/build that only a remote-tracking ref holds, at its tip or below it, is judged narrowly", (t) => {
  const r = repo(t);
  let moved, tip;
  r.on("dev/build", () => {
    r.edit(SWIFT + "AppState.swift", shiftDown(2));
    moved = r.commit("refactor: dev/build moves the code");
    r.put("data/b.txt", "FORBIDDEN\n");
    tip = r.commit("feat: dev data");
  });
  r.ok("branch", "-D", "dev/build");
  r.ok("update-ref", "refs/remotes/local/dev-build", tip);
  assert.equal(r.merge(moved).status, 0);
  const below = r.staged();
  assert.deepEqual(drift(below.out), [], below.out);
  assert.match(below.out, /--staged on the staged content beyond its merge of dev\/build\)/, below.out);
  assert.equal(below.status, 0, below.out);
  r.ok("merge", "--abort");
  r.ok("update-ref", "-d", "refs/remotes/local/dev-build");
  r.ok("update-ref", "refs/remotes/origin/dev/build", tip);
  assert.equal(r.merge(tip).status, 0);
  const atTip = r.staged();
  assert.doesNotMatch(atTip.out, /DEMO: forbidden text/, atTip.out);
  assert.match(atTip.out, /--staged on the staged content beyond its merge of dev\/build\)/, atTip.out);
  assert.equal(atTip.status, 0, atTip.out);
});

test("a merge of a branch that no dev/build ref holds is judged in full, as a plain commit is", (t) => {
  const r = repo(t);
  r.ok("branch", "other", "dev/build");
  r.on("other", () => { r.edit(SWIFT + "AppState.swift", shiftDown(2)); r.commit("refactor: other moves the code"); });
  assert.equal(r.merge("other").status, 0);
  const run = r.staged();
  assert.match(drift(run.out).join("\n"), /cites as AppState\.swift:5-8 to line 7-10 /, run.out);
  assert.match(run.out, /--staged on the staged content\)/, run.out);
  assert.equal(run.status, 1, run.out);
});

test("a plain commit is judged against HEAD as before", (t) => {
  const r = repo(t);
  r.edit(SWIFT + "Store.swift", (text) => text + "let laneOnly = 1\n");
  const clean = r.staged();
  assert.equal(clean.status, 0, clean.out);
  assert.match(clean.out, /run-checks: 4 checks passed \(--staged on the staged content\)/);
  r.edit(SWIFT + "Untouched.swift", shiftDown(1));
  const moved = r.staged();
  assert.match(drift(moved.out).join("\n"), /cites as Untouched\.swift:6 to line 7 /, moved.out);
  assert.equal(moved.status, 1, moved.out);
});

test("a commit message checked during a merge of dev/build is checked over HEAD, as before", (t) => {
  const r = repo(t);
  r.on("dev/build", () => { r.edit(SWIFT + "AppState.swift", shiftDown(2)); r.commit("refactor: dev/build moves the code"); });
  assert.equal(r.merge("dev/build").status, 0);
  const message = path.join(r.dir, ".git/COMMIT_EDITMSG");
  fs.writeFileSync(message, "chore: merge dev/build\n");
  const run = spawnSync("bash", ["scripts/verify/run-checks.sh", "--commit-msg", message], { cwd: r.dir, encoding: "utf8", env });
  assert.match(run.stdout + run.stderr, /run-checks: 1 checks passed \(--commit-msg on the staged content\)/);
  assert.equal(run.status, 0, run.stdout + run.stderr);
});

test("a pass recorded during a merge of dev/build never stands for the same staged tree over HEAD", (t) => {
  const r = repo(t);
  r.on("dev/build", () => { r.put("data/b.txt", "FORBIDDEN\n"); r.commit("feat: dev data"); });
  assert.equal(r.merge("dev/build").status, 0);
  const merged = r.staged({ PARENTODO_GATE_NO_CACHE: "" });
  assert.equal(merged.status, 0, merged.out);
  fs.rmSync(path.join(r.dir, r.ok("rev-parse", "--git-path", "MERGE_HEAD")));
  const plain = r.staged({ PARENTODO_GATE_NO_CACHE: "" });
  assert.doesNotMatch(plain.out, /already passed on tree [0-9a-f]{12}: 10-data/, plain.out);
  assert.match(plain.out, /DEMO: forbidden text at data\/b\.txt:1/, plain.out);
  assert.equal(plain.status, 1, plain.out);
});

test("a lane commit that dev/build holds only through a landing's second parent is judged in full", (t) => {
  const r = repo(t);
  // The lane lands two commits; the first adds a file later removed. dev/build holds the first only through the
  // landing merge's second parent, never at a tip of its own, so its content was never judged where it landed.
  r.ok("checkout", "-q", "-b", "other-lane", "dev/build");
  r.put("data/x.txt", "FORBIDDEN\n");
  const superseded = r.commit("feat: other lane adds the file");
  r.put("data/x.txt", "clean\n");
  r.commit("fix: other lane cleans it");
  r.ok("checkout", "-q", "dev/build");
  r.ok("-c", "core.hooksPath=/dev/null", "merge", "--no-ff", "-m", "Merge other-lane", "other-lane");
  r.ok("checkout", "-q", "lane");
  // A hand merge of the superseded commit, the shape a stale local ref produces, must be judged over HEAD.
  assert.equal(r.merge(superseded).status, 0);
  const run = r.staged();
  assert.match(run.out, /DEMO: forbidden text at data\/x\.txt:1/, run.out);
  assert.match(run.out, /--staged on the staged content\)/, run.out);
  assert.equal(run.status, 1, run.out);
});

test("a file/directory conflict that drops the lane's test file is judged in full", (t) => {
  const r = repo(t);
  r.put("scripts/verify/b.test.js", 'test("lane keeps this", () => {\n  assert.ok(true);\n});\n');
  r.commit("test: lane keeps this");
  r.on("dev/build", () => { r.put("scripts/verify/b.test.js/fixture.txt", "from dev/build\n"); r.commit("feat: dev/build takes the test path as a directory"); });
  assert.notEqual(r.merge("dev/build").status, 0, "the test file and the directory conflict");
  // The resolution keeps dev/build's directory and drops the lane's file, which git moved to b.test.js~HEAD.
  fs.rmSync(path.join(r.dir, "scripts/verify/b.test.js~HEAD"));
  const run = r.staged();
  assert.match(renames(run.out).join("\n"), /test 'js: lane keeps this' is in HEAD but gone from the staged change/, run.out);
  assert.equal(run.status, 1, run.out);
});
