const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const test = require("node:test");

// DOC_LINE_DRIFT in --all for a number the push itself wrote: it is judged against the commit that wrote its doc line.
// Train 2 (2026-11-26): 8 stale cites in schedule-shift-rules.md passed, because the code moved inside merge 6e7928b3
// (and in a merge of a lane that wrote its cites on an older tree) while the doc lines stayed as written.
const SCRIPT = path.join(__dirname, "check-doc-line-cites.js");
const env = { ...process.env, GIT_CONFIG_GLOBAL: "/dev/null", GIT_CONFIG_NOSYSTEM: "1",
  GIT_AUTHOR_NAME: "t", GIT_AUTHOR_EMAIL: "t@e.test", GIT_COMMITTER_NAME: "t", GIT_COMMITTER_EMAIL: "t@e.test" };
const code = (n) => `${Array.from({ length: n }, (_, i) => `const line${i + 1} = ${i + 1};`).join("\n")}\n`;
const withHelper = (n) => `// helper 1\n// helper 2\n// helper 3\n${code(n)}`;

function repo(t) {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "doc-line-written-"));
  t.after(() => fs.rmSync(dir, { recursive: true, force: true }));
  const sh = (...args) => { const r = spawnSync("git", args, { cwd: dir, encoding: "utf8", env }); assert.equal(r.status, 0, r.stderr); return r.stdout.trim(); };
  const put = (file, text) => { fs.mkdirSync(path.dirname(path.join(dir, file)), { recursive: true }); fs.writeFileSync(path.join(dir, file), text); };
  put("scripts/verify/check-doc-line-cites.js", fs.readFileSync(SCRIPT));
  for (const lib of ["landing-base.js", "changed-paths.js"]) put(`scripts/verify/lib/${lib}`, fs.readFileSync(path.join(__dirname, "lib", lib)));
  sh("init", "-q", "-b", "main");
  const commit = (message) => { sh("add", "-A"); sh("-c", "core.hooksPath=/dev/null", "commit", "-q", "-m", message); return sh("rev-parse", "HEAD"); };
  const all = () => spawnSync("node", ["scripts/verify/check-doc-line-cites.js", "--all"], { cwd: dir, encoding: "utf8", env, stdio: ["ignore", "pipe", "pipe", "pipe"] });
  put("src/a.js", withHelper(10));
  put("docs/a.md", "x\n");
  commit("base: the helper is above line1");
  sh("update-ref", "refs/heads/dev/build", "HEAD");
  return { sh, put, commit, all };
}
const STALE = /DOC_LINE_DRIFT: this change moves the text that docs\/a\.md cites as src\/a\.js:10 to line 7 of src\/a\.js, at docs\/a\.md:1\./;

test("--all: a cite the push wrote fails when a merge in the push moves its code, the doc line untouched (train 2, 6e7928b3)", (t) => {
  for (const inResolution of [false, true]) {
    const r = repo(t);
    r.sh("checkout", "-q", "-b", "other");
    r.put(inResolution ? "notes.txt" : "src/a.js", inResolution ? "other lane\n" : code(10));
    r.commit(inResolution ? "the other lane" : "the other lane removes the helper");
    r.sh("checkout", "-q", "-b", "lane", "dev/build");
    r.put("docs/a.md", "see src/a.js:10\n");
    r.commit("the lane cites line7 where it is on its tree (line 10)");
    r.sh("-c", "core.hooksPath=/dev/null", "merge", "-q", "--no-commit", "--no-ff", "other");
    if (inResolution) r.put("src/a.js", code(10));
    r.commit(inResolution ? "merge; the resolution removes the helper" : "merge the other lane");
    assert.equal(r.sh("rev-list", "--parents", "-n", "1", "HEAD").split(" ").length, 3);
    const push = r.all();
    assert.equal(push.status, 1, `${inResolution}: ${push.stdout}${push.stderr}`);
    assert.match(push.stdout, STALE);
  }
});

test("--all: a cite the push wrote fails when a later commit of the push moves its code (not only the tip)", (t) => {
  const r = repo(t);
  r.sh("checkout", "-q", "-b", "lane");
  r.put("docs/a.md", "see src/a.js:10\n");
  r.commit("the cite is right here");
  r.put("src/a.js", code(10));
  r.commit("a later commit removes the helper (no pre-commit hook ran)");
  r.put("notes.txt", "unrelated\n");
  r.commit("an unrelated tip");
  const push = r.all();
  assert.equal(push.status, 1, push.stdout + push.stderr);
  assert.match(push.stdout, STALE);
});

test("--all: a cite the push wrote passes while its code stays, after a fix in a later commit, and on disk before a commit", (t) => {
  const r = repo(t);
  r.sh("checkout", "-q", "-b", "lane");
  r.put("docs/a.md", "see src/a.js:10\n");
  r.commit("the cite is right here");
  r.put("notes.txt", "unrelated\n");
  r.commit("an unrelated tip");
  const kept = r.all();
  assert.equal(kept.status, 0, kept.stdout + kept.stderr);
  r.put("src/a.js", code(10));
  r.put("docs/a.md", "see src/a.js:7\n");
  r.commit("the code moves and the cite follows in one commit");
  const followed = r.all();
  assert.equal(followed.status, 0, followed.stdout + followed.stderr);
  r.put("docs/a.md", "see src/a.js:7\nand src/a.js:9\n");
  const onDisk = r.all();
  assert.equal(onDisk.status, 0, onDisk.stdout + onDisk.stderr);
});
