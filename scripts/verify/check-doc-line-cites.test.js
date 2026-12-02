const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const test = require("node:test");

const SCRIPT = path.join(__dirname, "check-doc-line-cites.js");
const { parseCites, resolver } = require(SCRIPT);

const env = { ...process.env, GIT_CONFIG_GLOBAL: "/dev/null", GIT_CONFIG_NOSYSTEM: "1",
  GIT_AUTHOR_NAME: "t", GIT_AUTHOR_EMAIL: "t@e.test", GIT_COMMITTER_NAME: "t", GIT_COMMITTER_EMAIL: "t@e.test" };

// A repo with the real runner, this check and its checks.d file. code(n) is a file of n distinct lines.
// Every test that prints a DOC_LINE_DRIFT Fix also checks that Fix: in a copy of the repo with every printed Fix applied
// as printed, the same run must print no DOC_LINE_DRIFT failure on a line a Fix edited.
const FIX = /Fix: in (\S+) line (\d+), change "([^"]+)" to "([^"]+)"/g;
let fixesChecked = 0;
test.after(() => assert.ok(fixesChecked >= 8, `only ${fixesChecked} runs printed a Fix to check`));
function applyFixesIn(dir, stdout) {
  const fixes = [...stdout.matchAll(FIX)];
  for (const [, doc, line, from, to] of fixes) {
    const file = path.join(dir, doc);
    const all = fs.readFileSync(file, "utf8").split("\n");
    assert.equal(all[line - 1].split(from).length - 1, 1, `${doc}:${line} must hold "${from}" exactly once: ${all[line - 1]}`);
    all[line - 1] = all[line - 1].replace(from, to);
    fs.writeFileSync(file, all.join("\n"));
  }
  return fixes.length;
}
function fixesHold(dir, result, rerun) {
  const out = (result.stdout || "") + (result.stderr || "");
  FIX.lastIndex = 0;
  if (!FIX.test(out)) return result;
  FIX.lastIndex = 0;
  const copy = fs.mkdtempSync(path.join(os.tmpdir(), "doc-line-fix-"));
  try {
    fs.cpSync(dir, copy, { recursive: true });
    applyFixesIn(copy, out);
    const fixedAt = new Set([...out.matchAll(FIX)].map(([, doc, line]) => `${doc}:${line}`));
    FIX.lastIndex = 0;
    const again = rerun(copy);
    const after = (again.stdout || "") + (again.stderr || "");
    const left = after.split("\n").filter((line) => /^DOC_LINE_DRIFT:/.test(line) && fixedAt.has((line.match(/, at (\S+?)\. /) || [])[1]));
    assert.deepEqual(left, [], `a printed Fix, applied, still fails on its line:\n${out}\n---\n${after}`);
    fixesChecked++;
  } finally {
    fs.rmSync(copy, { recursive: true, force: true });
  }
  return result;
}

function repo(t) {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "doc-line-cites-"));
  t.after(() => fs.rmSync(dir, { recursive: true, force: true }));
  const sh = (...args) => { const r = spawnSync("git", args, { cwd: dir, encoding: "utf8", env }); assert.equal(r.status, 0, r.stderr); return r.stdout.trim(); };
  const put = (file, text) => { fs.mkdirSync(path.dirname(path.join(dir, file)), { recursive: true }); fs.writeFileSync(path.join(dir, file), text); };
  const copy = (from, to) => put(to, fs.readFileSync(from));
  copy(path.join(__dirname, "run-checks.sh"), "scripts/verify/run-checks.sh");
  copy(path.join(__dirname, "lib", "run-check.sh"), "scripts/verify/lib/run-check.sh");
  copy(SCRIPT, "scripts/verify/check-doc-line-cites.js");
  copy(path.join(__dirname, "lib", "landing-base.js"), "scripts/verify/lib/landing-base.js");
  copy(path.join(__dirname, "lib", "changed-paths.js"), "scripts/verify/lib/changed-paths.js");
  copy(path.join(__dirname, "lib", "gate-stamps.js"), "scripts/verify/lib/gate-stamps.js");
  copy(path.join(__dirname, "lib", "doc-cites-parse.js"), "scripts/verify/lib/doc-cites-parse.js");
  copy(path.join(__dirname, "lib", "doc-cites-drift.js"), "scripts/verify/lib/doc-cites-drift.js");
  copy(path.join(__dirname, "lib", "doc-cites-history.js"), "scripts/verify/lib/doc-cites-history.js");
  copy(path.join(__dirname, "lib", "doc-cites-stamps.js"), "scripts/verify/lib/doc-cites-stamps.js");
  copy(path.join(__dirname, "lib", "tree-bytes.js"), "scripts/verify/lib/tree-bytes.js");
  copy(path.join(__dirname, "checks.d", "README"), "scripts/verify/checks.d/README");
  copy(path.join(__dirname, "checks.d", "14-doc-line-cites.sh"), "scripts/verify/checks.d/14-doc-line-cites.sh");
  fs.chmodSync(path.join(dir, "scripts/verify/checks.d/14-doc-line-cites.sh"), 0o755);
  sh("init", "-q", "-b", "main");
  const commit = (message) => { sh("add", "-A"); sh("-c", "core.hooksPath=/dev/null", "commit", "-q", "-m", message); return sh("rev-parse", "HEAD"); };
  const stagedIn = (at) => { spawnSync("git", ["add", "-A"], { cwd: at, env }); return spawnSync("bash", ["scripts/verify/run-checks.sh", "--staged"], { cwd: at, encoding: "utf8", env }); };
  const staged = () => fixesHold(dir, stagedIn(dir), stagedIn);
  const allIn = (at, extra = {}) => spawnSync("node", ["scripts/verify/check-doc-line-cites.js", "--all"], { cwd: at, encoding: "utf8", env: { ...env, ...extra }, stdio: ["ignore", "pipe", "pipe", "pipe"] });
  const all = (extra = {}) => fixesHold(dir, allIn(dir, extra), (at) => allIn(at, extra));
  return { dir, sh, put, commit, staged, all };
}
const code = (n, prefix = "line") => `${Array.from({ length: n }, (_, i) => `const ${prefix}${i + 1} = ${i + 1};`).join("\n")}\n`;
const insertAt = (text, at, added) => { const all = text.split("\n"); all.splice(at - 1, 0, ...added); return all.join("\n"); };

test("a cite is a path with a letter in its extension and line items; ratios, hosts, years and absolute paths are not", () => {
  const paths = new Map([["functions/src/chain-shift.js", null], ["a/x.swift", null], ["b/x.swift", null]]);
  const cites = parseCites("docs/a.md", [
    "see `chain-shift.js:202` and functions/src/chain-shift.js:12-20,40",
    "contrast 4.5:1, x.swift:3 (two files), chain-shift.js:5, 2026년, nope.js:9",
    "host 127.0.0.1:8080, /tmp/gate.log:12, ./functions/src/chain-shift.js:7",
  ].join("\n"), resolver(paths));
  assert.deepEqual(cites.map((c) => [c.line, c.file, c.candidates, c.items.map((i) => i.raw)]), [
    [1, "functions/src/chain-shift.js", [], ["202"]],
    [1, "functions/src/chain-shift.js", [], ["12-20", "40"]],
    [2, null, ["a/x.swift", "b/x.swift"], ["3"]],
    [2, "functions/src/chain-shift.js", [], ["5"]],
    [2, null, [], ["9"]],
    [3, "functions/src/chain-shift.js", [], ["7"]],
  ]);
});

test("DOC_LINE_EOF: a cite or a range that ends past the end of its file fails; one inside passes", (t) => {
  const r = repo(t);
  r.put("src/a.js", code(10));
  r.put("docs/a.md", "ok src/a.js:10 and src/a.js:2-10\n");
  r.commit("base");
  assert.equal(r.all().status, 0, r.all().stdout);
  r.put("docs/a.md", "ok src/a.js:10 and src/a.js:8-11\n");
  const result = r.staged();
  assert.equal(result.status, 1, result.stdout + result.stderr);
  assert.match(result.stdout + result.stderr, /DOC_LINE_EOF: docs\/a\.md cites src\/a\.js:8-11, but src\/a\.js has 10 lines, at docs\/a\.md:1\. Fix: /);
});

test("DOC_LINE_EOF: a code change that shortens a cited file fails at the doc line", (t) => {
  const r = repo(t);
  r.put("src/a.js", code(10));
  r.put("docs/a.md", "see src/a.js:9\n");
  r.commit("base");
  r.put("src/a.js", code(5));
  const result = r.staged();
  assert.equal(result.status, 1);
  assert.match(result.stdout + result.stderr, /DOC_LINE_EOF: docs\/a\.md cites src\/a\.js:9, but src\/a\.js has 5 lines/);
});

test("a cite in a historical record is not read", (t) => {
  const r = repo(t);
  r.put("src/a.js", code(3));
  r.put("docs/archive/old.md", "src/a.js:99\n");
  r.put("docs/data-model-decisions.md", "src/a.js:99\n");
  r.commit("base");
  const result = r.all();
  assert.equal(result.status, 0, result.stdout);
});

test("DOC_LINE_DRIFT: a moved line fails and gives the new number", (t) => {
  const r = repo(t);
  r.put("src/a.js", code(10));
  r.put("docs/a.md", "the rule is at src/a.js:7\n");
  r.commit("base");
  r.put("src/a.js", insertAt(code(10), 3, ["// one", "// two"]));
  const result = r.staged();
  assert.equal(result.status, 1, result.stdout + result.stderr);
  assert.match(result.stdout + result.stderr, /DOC_LINE_DRIFT: this change moves the text that docs\/a\.md cites as src\/a\.js:7 to line 9 of src\/a\.js, at docs\/a\.md:1\. Fix: in docs\/a\.md line 1, change "src\/a\.js:7" to "src\/a\.js:9"\./);
});

test("DOC_LINE_DRIFT: a range moves as one block, and a list's Fix rewrites the list as written", (t) => {
  const r = repo(t);
  r.put("src/a.js", code(10));
  r.put("docs/a.md", "see src/a.js:2,6-8\n");
  r.commit("base");
  r.put("src/a.js", insertAt(code(10), 5, ["// one"]));
  const result = r.staged();
  assert.equal(result.status, 1);
  assert.match(result.stdout + result.stderr, /cites as src\/a\.js:6-8 to line 7-9 of src\/a\.js.*change "src\/a\.js:2,6-8" to "src\/a\.js:2,7-9"/);
  assert.doesNotMatch(result.stdout + result.stderr, /src\/a\.js:2 to/);
});

test("DOC_LINE_DRIFT: moving the code and fixing the cite in the same change passes", (t) => {
  const r = repo(t);
  r.put("src/a.js", code(10));
  r.put("docs/a.md", "the rule is at src/a.js:7\n");
  r.commit("base");
  r.put("src/a.js", insertAt(code(10), 3, ["// one", "// two"]));
  r.put("docs/a.md", "the rule is at src/a.js:9\n");
  const result = r.staged();
  assert.equal(result.status, 0, result.stdout + result.stderr);
});

// Train 3 B1: a vanished line was only a terminal note, so stale cites passed. It now fails, by hand.
test("DOC_LINE_DRIFT: a vanished line fails with the by-hand message", (t) => {
  const r = repo(t);
  r.put("src/a.js", code(10));
  r.put("docs/a.md", "the rule is at src/a.js:7\n");
  r.commit("base");
  r.put("src/a.js", code(10).replace("const line7 = 7;\n", ""));
  const result = r.staged();
  assert.equal(result.status, 1, result.stdout + result.stderr);
  assert.match(result.stdout + result.stderr, /DOC_LINE_DRIFT: the text that docs\/a\.md:1 cites as src\/a\.js:7 is gone from src\/a\.js in this change, at docs\/a\.md:1\. No safe automatic fix/);
});

test("DOC_LINE_DRIFT: text that is not unique in the parent fails by hand once it leaves the cited line", (t) => {
  const r = repo(t);
  r.put("src/a.js", "a\n}\nb\n}\nc\n");
  r.put("docs/a.md", "see src/a.js:2\n");
  r.commit("base");
  r.put("src/a.js", "a\nb\n}\nc\n");
  const result = r.staged();
  assert.equal(result.status, 1, result.stdout + result.stderr);
  assert.match(result.stdout + result.stderr, /cites as src\/a\.js:2 is in 2 places in the parent and is no longer at that line/);
});

test("DOC_LINE_DRIFT: --all checks the pushed commit against its parent and skips a merge", (t) => {
  const r = repo(t);
  r.put("src/a.js", code(10));
  r.put("docs/a.md", "the rule is at src/a.js:7\n");
  r.commit("base");
  r.put("src/a.js", insertAt(code(10), 1, ["// one"]));
  r.commit("move");
  assert.match(r.all().stdout, /to line 8 of src\/a\.js/);
  r.sh("checkout", "-q", "-b", "side", "HEAD~1");
  r.put("src/b.js", code(2));
  r.commit("side");
  r.sh("checkout", "-q", "main");
  r.sh("-c", "core.hooksPath=/dev/null", "merge", "-q", "--no-ff", "-m", "merge", "side");
  const merged = r.all();
  assert.doesNotMatch(merged.stdout, /DOC_LINE_DRIFT:/, "a merge is not checked for drift");
});

// Lead decision 2026-11-25: a snapshot doc declares its revision once; its cites are judged at that revision.
test("a doc pinned with cites-at is judged at its revision: past EOF there fails, past EOF only today passes", (t) => {
  const r = repo(t);
  r.put("src/a.js", code(10));
  r.put("docs/a.md", "x\n");
  const rev = r.commit("base");
  r.put("src/a.js", code(20));
  r.put("docs/research/2026-01-01-snap.md", `# snapshot\n<!-- cites-at: ${rev.slice(0, 8)} -->\nsee src/a.js:15\n`);
  const refused = r.staged();
  assert.equal(refused.status, 1, refused.stdout + refused.stderr);
  assert.match(refused.stdout + refused.stderr, new RegExp(`DOC_LINE_EOF: docs/research/2026-01-01-snap\\.md cites src/a\\.js:15, but src/a\\.js has 10 lines at ${rev.slice(0, 8)} \\(the doc's cites-at\\), at docs/research/2026-01-01-snap\\.md:3\\.`));
  r.put("src/a.js", code(5));
  r.put("docs/research/2026-01-01-snap.md", `# snapshot\n<!-- cites-at: ${rev.slice(0, 8)} -->\nsee src/a.js:9\n`);
  const passed = r.staged();
  assert.equal(passed.status, 0, passed.stdout + passed.stderr);
});

test("a pinned doc is not checked for drift, and a pin that is not a commit fails", (t) => {
  const r = repo(t);
  r.put("src/a.js", code(10));
  const rev = r.commit("base");
  r.put("docs/research/2026-01-01-snap.md", `<!-- cites-at: ${rev} -->\nsee src/a.js:7\n`);
  r.commit("snapshot");
  r.put("src/a.js", insertAt(code(10), 1, ["// one"]));
  const moved = r.staged();
  assert.equal(moved.status, 0, moved.stdout + moved.stderr);
  r.put("docs/research/2026-01-01-snap.md", "<!-- cites-at: 0123abcd -->\nsee src/a.js:7\n");
  const bad = r.staged();
  assert.equal(bad.status, 1);
  assert.match(bad.stdout + bad.stderr, /DOC_LINE_PIN: docs\/research\/2026-01-01-snap\.md pins its cites to 0123abcd, which is not a commit in this clone, at docs\/research\/2026-01-01-snap\.md:1\. Fix: /);
});

// Review r2 of doc-line-cite-checks (review-doc-cites.md): each silent green below is now red.
test("DOC_LINE_PATH: deleting or renaming a cited file fails, for a full path and a bare name", (t) => {
  const r = repo(t);
  r.put("src/a.js", code(10));
  r.put("docs/a.md", "see src/a.js:3\n");
  r.put("docs/b.md", "see a.js:4\n");
  r.commit("base");
  r.sh("rm", "-q", "src/a.js");
  const deleted = r.staged();
  assert.equal(deleted.status, 1, deleted.stdout + deleted.stderr);
  assert.match(deleted.stderr, /DOC_LINE_PATH: docs\/a\.md cites src\/a\.js:3, but this change deletes or renames src\/a\.js, at docs\/a\.md:1\. Fix: /);
  assert.match(deleted.stderr, /DOC_LINE_PATH: docs\/b\.md cites a\.js:4, but this change deletes or renames src\/a\.js, at docs\/b\.md:1\./);
  r.sh("reset", "-q", "--hard");
  r.sh("mv", "src/a.js", "src/b.js");
  const renamed = r.staged();
  assert.equal(renamed.status, 1, renamed.stdout + renamed.stderr);
  assert.match(renamed.stderr, /DOC_LINE_PATH: docs\/a\.md cites src\/a\.js:3, but this change deletes or renames src\/a\.js/);
});

test("DOC_LINE_PATH: a path no tracked file has ever had fails; a ratio, a host and an absolute path are not cites", (t) => {
  const r = repo(t);
  r.put("src/a.js", code(10));
  r.put("docs/a.md", "contrast 4.5:1 on 127.0.0.1:8080, log /tmp/x.log:9\n");
  r.commit("base");
  assert.equal(r.all().status, 0);
  r.put("docs/a.md", "see src/nope.js:3\n");
  const result = r.staged();
  assert.equal(result.status, 1, result.stdout + result.stderr);
  assert.match(result.stderr, /DOC_LINE_PATH: docs\/a\.md cites src\/nope\.js:3, but no tracked file is src\/nope\.js, at docs\/a\.md:1\. Fix: /);
});

test("DOC_LINE_AMBIGUOUS: a new file with the same name turns a suffix cite red and the Fix lists both paths", (t) => {
  const r = repo(t);
  r.put("src/a.js", code(10));
  r.put("docs/a.md", "see a.js:7\n");
  r.commit("base");
  r.put("other/a.js", code(3));
  const result = r.staged();
  assert.equal(result.status, 1, result.stdout + result.stderr);
  assert.match(result.stderr, /DOC_LINE_AMBIGUOUS: docs\/a\.md cites a\.js:7, but 2 tracked files end with that name \(other\/a\.js, src\/a\.js\), at docs\/a\.md:1\. Fix: write the full path/);
});

test("DOC_LINE_PIN: cites-at only in a dated research or figma baseline doc, at an ancestor of HEAD, with its files there", (t) => {
  const r = repo(t);
  r.put("src/a.js", code(10));
  const rev = r.commit("base");
  r.sh("checkout", "-q", "-b", "side");
  r.put("src/a.js", code(40));
  const side = r.commit("side");
  r.sh("checkout", "-q", "main");
  r.put("src/a.js", code(5));
  r.put("docs/plans/current.md", `<!-- cites-at: ${rev} -->\nsee src/a.js:9\n`);
  const current = r.staged();
  assert.equal(current.status, 1, current.stdout + current.stderr);
  assert.match(current.stderr, /DOC_LINE_PIN: docs\/plans\/current\.md pins its cites to [0-9a-f]{40}, but only a dated snapshot doc may .*, at docs\/plans\/current\.md:1\. Fix: /);
  assert.match(current.stderr, /DOC_LINE_EOF: docs\/plans\/current\.md cites src\/a\.js:9, but src\/a\.js has 5 lines, at/);
  r.sh("rm", "-q", "--cached", "docs/plans/current.md");
  fs.rmSync(path.join(r.dir, "docs/plans/current.md"));
  r.put("docs/research/2026-01-01-snap.md", `<!-- cites-at: ${side} -->\nsee src/a.js:30\n`);
  const sideways = r.staged();
  assert.equal(sideways.status, 1, sideways.stdout + sideways.stderr);
  assert.match(sideways.stderr, /DOC_LINE_PIN: docs\/research\/2026-01-01-snap\.md pins its cites to [0-9a-f]{40}, which is not an ancestor of HEAD/);
  r.put("docs/research/2026-01-01-snap.md", `<!-- cites-at: ${rev} -->\nsee src/c.js:3\n`);
  r.put("src/c.js", code(5));
  const absent = r.staged();
  assert.equal(absent.status, 1, absent.stdout + absent.stderr);
  assert.match(absent.stderr, new RegExp(`DOC_LINE_PATH: docs/research/2026-01-01-snap\\.md cites src/c\\.js:3, but no tracked file is src/c\\.js at ${rev.slice(0, 8)} \\(the doc's cites-at\\)`));
});

test("DOC_LINE_POLICY: adding or changing a cites-at marker prints a note in the hook, the push and the gate", (t) => {
  const r = repo(t);
  r.put("src/a.js", code(10));
  const rev = r.commit("base");
  r.put("docs/research/2026-01-01-snap.md", `<!-- cites-at: ${rev} -->\nsee src/a.js:3\n`);
  const hook = r.staged();
  assert.equal(hook.status, 0, hook.stdout + hook.stderr);
  assert.match(hook.stderr, /DOC_LINE_POLICY: docs\/research\/2026-01-01-snap\.md adds cites-at [0-9a-f]{40}, so its cites are judged at that commit and DOC_LINE_DRIFT no longer reads it, at docs\/research\/2026-01-01-snap\.md:1\. Review: /);
  r.commit("pin");
  const push = r.all({ PARENTODO_PUSH_BASE: rev });
  assert.equal(push.status, 0, push.stdout + push.stderr);
  assert.match(push.stderr + (push.output[3] || ""), /DOC_LINE_POLICY: docs\/research\/2026-01-01-snap\.md adds cites-at/);
  assert.doesNotMatch(r.all({ PARENTODO_PUSH_BASE: r.sh("rev-parse", "HEAD") }).stderr, /DOC_LINE_POLICY/);
  const gate = spawnSync("node", ["scripts/verify/check-doc-line-cites.js", "--policy", rev], { cwd: r.dir, encoding: "utf8", env });
  assert.equal(gate.status, 0, gate.stderr);
  assert.match(gate.stdout, /^DOC_LINE_POLICY: docs\/research\/2026-01-01-snap\.md adds cites-at /m);
});

test("DOC_LINE_DRIFT: editing a cite's doc line without changing its number still checks the move", (t) => {
  const r = repo(t);
  r.put("src/a.js", code(10));
  r.put("docs/a.md", "teh value is at src/a.js:7\n");
  r.commit("base");
  r.put("src/a.js", insertAt(code(10), 1, ["// one"]));
  r.put("docs/a.md", "the value is at src/a.js:7\n");
  const result = r.staged();
  assert.equal(result.status, 1, result.stdout + result.stderr);
  assert.match(result.stderr, /DOC_LINE_DRIFT: this change moves the text that docs\/a\.md cites as src\/a\.js:7 to line 8 of src\/a\.js/);
});

test("the blobs of a pinned doc are read with one git cat-file process", (t) => {
  const r = repo(t);
  for (let i = 1; i <= 12; i += 1) r.put(`src/f${i}.js`, code(10));
  const rev = r.commit("base");
  r.put("docs/research/2026-01-01-snap.md", `<!-- cites-at: ${rev} -->\n${Array.from({ length: 12 }, (_, i) => `src/f${i + 1}.js:3`).join("\n")}\n`);
  r.commit("pin");
  const trace = path.join(r.dir, "..", `${path.basename(r.dir)}-trace.txt`);
  t.after(() => fs.rmSync(trace, { force: true }));
  const result = r.all({ GIT_TRACE: trace, PARENTODO_PUSH_BASE: rev });
  assert.equal(result.status, 0, result.stdout + result.stderr);
  const batches = fs.readFileSync(trace, "utf8").split("\n").filter((line) => /trace: built-in: git cat-file '?--batch'?$/.test(line));
  assert.equal(batches.length, 1, batches.join("\n"));
});

// Review r3 of doc-line-cite-checks: the last two cheap silent greens.
for (const spelled of ["src/a.js:07", "src/a.js:7-7"]) {
  test(`DOC_LINE_DRIFT: respelling the number as ${spelled.slice(9)} does not turn the drift check off`, (t) => {
    const r = repo(t);
    r.put("src/a.js", code(10));
    r.put("docs/a.md", "see src/a.js:7\n");
    r.commit("base");
    r.put("src/a.js", insertAt(code(10), 1, ["// one"]));
    r.put("docs/a.md", `see ${spelled}\n`);
    const result = r.staged();
    assert.equal(result.status, 1, result.stdout + result.stderr);
    assert.match(result.stderr, /DOC_LINE_DRIFT: this change moves the text that docs\/a\.md cites as src\/a\.js:0?7(-7)? to line 8 of src\/a\.js/);
  });
}

test("DOC_LINE_DRIFT in --all covers every commit since the landing base, not only the tip", (t) => {
  const r = repo(t);
  r.put("src/a.js", code(10));
  r.put("docs/a.md", "see src/a.js:7\n");
  r.commit("base");
  r.sh("update-ref", "refs/heads/dev/build", "HEAD");
  r.sh("checkout", "-q", "-b", "lane");
  r.put("src/a.js", insertAt(code(10), 1, ["// one"]));
  r.commit("moves the cited line (no pre-commit hook ran)");
  r.put("notes.txt", "unrelated\n");
  r.commit("an unrelated tip");
  const push = r.all();
  assert.equal(push.status, 1, push.stdout + push.stderr);
  assert.match(push.stdout, /DOC_LINE_DRIFT: this change moves the text that docs\/a\.md cites as src\/a\.js:7 to line 8 of src\/a\.js/);
  r.put("docs/a.md", "see src/a.js:8\n");
  r.commit("a later commit fixes the cite");
  const fixed = r.all();
  assert.equal(fixed.status, 0, fixed.stdout + fixed.stderr);
});

// Review r4: --all had dropped the HEAD^ compare, so a cite an earlier commit of the push writes, and a later commit
// of the same push moves, passed (the landing base has no such cite, so the number counts as the author's own).
test("DOC_LINE_DRIFT in --all still compares with HEAD^: a cite written earlier in the push and moved at the tip fails", (t) => {
  const r = repo(t);
  r.put("src/a.js", code(10));
  r.put("docs/a.md", "x\n");
  r.commit("base");
  r.sh("update-ref", "refs/heads/dev/build", "HEAD");
  r.sh("checkout", "-q", "-b", "lane");
  r.put("docs/a.md", "see src/a.js:7\n");
  r.commit("a cite is written");
  r.put("src/a.js", insertAt(code(10), 1, ["// one"]));
  r.commit("the tip moves the cited line (no pre-commit hook ran)");
  const push = r.all();
  assert.equal(push.status, 1, push.stdout + push.stderr);
  assert.match(push.stdout, /DOC_LINE_DRIFT: this change moves the text that docs\/a\.md cites as src\/a\.js:7 to line 8 of src\/a\.js/);
});

// Review r5: HEAD^ judged cites the landing base already judges, so a cite moved twice in one push got two Fix lines
// (one wrong), and a revert at the tip got a false red.
function landedCite(t) {
  const r = repo(t);
  r.put("src/a.js", code(10));
  r.put("docs/a.md", "see src/a.js:7\n");
  r.commit("base");
  r.sh("update-ref", "refs/heads/dev/build", "HEAD");
  r.sh("checkout", "-q", "-b", "lane");
  r.put("src/a.js", insertAt(code(10), 1, ["// one"]));
  r.commit("moves the cited line (no pre-commit hook ran)");
  return r;
}

test("DOC_LINE_DRIFT in --all: a cite the push moves twice gets one Fix, the right one", (t) => {
  const r = landedCite(t);
  r.put("src/a.js", insertAt(code(10), 1, ["// one", "// two"]));
  r.commit("the tip moves it again");
  const push = r.all();
  assert.equal(push.status, 1, push.stdout + push.stderr);
  const lines = push.stdout.split("\n").filter((line) => line.startsWith("DOC_LINE_DRIFT:"));
  assert.equal(lines.length, 1, push.stdout);
  assert.match(lines[0], /change "src\/a\.js:7" to "src\/a\.js:9"/);
});

test("DOC_LINE_DRIFT in --all: a tip that reverts the move passes", (t) => {
  const r = landedCite(t);
  r.put("src/a.js", code(10));
  r.commit("the tip reverts it");
  const push = r.all();
  assert.equal(push.status, 0, push.stdout + push.stderr);
});

// Train 2026-11-26: --all diffed each base against the HEAD commit while it read the docs from disk, so a correct cite
// fix not committed yet was judged as the old cite and reported as drifting again.
test("DOC_LINE_DRIFT in --all: a correct cite fix on disk, not committed yet, passes", (t) => {
  const r = landedCite(t);
  const stale = r.all();
  assert.equal(stale.status, 1, stale.stdout + stale.stderr);
  assert.match(stale.stdout, /change "src\/a\.js:7" to "src\/a\.js:8"/);
  r.put("docs/a.md", "see src/a.js:8\n");
  const fixed = r.all();
  assert.equal(fixed.status, 0, fixed.stdout + fixed.stderr);
});

// Train 2026-11-26: a fix moved one cite to the number another line of the same doc used before. The check judges that
// number as the old cite (11bf9e24 judging, a known limit), so it stays red, but it must not print a Fix for it: the
// line is edited, so the by-hand message replaces the Fix. The stale line next to it still gets its right Fix.
test("DOC_LINE_DRIFT: a fix to a number another line used stays red with the by-hand message, never a wrong Fix", (t) => {
  const r = repo(t);
  r.put("src/a.js", code(10));
  r.put("docs/a.md", "first src/a.js:6\nsecond src/a.js:7\n");
  r.commit("base");
  r.sh("update-ref", "refs/heads/dev/build", "HEAD");
  r.sh("checkout", "-q", "-b", "lane");
  r.put("src/a.js", insertAt(code(10), 1, ["// one"]));
  r.put("docs/a.md", "first src/a.js:7\nsecond src/a.js:8\n");
  r.commit("moves both cited lines and fixes both cites");
  const push = r.all();
  assert.equal(push.status, 1, push.stdout + push.stderr);
  assert.match(push.stdout, /at docs\/a\.md:1\. No safe automatic fix: check this cite by hand/);
  assert.doesNotMatch(push.stdout, /Fix: in/);
  r.put("docs/a.md", "first src/a.js:7\nsecond src/a.js:7\n");
  const half = r.all();
  assert.equal(half.status, 1, half.stdout + half.stderr);
  assert.match(half.stdout, /docs\/a\.md line 2, change "src\/a\.js:7" to "src\/a\.js:8"/);
  assert.doesNotMatch(half.stdout, /line 1, change/);
});

// A check that prints a Fix is tested on the Fix being right: apply every printed Fix, and the check passes.
test("DOC_LINE_DRIFT: every printed Fix, applied, leaves its line clean; a Fix that would collide is by hand", (t) => {
  const r = repo(t);
  r.put("src/a.js", code(12));
  r.put("docs/a.md", "first src/a.js:6\nsecond src/a.js:7\nrange src/a.js:3-4\nlist src/a.js:2, 9\nnext src/a.js:10,11 and src/a.js:12\n");
  r.put("docs/b.md", "other src/a.js:7\n");
  r.commit("base");
  r.sh("update-ref", "refs/heads/dev/build", "HEAD");
  r.sh("checkout", "-q", "-b", "lane");
  r.put("src/a.js", insertAt(code(12), 1, ["// one"]));
  r.commit("moves every cited line (no pre-commit hook ran)");
  const stale = r.all();
  assert.equal(stale.status, 1, stale.stdout + stale.stderr);
  const byHand = (out) => [...out.matchAll(/at (\S+?)\. No safe automatic fix/g)].map((m) => m[1]).sort();
  // a.md:1 (6 to 7) and a.md:4 (9 to 10) would land on numbers the parent doc used (7, 10); a.md:5 too (11, 12).
  assert.deepEqual(byHand(stale.stdout), ["docs/a.md:1", "docs/a.md:4", "docs/a.md:5"], stale.stdout);
  assert.equal(applyFixesIn(r.dir, stale.stdout), 3, stale.stdout);
  for (const result of [r.all(), (r.commit("applies the printed Fix lines"), r.all())]) {
    assert.equal(result.status, 1, result.stdout + result.stderr);
    assert.deepEqual(result.stdout.split("\n").filter((line) => line.startsWith("DOC_LINE_DRIFT:")).map((line) => line.match(/at (\S+?)\. /)[1]).sort(), ["docs/a.md:1", "docs/a.md:4", "docs/a.md:5"], result.stdout);
  }
});

// Reviews r8 and r9: the judging is 11bf9e24's. A Fix is printed only for an unedited doc line whose fix, judged again,
// is clean; else the by-hand message, and the result is red either way.
function lane(t, doc, size = 12) {
  const r = repo(t);
  r.put("src/a.js", code(size));
  r.put("docs/a.md", doc);
  r.commit("base");
  r.sh("update-ref", "refs/heads/dev/build", "HEAD");
  r.sh("checkout", "-q", "-b", "lane");
  r.put("src/a.js", insertAt(code(size), 1, ["// one"]));
  return r;
}
const BY_HAND = /No safe automatic fix: check this cite by hand/;

test("DOC_LINE_DRIFT: adjacent items renumbered right stay red with the by-hand message (a known limit), never a wrong Fix", (t) => {
  for (const [was, now] of [["see src/a.js:6,7\n", "see src/a.js:7,8\n"], ["see src/a.js:6 and src/a.js:7\n", "see src/a.js:7 and src/a.js:8\n"]]) {
    const r = lane(t, was);
    r.put("docs/a.md", now);
    const result = r.staged();
    const out = result.stdout + result.stderr;
    assert.equal(result.status, 1, out);
    assert.match(out, BY_HAND);
    assert.doesNotMatch(out, /Fix: in/);
  }
});

test("DOC_LINE_DRIFT: a doc line moved and reworded with a stale cite stays red (r8 P2)", (t) => {
  const r = lane(t, "A src/a.js:6\nB\nC\n");
  r.put("docs/a.md", "B\nC\nA reworded src/a.js:6\n");
  const result = r.staged();
  assert.equal(result.status, 1, result.stdout + result.stderr);
  assert.match(result.stdout + result.stderr, /src\/a\.js:6 to line 7 of src\/a\.js, at docs\/a\.md:3\. No safe automatic fix/);
});

test("DOC_LINE_DRIFT: two reworded doc lines that swap, both stale, both stay red (r8 P3)", (t) => {
  const r = lane(t, "x src/a.js:6\ny src/a.js:9\n");
  r.put("docs/a.md", "y2 src/a.js:9\nx2 src/a.js:6\n");
  const result = r.staged();
  const out = result.stdout + result.stderr;
  assert.equal(result.status, 1, out);
  assert.match(out, /src\/a\.js:9 to line 10 of src\/a\.js, at docs\/a\.md:1\./);
  assert.match(out, /src\/a\.js:6 to line 7 of src\/a\.js, at docs\/a\.md:2\./);
});

test("DOC_LINE_DRIFT: a stale number kept on a reworded line stays red when a neighbour cite pointed at its text (r9 Q1, Q2b, Q3)", (t) => {
  for (const [was, now, at] of [
    ["first src/a.js:6\nsecond src/a.js:7\n", "second reworded src/a.js:7\n", "docs/a.md:1"],
    ["- rule A src/a.js:6\n- rule B src/a.js:7\n", "- rule A src/a.js:7\n- rule B reworded src/a.js:7\n", "docs/a.md:2"],
    ["see src/a.js:5,6\nother src/a.js:7\n", "see src/a.js:6,7\nother reworded src/a.js:7\n", "docs/a.md:2"],
  ]) {
    const r = lane(t, was);
    r.put("docs/a.md", now);
    const result = r.staged();
    const out = result.stdout + result.stderr;
    assert.equal(result.status, 1, out);
    assert.match(out, new RegExp(`src/a\\.js:7 to line 8 of src/a\\.js, at ${at.replace(/[./]/g, "\\$&")}\\.`), out);
  }
});

test("DOC_LINE_DRIFT: a stale list on an unchanged line gets one Fix for the whole line when it is safe", (t) => {
  const r = lane(t, "see src/a.js:3 and src/a.js:9\n");
  const result = r.staged();
  assert.equal(result.status, 1, result.stdout + result.stderr);
  assert.match(result.stdout + result.stderr, /change "src\/a\.js:3 and src\/a\.js:9" to "src\/a\.js:4 and src\/a\.js:10"/);
});

test("DOC_LINE_DRIFT: when renumbering would leave the line wrong, the check prints no Fix and stays red", (t) => {
  const r = lane(t, "see src/a.js:6,7\n");
  const result = r.staged();
  const out = result.stdout + result.stderr;
  assert.equal(result.status, 1, out);
  assert.match(out, BY_HAND);
  assert.doesNotMatch(out, /Fix: in/);
});

// Review r10: a Fix quoted text that also starts a longer number on the line ("src/a.js:7" inside "src/a.js:70"), so
// applying it as printed edited the wrong cite.
test("DOC_LINE_DRIFT: a Fix whose quoted text is not unique on the line is by hand (src/a.js:70 and src/a.js:7)", (t) => {
  const r = lane(t, "see src/a.js:70 and src/a.js:7\n", 80);
  const moved = code(80).split("\n");
  moved.splice(1, 0, "// one");
  moved.splice(50, 1);
  r.put("src/a.js", moved.join("\n"));
  const result = r.staged();
  const out = result.stdout + result.stderr;
  assert.equal(result.status, 1, out);
  assert.match(out, /src\/a\.js:7 to line 8 of src\/a\.js, at docs\/a\.md:1\. No safe automatic fix/);
  assert.doesNotMatch(out, /Fix: in/);
});
