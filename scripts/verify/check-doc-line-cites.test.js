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
function repo(t) {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "doc-line-cites-"));
  t.after(() => fs.rmSync(dir, { recursive: true, force: true }));
  const sh = (...args) => { const r = spawnSync("git", args, { cwd: dir, encoding: "utf8", env }); assert.equal(r.status, 0, r.stderr); return r.stdout.trim(); };
  const put = (file, text) => { fs.mkdirSync(path.dirname(path.join(dir, file)), { recursive: true }); fs.writeFileSync(path.join(dir, file), text); };
  const copy = (from, to) => put(to, fs.readFileSync(from));
  copy(path.join(__dirname, "run-checks.sh"), "scripts/verify/run-checks.sh");
  copy(SCRIPT, "scripts/verify/check-doc-line-cites.js");
  copy(path.join(__dirname, "checks.d", "README"), "scripts/verify/checks.d/README");
  copy(path.join(__dirname, "checks.d", "14-doc-line-cites.sh"), "scripts/verify/checks.d/14-doc-line-cites.sh");
  fs.chmodSync(path.join(dir, "scripts/verify/checks.d/14-doc-line-cites.sh"), 0o755);
  sh("init", "-q", "-b", "main");
  const commit = (message) => { sh("add", "-A"); sh("-c", "core.hooksPath=/dev/null", "commit", "-q", "-m", message); return sh("rev-parse", "HEAD"); };
  const staged = () => { sh("add", "-A"); return spawnSync("bash", ["scripts/verify/run-checks.sh", "--staged"], { cwd: dir, encoding: "utf8", env }); };
  const all = () => spawnSync("node", ["scripts/verify/check-doc-line-cites.js", "--all"], { cwd: dir, encoding: "utf8", env });
  return { dir, sh, put, commit, staged, all };
}
const code = (n, prefix = "line") => `${Array.from({ length: n }, (_, i) => `const ${prefix}${i + 1} = ${i + 1};`).join("\n")}\n`;
const insertAt = (text, at, added) => { const all = text.split("\n"); all.splice(at - 1, 0, ...added); return all.join("\n"); };

test("a cite is a tracked path or path suffix with line items; ratios, years and unknown names are not", () => {
  const paths = new Map([["functions/src/chain-shift.js", null], ["a/x.swift", null], ["b/x.swift", null]]);
  const cites = parseCites("docs/a.md", [
    "see `chain-shift.js:202` and functions/src/chain-shift.js:12-20,40",
    "contrast 4.5:1, x.swift:3 (two files), chain-shift.js:5, 2026년, nope.js:9",
  ].join("\n"), resolver(paths));
  assert.deepEqual(cites.map((c) => [c.line, c.file, c.items.map((i) => i.raw)]), [
    [1, "functions/src/chain-shift.js", ["202"]],
    [1, "functions/src/chain-shift.js", ["12-20", "40"]],
    [2, "functions/src/chain-shift.js", ["5"]],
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

test("DOC_LINE_DRIFT: a range moves as one block, and a list names the item", (t) => {
  const r = repo(t);
  r.put("src/a.js", code(10));
  r.put("docs/a.md", "see src/a.js:2,6-8\n");
  r.commit("base");
  r.put("src/a.js", insertAt(code(10), 5, ["// one"]));
  const result = r.staged();
  assert.equal(result.status, 1);
  assert.match(result.stdout + result.stderr, /cites as src\/a\.js:6-8 to line 7-9 of src\/a\.js.*change "src\/a\.js:6-8" to "src\/a\.js:7-9" \(the item "6-8" of that list\)/);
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

test("DOC_LINE_DRIFT: a vanished line passes and is reported on the terminal", (t) => {
  const r = repo(t);
  r.put("src/a.js", code(10));
  r.put("docs/a.md", "the rule is at src/a.js:7\n");
  r.commit("base");
  r.put("src/a.js", code(10).replace("const line7 = 7;", "const renamed7 = 7;"));
  const result = r.staged();
  assert.equal(result.status, 0, result.stdout + result.stderr);
  assert.match(result.stderr, /DOC_LINE_DRIFT note: the text that docs\/a\.md:1 cites as src\/a\.js:7 is gone from src\/a\.js in this change/);
});

test("DOC_LINE_DRIFT: text that is not unique in the parent is not judged", (t) => {
  const r = repo(t);
  r.put("src/a.js", "a\n}\nb\n}\nc\n");
  r.put("docs/a.md", "see src/a.js:2\n");
  r.commit("base");
  r.put("src/a.js", "a\nb\n}\nc\n");
  const result = r.staged();
  assert.equal(result.status, 0, result.stdout + result.stderr);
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

test("the baseline lets a listed doc keep its counted cites past EOF, and only that many", (t) => {
  const r = repo(t);
  r.put("src/a.js", code(5));
  r.put("docs/old.md", "src/a.js:8 and src/a.js:9\n");
  r.put("scripts/verify/doc-line-cites-baseline.json", JSON.stringify({ docs: { "docs/old.md": { count: 2, reason: "dated snapshot" } } }));
  r.commit("base");
  assert.equal(r.all().status, 0, r.all().stdout);
  r.put("docs/old.md", "src/a.js:8 and src/a.js:9 and src/a.js:10\n");
  const grown = r.staged();
  assert.equal(grown.status, 1);
  assert.match(grown.stdout + grown.stderr, /docs\/old\.md has 3 cites past the end of their file, but scripts\/verify\/doc-line-cites-baseline\.json allows 2/);
  r.put("docs/old.md", "src/a.js:8 and src/a.js:5\n");
  const shrunk = r.staged();
  assert.equal(shrunk.status, 1);
  assert.match(shrunk.stdout + shrunk.stderr, /has 1 cites past the end of their file but .* says 2.*--update/);
  const updated = spawnSync("node", ["scripts/verify/check-doc-line-cites.js", "--update"], { cwd: r.dir, encoding: "utf8", env });
  assert.equal(updated.status, 0, updated.stderr);
  assert.equal(r.staged().status, 0);
});
