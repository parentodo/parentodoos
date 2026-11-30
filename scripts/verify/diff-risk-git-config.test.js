const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const test = require("node:test");
const { spawnSync } = require("node:child_process");
const { classify } = require("./diff-risk.js");

const DIFF_RISK = path.join(__dirname, "diff-risk.js");
const ENV = { ...process.env, GIT_CONFIG_GLOBAL: "/dev/null", GIT_CONFIG_NOSYSTEM: "1", GIT_AUTHOR_NAME: "t", GIT_AUTHOR_EMAIL: "t@t", GIT_COMMITTER_NAME: "t", GIT_COMMITTER_EMAIL: "t@t" };

function repo(t) {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "diff-risk-config-"));
  t.after(() => fs.rmSync(dir, { recursive: true, force: true }));
  const g = (...args) => {
    const r = spawnSync("git", args, { cwd: dir, encoding: "utf8", env: ENV });
    assert.equal(r.status, 0, r.stderr);
    return r.stdout.trim();
  };
  g("init", "-q", "-b", "main");
  fs.mkdirSync(path.join(dir, "docs"));
  fs.writeFileSync(path.join(dir, "docs", "base.md"), "# base\n");
  g("add", "-A");
  g("commit", "-q", "-m", "base");
  const write = (files) => {
    for (const [file, content] of Object.entries(files)) {
      fs.mkdirSync(path.dirname(path.join(dir, file)), { recursive: true });
      fs.writeFileSync(path.join(dir, file), content);
    }
  };
  return { dir, g, write, base: g("rev-parse", "HEAD") };
}

function configure(t, r, source, entries) {
  if (source === "repo") {
    for (const [key, value] of entries) r.g("config", key, value);
    return ENV;
  }
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "diff-risk-gitconfig-"));
  t.after(() => fs.rmSync(dir, { recursive: true, force: true }));
  const file = path.join(dir, "gitconfig");
  for (const [key, value] of entries) r.g("config", "--file", file, key, value);
  return { ...ENV, GIT_CONFIG_GLOBAL: file };
}

const tierOfRange = (cwd, range, env) => {
  const r = spawnSync("node", [DIFF_RISK, "--range", range], { cwd, encoding: "utf8", env });
  assert.equal(r.status, 0, r.stderr);
  return /tier=(\w+)/.exec(r.stdout)[1];
};

for (const source of ["repo", "global"]) {
  test(`git config (${source}): diff.ignoreSubmodules=all hides no gitlink from the tier`, (t) => {
    const r = repo(t);
    r.g("update-index", "--add", "--cacheinfo", `160000,${r.base},functions/vendor`);
    r.g("commit", "-q", "-m", "gitlink");
    const env = configure(t, r, source, [["diff.ignoreSubmodules", "all"]]);
    assert.equal(tierOfRange(r.dir, `${r.base}..HEAD`, env), "full");
  });

  test(`git config (${source}): diff.relative=true from a subfolder hides no change outside it from the tier`, (t) => {
    const r = repo(t);
    r.write({ "sub/docs/a.md": "# a\n", "functions/x.js": "x\n" });
    r.g("add", "-A");
    r.g("commit", "-q", "-m", "change");
    const env = configure(t, r, source, [["diff.relative", "true"]]);
    assert.equal(tierOfRange(path.join(r.dir, "sub"), `${r.base}..HEAD`, env), "full");
  });
}

test("a symlink a change adds or edits under docs is not docs tier", (t) => {
  assert.equal(classify(["docs/kit/skills"], [{ rel: "docs/kit/skills", target: "../payload" }]).tier, "full");
  const r = repo(t);
  r.write({ "docs/payload/evil/SKILL.md": "# skill\n" });
  fs.mkdirSync(path.join(r.dir, "docs", "kit"));
  fs.symlinkSync("../payload", path.join(r.dir, "docs", "kit", "skills"));
  r.g("add", "-A");
  r.g("commit", "-q", "-m", "link");
  assert.equal(tierOfRange(r.dir, `${r.base}..HEAD`, ENV), "full");
});

test("a docs change that a symlink elsewhere points at keeps its own tier", () => {
  assert.equal(classify(["docs/research/z.md"], [{ rel: "docs/kit/z.md", target: "../research/z.md" }]).tier, "docs");
});
