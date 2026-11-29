"use strict";
// Shared fixtures of the check-doc-line-cites-{written,renames,landed,moves}.test.js files: a temp repo with the
// check and its lib modules, the cited code before and after a move, and the docs the cases write.
const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { spawnSync } = require("node:child_process");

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
  for (const lib of ["landing-base.js", "changed-paths.js", "gate-stamps.js", "doc-cites-parse.js", "doc-cites-drift.js", "doc-cites-history.js", "doc-cites-stamps.js"]) put(`scripts/verify/lib/${lib}`, fs.readFileSync(path.join(__dirname, "lib", lib)));
  put("scripts/verify/diff-risk.js", fs.readFileSync(path.join(__dirname, "diff-risk.js")));
  sh("init", "-q", "-b", "main");
  const commit = (message) => { sh("add", "-A"); sh("-c", "core.hooksPath=/dev/null", "commit", "-q", "-m", message); return sh("rev-parse", "HEAD"); };
  const all = () => spawnSync("node", ["scripts/verify/check-doc-line-cites.js", "--all"], { cwd: dir, encoding: "utf8", env, stdio: ["ignore", "pipe", "pipe", "pipe"] });
  put("src/a.js", withHelper(10));
  put("docs/a.md", "x\n");
  commit("base: the helper is above line1");
  sh("update-ref", "refs/heads/dev/build", "HEAD");
  return { dir, sh, put, commit, all };
}
const STALE = /DOC_LINE_DRIFT: this change moves the text that docs\/a\.md cites as src\/a\.js:10 to line 7 of src\/a\.js, at docs\/a\.md:1\./;
const staleAt = (line, cited = "src/a.js", file = "src/a.js") => new RegExp(`DOC_LINE_DRIFT: this change moves the text that docs/a\\.md cites as ${cited.replace(/[./]/g, "\\$&")}:10 to line 7 of ${file.replace(/[./]/g, "\\$&")}, at docs/a\\.md:${line}\\.`);
const filler = Array.from({ length: 20 }, (_, i) => `filler paragraph ${i + 1}`).join("\n");
function landed(t, source, doc) {
  const r = repo(t);
  r.put("src/b.js", source);
  r.put("docs/a.md", doc);
  r.commit("a right cite lands");
  r.sh("update-ref", "refs/heads/dev/build", "HEAD");
  r.sh("checkout", "-q", "-b", "lane");
  return r;
}
const fn = (name, body) => [`function ${name}() {`, ...body, "}"];
const B = ["// head", ...fn("quota", ["  const a = 1;", "  return a;"]), ...fn("other", ["  return 2;"])].join("\n") + "\n";
const runIn = (r, ...args) => spawnSync("node", ["scripts/verify/check-doc-line-cites.js", ...args], { cwd: r.dir, encoding: "utf8", env, stdio: ["ignore", "pipe", "pipe", "pipe"] });
// Every mode on one staged change: --staged, then the commit, then --all and --commit HEAD. Each must fail.
function failsInEveryMode(r, stale, label) {
  const staged = runIn(r, "--staged");
  assert.equal(staged.status, 1, `${label} staged: ${staged.stdout}${staged.stderr}`);
  assert.match(staged.stdout, stale, `${label} staged`);
  r.commit(label);
  for (const args of [["--all"], ["--commit", "HEAD"]]) {
    const out = runIn(r, ...args);
    assert.equal(out.status, 1, `${label} ${args[0]}: ${out.stdout}${out.stderr}`);
    assert.match(out.stdout, stale, `${label} ${args[0]}`);
  }
}

function landedCite(t) {
  const r = repo(t);
  r.put("docs/a.md", "see src/a.js:10\n");
  r.commit("a right cite lands");
  r.sh("update-ref", "refs/heads/dev/build", "HEAD");
  r.sh("checkout", "-q", "-b", "lane");
  return r;
}
const renamedStale = /DOC_LINE_DRIFT: this change moves the text that docs\/b\.md cites as src\/a\.js:10 to line 7 of src\/a\.js, at docs\/b\.md:1\./;
const check = (r, ...args) => spawnSync("node", ["scripts/verify/check-doc-line-cites.js", ...args], { cwd: r.dir, encoding: "utf8", env, stdio: ["ignore", "pipe", "pipe", "pipe"] });
const proseLines = Array.from({ length: 10 }, (_, i) => `prose ${i}`);
const citing = (n, rewritten = false) => `see src/a.js:${n}\n${proseLines.map((line, i) => (rewritten && i < 6 ? `${line} rewritten` : line)).join("\n")}\n`;
const otherDoc = (cite = "") => `${cite}${Array.from({ length: 10 }, (_, i) => `another doc about the invite flow, line ${i}`).join("\n")}\n`;
const staleIn = (doc) => new RegExp(`DOC_LINE_DRIFT: .*src/a\\.js:10.*at ${doc.replace(/[./]/g, "\\$&")}:1\\.`);
const bigDoc = (tag = "invite flow") => Array.from({ length: 30 }, (_, i) => `another doc about the ${tag}, line ${i}\n`).join("");

module.exports = { B, SCRIPT, STALE, bigDoc, check, citing, code, env, failsInEveryMode, filler, fn, landed, landedCite, otherDoc, proseLines, renamedStale, repo, runIn, staleAt, staleIn, withHelper };
