const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const test = require("node:test");

// The base DOC_LINE_DRIFT --all judges from (lib/landing-base.js). 2026-11-27: a lane push whose head was the local
// dev/build tip was judged from a stale origin/dev/build, so drift that had already landed was judged again. Pre-push
// sets PARENTODO_PUSH_REF to the lane ref and PARENTODO_PUSH_BASE to "".
const SCRIPT = path.join(__dirname, "check-doc-line-cites.js");
const env = { ...process.env, GIT_CONFIG_GLOBAL: "/dev/null", GIT_CONFIG_NOSYSTEM: "1",
  GIT_AUTHOR_NAME: "t", GIT_AUTHOR_EMAIL: "t@e.test", GIT_COMMITTER_NAME: "t", GIT_COMMITTER_EMAIL: "t@e.test" };
const LANE_PUSH = { PARENTODO_PUSH_REF: "refs/heads/integ/train", PARENTODO_PUSH_BASE: "" };
const code = (n) => `${Array.from({ length: n }, (_, i) => `const line${i + 1} = ${i + 1};`).join("\n")}\n`;

function movedCite(t) {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "doc-line-landing-"));
  t.after(() => fs.rmSync(dir, { recursive: true, force: true }));
  const sh = (...args) => { const r = spawnSync("git", args, { cwd: dir, encoding: "utf8", env }); assert.equal(r.status, 0, r.stderr); return r.stdout.trim(); };
  const put = (file, text) => { fs.mkdirSync(path.dirname(path.join(dir, file)), { recursive: true }); fs.writeFileSync(path.join(dir, file), text); };
  const commit = (message) => { sh("add", "-A"); sh("-c", "core.hooksPath=/dev/null", "commit", "-q", "-m", message); return sh("rev-parse", "HEAD"); };
  put("scripts/verify/check-doc-line-cites.js", fs.readFileSync(SCRIPT));
  for (const lib of ["landing-base.js", "changed-paths.js", "gate-stamps.js", "doc-cites-parse.js", "doc-cites-drift.js", "doc-cites-history.js", "doc-cites-stamps.js"]) put(`scripts/verify/lib/${lib}`, fs.readFileSync(path.join(__dirname, "lib", lib)));
  put("scripts/verify/diff-risk.js", fs.readFileSync(path.join(__dirname, "diff-risk.js")));
  sh("init", "-q", "-b", "main");
  put("src/a.js", code(10));
  put("docs/a.md", "see src/a.js:7\n");
  const stale = commit("base");
  sh("update-ref", "refs/remotes/origin/dev/build", stale);
  put("src/a.js", `// one\n${code(10)}`);
  commit("moves the cited line (no pre-commit hook ran)");
  put("notes.txt", "unrelated\n");
  commit("an unrelated tip");
  const all = (extra) => spawnSync("node", ["scripts/verify/check-doc-line-cites.js", "--all"], { cwd: dir, encoding: "utf8", env: { ...env, ...extra }, stdio: ["ignore", "pipe", "pipe", "pipe"] });
  return { sh, stale, all };
}

test("--all on a lane push whose head is the local dev/build tip judges no landed move", (t) => {
  const r = movedCite(t);
  r.sh("update-ref", "refs/heads/dev/build", "HEAD");
  const push = r.all(LANE_PUSH);
  assert.equal(push.status, 0, push.stdout + push.stderr);
});

test("--all on a lane push of a head that has not landed judges its moves", (t) => {
  const r = movedCite(t);
  r.sh("update-ref", "refs/heads/dev/build", r.stale);
  const push = r.all(LANE_PUSH);
  assert.equal(push.status, 1, push.stdout + push.stderr);
  assert.match(push.stdout, /DOC_LINE_DRIFT: this change moves the text that docs\/a\.md cites as src\/a\.js:7 to line 8 of src\/a\.js/);
});
