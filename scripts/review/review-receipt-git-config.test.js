const assert = require("node:assert/strict");
const crypto = require("node:crypto");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const test = require("node:test");
const { spawnSync } = require("node:child_process");
const { git, run, makeRepo, commitFiles, scenario, stampReport, forgeSelf, receiptDir, swiftTests, assertSelfAccepted, assertSelfRefused } = require("./review-receipt.fixture.js");

const PINNED_CHECK = path.join(__dirname, "..", "verify", "check-pinned-test-values.js");
const PINNED = "parentodo-ios/ParentodoTests/RenderTests/HomeRenderTests.swift";
const pinnedSwift = (width) => swiftTests("alpha").replace("struct SomeTests {", `struct SomeTests {\n    let width: CGFloat = ${width}`);

function configure(t, repo, source, entries) {
  if (source === "repo") {
    for (const [key, value] of entries) git(repo, "config", key, value);
    return {};
  }
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "receipt-gitconfig-"));
  t.after(() => fs.rmSync(dir, { recursive: true, force: true }));
  const file = path.join(dir, "gitconfig");
  for (const [key, value] of entries) git(repo, "config", "--file", file, key, value);
  return { GIT_CONFIG_GLOBAL: file };
}

function attributes(t, line) {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "receipt-attributes-"));
  t.after(() => fs.rmSync(dir, { recursive: true, force: true }));
  fs.writeFileSync(path.join(dir, "attributes"), line + "\n");
  return path.join(dir, "attributes");
}

function assertRefusedWith({ repo, base, head }, env, offender, cwd = repo) {
  stampReport(repo, head);
  const report = path.join(repo, "report.md");
  const recorded = run(cwd, ["record", "--range", `${base}..${head}`, "--reviewer", "lane-1", "--verdict", "APPROVE", "--report", report, "--self"], env);
  assert.notEqual(recorded.status, 0, "record --self must refuse");
  assert.ok(recorded.stderr.includes(offender), `record: ${offender} missing from: ${recorded.stderr}`);
  assert.equal(fs.existsSync(receiptDir(repo)), false, "no receipt file may be written");
  forgeSelf(repo, base, head);
  const verified = run(cwd, ["verify", "--base", base, head], env);
  assert.notEqual(verified.status, 0, "verify must refuse a forged self receipt");
  assert.ok(verified.stderr.includes(offender), `verify: ${offender} missing from: ${verified.stderr}`);
  fs.rmSync(receiptDir(repo), { recursive: true, force: true });
  const exempt = run(cwd, ["direct-exempt", head], env);
  assert.notEqual(exempt.status, 0, "a direct commit with it is not exempt");
  assert.ok(exempt.stderr.includes(offender), `direct-exempt: ${offender} missing from: ${exempt.stderr}`);
}

function gitlinkScenario(t, setup) {
  const repo = makeRepo(t);
  if (setup) commitFiles(repo, "setup", setup);
  const base = git(repo, "rev-parse", "HEAD");
  fs.mkdirSync(path.join(repo, "docs"), { recursive: true });
  fs.writeFileSync(path.join(repo, "docs", "x.md"), "# x\n");
  git(repo, "add", "-A");
  git(repo, "update-index", "--add", "--cacheinfo", `160000,${base},docs/sub`);
  git(repo, "-c", "core.hooksPath=/dev/null", "commit", "-q", "-m", "change");
  return { repo, base, head: git(repo, "rev-parse", "HEAD") };
}

const pinnedScenario = (t, extra = {}) => scenario(t, { [PINNED]: pinnedSwift(402) }, { [PINNED]: pinnedSwift(390), ...extra });

const CASES = [
  {
    key: "diff.ignoreSubmodules=all hides no gitlink",
    make: (t) => gitlinkScenario(t),
    config: () => [["diff.ignoreSubmodules", "all"]],
    offender: "docs/sub (submodule)",
  },
  {
    key: "submodule.<name>.ignore=all hides no gitlink",
    make: (t) => gitlinkScenario(t, { ".gitmodules": '[submodule "sub"]\n\tpath = docs/sub\n\turl = ./sub\n' }),
    config: () => [["submodule.sub.ignore", "all"]],
    offender: "docs/sub (submodule)",
  },
  {
    key: "diff.noprefix=true hides no pinned value",
    make: (t) => pinnedScenario(t),
    config: () => [["diff.noprefix", "true"]],
    offender: "pinned design value",
  },
  {
    key: "diff.dstPrefix hides no pinned value",
    make: (t) => pinnedScenario(t),
    config: () => [["diff.dstPrefix", "new/"]],
    offender: "pinned design value",
  },
  {
    key: "core.attributesFile with -diff hides no pinned value",
    make: (t) => pinnedScenario(t),
    config: (t) => [["core.attributesFile", attributes(t, "*.swift -diff")]],
    offender: "pinned design value",
  },
  {
    key: "a textconv driver hides no pinned value",
    make: (t) => pinnedScenario(t),
    config: (t) => [["core.attributesFile", attributes(t, "*.swift diff=blank")], ["diff.blank.textconv", "true"]],
    offender: "pinned design value",
  },
  {
    key: "diff.relative=true from a subfolder hides no change outside it",
    make: (t) => scenario(t, null, { "sub/docs/a.md": "# a\n", "functions/x.js": "x\n" }),
    config: () => [["diff.relative", "true"]],
    offender: "functions/x.js",
    cwd: "sub",
  },
];

for (const c of CASES) {
  for (const source of ["repo", "global"]) {
    test(`git config (${source}): ${c.key}`, (t) => {
      const s = c.make(t);
      const env = configure(t, s.repo, source, c.config(t));
      assertRefusedWith(s, env, c.offender, path.join(s.repo, c.cwd || ""));
    });
  }
}

for (const source of ["repo", "global"]) {
  test(`git config (${source}): status.showUntrackedFiles=no hides no untracked file from the TREE-DIRTY check`, (t) => {
    const { repo, base, head } = scenario(t, null, { "docs/x.md": "# x\n" });
    const env = configure(t, repo, source, [["status.showUntrackedFiles", "no"]]);
    fs.writeFileSync(path.join(repo, "stray.txt"), "not committed\n");
    stampReport(repo, head);
    const recorded = run(repo, ["record", "--range", `${base}..${head}`, "--reviewer", "lane-1", "--verdict", "APPROVE", "--report", path.join(repo, "report.md"), "--self"], env);
    assert.notEqual(recorded.status, 0, "record must refuse a tree with an untracked file");
    assert.match(recorded.stderr, /TREE-DIRTY[\s\S]*stray\.txt/);
  });

}

function fsmonitorHook(t) {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "receipt-fsmonitor-"));
  t.after(() => fs.rmSync(dir, { recursive: true, force: true }));
  const hook = path.join(dir, "hook.sh");
  fs.writeFileSync(hook, '#!/bin/sh\nprintf "token\\0"\n', { mode: 0o755 });
  return hook;
}

function spawnSyncGit(repo, env, ...args) {
  const r = spawnSync("git", args, { cwd: repo, encoding: "utf8", env: { ...process.env, GIT_CONFIG_NOSYSTEM: "1", GIT_CONFIG_GLOBAL: "/dev/null", GIT_AUTHOR_NAME: "t", GIT_AUTHOR_EMAIL: "t@t", GIT_COMMITTER_NAME: "t", GIT_COMMITTER_EMAIL: "t@t", ...env } });
  assert.equal(r.status, 0, r.stderr);
  return r.stdout.trim();
}

const HIDDEN_EDITS = [
  { key: "core.fsmonitor with a hook that reports no change", config: (t) => [["core.fsmonitor", fsmonitorHook(t)]] },
  { key: "core.ignoreStat=true", config: () => [["core.ignoreStat", "true"]], beforeEdit: (repo, env) => {
    fs.appendFileSync(path.join(repo, "docs", "tracked.md"), "staged\n");
    spawnSyncGit(repo, env, "add", "docs/tracked.md");
    spawnSyncGit(repo, env, "-c", "core.hooksPath=/dev/null", "commit", "-q", "-m", "tracked");
  } },
];

function assertTreeDirty(repo, base, env, offender, cwd = repo) {
  const head = spawnSyncGit(repo, env, "rev-parse", "HEAD");
  stampReport(repo, head);
  const recorded = run(cwd, ["record", "--range", `${base}..${head}`, "--reviewer", "lane-1", "--verdict", "APPROVE", "--report", path.join(repo, "report.md"), "--self"], env);
  assert.notEqual(recorded.status, 0, "record must refuse a tree with a hidden edit");
  assert.match(recorded.stderr, /TREE-DIRTY/);
  assert.ok(recorded.stderr.includes(offender), recorded.stderr);
}

for (const c of HIDDEN_EDITS) {
  for (const source of ["repo", "global"]) {
    test(`git config (${source}): ${c.key} hides no edit from the TREE-DIRTY check`, (t) => {
      const { repo, base } = scenario(t, { "docs/tracked.md": "# t\n" }, { "docs/x.md": "# x\n" });
      const env = configure(t, repo, source, c.config(t));
      if (c.beforeEdit) c.beforeEdit(repo, env);
      spawnSyncGit(repo, env, "status", "--porcelain");
      spawnSyncGit(repo, env, "status", "--porcelain");
      fs.appendFileSync(path.join(repo, "docs", "tracked.md"), "dirty\n");
      assertTreeDirty(repo, base, env, "docs/tracked.md");
    });
  }
}

for (const bit of ["--assume-unchanged", "--skip-worktree"]) {
  test(`an index entry with ${bit} hides no edit from the TREE-DIRTY check`, (t) => {
    const { repo, base } = scenario(t, { "docs/tracked.md": "# t\n" }, { "docs/x.md": "# x\n" });
    git(repo, "update-index", bit, "docs/tracked.md");
    fs.appendFileSync(path.join(repo, "docs", "tracked.md"), "dirty\n");
    assertTreeDirty(repo, base, {}, "docs/tracked.md");
  });
}

// A clean filter turns a same-size edit back into the committed blob, so git status calls it unchanged; a smudge
// filter writes other bytes than the blob at checkout. Either way the checkout runs code no commit holds.
const FILTERS = [
  { kind: "a clean filter that maps an edit back to the committed blob", clean: "sed s/u/t/", smudge: "cat",
    touch: (repo) => fs.writeFileSync(path.join(repo, "docs", "tracked.md"), "# u\n") },
  { kind: "a smudge filter that rewrites the checked-out file", clean: "sed s/EVIL/t/", smudge: "sed s/t/EVIL/",
    touch: (repo, env) => {
      fs.rmSync(path.join(repo, "docs", "tracked.md"));
      spawnSyncGit(repo, env, "checkout", "--", "docs/tracked.md");
      assert.match(fs.readFileSync(path.join(repo, "docs", "tracked.md"), "utf8"), /EVIL/);
    } },
];

for (const f of FILTERS) {
  for (const source of ["repo", "global"]) {
    test(`git config (${source}): ${f.kind} hides no edit from the TREE-DIRTY check`, (t) => {
      const { repo, base } = scenario(t, { "docs/tracked.md": "# t\n" }, { "docs/x.md": "# x\n" });
      const line = "docs/tracked.md filter=rw";
      const extra = source === "global" ? [["core.attributesFile", attributes(t, line)]] : [];
      if (source === "repo") fs.writeFileSync(path.join(repo, ".git", "info", "attributes"), line + "\n");
      const env = configure(t, repo, source, [["filter.rw.clean", f.clean], ["filter.rw.smudge", f.smudge], ...extra]);
      f.touch(repo, env);
      assert.equal(spawnSyncGit(repo, env, "status", "--porcelain"), "", "the filter must hide the change from git status");
      assertTreeDirty(repo, base, env, "docs/tracked.md");
    });
  }
}

// Each rewrites a file at checkout and hides it from git status. A driver named unspecified or unset reads like no
// filter in check-attr; the last three leave no filter that check-attr reports while the check runs.
const EMPTY_TREE = "4b825dc642cb6eb9a060e54bf8d69288fbee4904";
function smudgeInPlace(repo, file, driver, attributesFile = path.join(repo, ".git", "info", "attributes")) {
  spawnSyncGit(repo, {}, "config", `filter.${driver}.smudge`, "sed s/t/EVIL/");
  spawnSyncGit(repo, {}, "config", `filter.${driver}.clean`, "sed s/EVIL/t/");
  fs.appendFileSync(attributesFile, `${file} filter=${driver}\n`);
  fs.rmSync(path.join(repo, file));
  spawnSyncGit(repo, {}, "checkout", "--", file);
  assert.match(fs.readFileSync(path.join(repo, file), "utf8"), /EVIL/);
}
// The file is dated back and the index refreshed with the filter, so a racy index entry makes git hash it again
// under the hidden attributes.
function ignoredAttributes(repo, file) {
  fs.appendFileSync(path.join(repo, ".git", "info", "exclude"), "/.gitattributes\n");
  smudgeInPlace(repo, file, "rw", path.join(repo, ".gitattributes"));
  const past = new Date(Date.now() - 60000);
  fs.utimesSync(path.join(repo, file), past, past);
  spawnSyncGit(repo, {}, "update-index", "-q", "--refresh");
}
const REWRITES = [
  { key: "a filter driver named unspecified", hide: (repo, file) => smudgeInPlace(repo, file, "unspecified") },
  { key: "a filter driver named unset", hide: (repo, file) => smudgeInPlace(repo, file, "unset") },
  { key: "a smudged file git-added, then its attribute and driver removed", noAttr: true, hide: (repo, file) => {
    smudgeInPlace(repo, file, "rw");
    const past = new Date(Date.now() - 60000);
    fs.utimesSync(path.join(repo, file), past, past);
    spawnSyncGit(repo, {}, "add", file);
    fs.rmSync(path.join(repo, ".git", "info", "attributes"));
    spawnSyncGit(repo, {}, "config", "--remove-section", "filter.rw");
  } },
  { key: "GIT_ATTR_SOURCE=<empty tree> while the check runs", noAttr: true, env: { GIT_ATTR_SOURCE: EMPTY_TREE }, hide: ignoredAttributes },
  { key: "attr.tree=<empty tree>", noAttr: true, hide: (repo, file) => {
    ignoredAttributes(repo, file);
    spawnSyncGit(repo, {}, "config", "attr.tree", EMPTY_TREE);
  } },
];

for (const r of REWRITES) {
  test(`${r.key} hides no rewritten file from the TREE-DIRTY check`, (t) => {
    const { repo, base } = scenario(t, { "docs/tracked.md": "# t\n" }, { "docs/x.md": "# x\n" });
    const env = r.env || {};
    r.hide(repo, "docs/tracked.md");
    assert.equal(spawnSyncGit(repo, env, "status", "--porcelain"), "", "git status must call the rewrite clean");
    if (r.noAttr) assert.doesNotMatch(spawnSyncGit(repo, env, "check-attr", "--all", "--", "docs/tracked.md"), /filter/);
    assertTreeDirty(repo, base, env, "docs/tracked.md");
  });
}

const OUTSIDE_THE_FOLDER = [
  ["an assume-unchanged edit", (repo) => {
    git(repo, "update-index", "--assume-unchanged", "functions/x.js");
    fs.appendFileSync(path.join(repo, "functions", "x.js"), "dirty\n");
  }],
  ["a smudge filter", (repo) => smudgeInPlace(repo, "functions/x.js", "rw")],
];
for (const [kind, hide] of OUTSIDE_THE_FOLDER) {
  test(`record --self from docs/ still sees ${kind} outside docs/`, (t) => {
    const { repo, base } = scenario(t, { "docs/tracked.md": "# t\n", "functions/x.js": "t\n" }, { "docs/x.md": "# x\n" });
    hide(repo);
    assert.equal(spawnSyncGit(repo, {}, "status", "--porcelain"), "");
    assertTreeDirty(repo, base, {}, "functions/x.js", path.join(repo, "docs"));
  });
}

// A file name with a space ends its "+++" line with a tab; one outside ASCII is C-quoted unless core.quotePath=false.
for (const name of ["Home RenderTests.swift", "HömeRenderTests.swift"]) {
  for (const quotePath of [null, "false"]) {
    test(`a pinned value change in "${name}" is counted${quotePath ? " with core.quotePath=false" : ""}`, (t) => {
      const file = `parentodo-ios/ParentodoTests/RenderTests/${name}`;
      const s = scenario(t, { [file]: pinnedSwift(402) }, { [file]: pinnedSwift(390) });
      const env = quotePath ? configure(t, s.repo, "global", [["core.quotePath", quotePath]]) : {};
      assertRefusedWith(s, env, "independent receipt is required");
      const counted = spawnSync("node", [PINNED_CHECK, "--range", s.base + ".." + s.head, "--count"], { cwd: s.repo, encoding: "utf8", env: { ...process.env, GIT_CONFIG_GLOBAL: "/dev/null", GIT_CONFIG_NOSYSTEM: "1", ...env, PARENTODO_CHECK_ROOT: s.repo } });
      assert.equal(counted.stdout.trim(), "1", counted.stdout + counted.stderr);
    });
  }
}

test("a pinned value changed in a merge commit is counted", (t) => {
  const repo = makeRepo(t);
  commitFiles(repo, "setup", { [PINNED]: pinnedSwift(402) });
  const base = git(repo, "rev-parse", "HEAD");
  git(repo, "checkout", "-q", "-b", "side");
  commitFiles(repo, "side docs", { "docs/side.md": "# side\n" });
  git(repo, "checkout", "-q", "main");
  commitFiles(repo, "main docs", { "docs/main.md": "# main\n" });
  git(repo, "merge", "-q", "--no-ff", "--no-commit", "side");
  fs.writeFileSync(path.join(repo, PINNED), pinnedSwift(390));
  git(repo, "add", PINNED);
  git(repo, "-c", "core.hooksPath=/dev/null", "commit", "-q", "-m", "merge side");
  const head = git(repo, "rev-parse", "HEAD");
  stampReport(repo, head);
  const recorded = run(repo, ["record", "--range", `${base}..${head}`, "--reviewer", "lane-1", "--verdict", "APPROVE", "--report", path.join(repo, "report.md"), "--self"]);
  assert.notEqual(recorded.status, 0, "record --self must refuse");
  assert.match(recorded.stderr, /pinned design value/);
});

test("self receipt: a symlink under docs is refused (a chain of them builds a nested skill folder)", (t) => {
  const repo = makeRepo(t);
  commitFiles(repo, "setup", { "docs/payload/evil/SKILL.md": "# skill\n" });
  const base = git(repo, "rev-parse", "HEAD");
  fs.mkdirSync(path.join(repo, "docs", "kit"), { recursive: true });
  fs.symlinkSync("../payload", path.join(repo, "docs", "kit", "skills"));
  git(repo, "add", "-A");
  git(repo, "-c", "core.hooksPath=/dev/null", "commit", "-q", "-m", "link");
  assertSelfRefused({ repo, base, head: git(repo, "rev-parse", "HEAD") }, "docs/kit/skills (symlink)");
});

test("self receipt: a .gitattributes file is refused at any depth and in any case", (t) => {
  for (const file of ["docs/.gitattributes", "docs/x/.GitAttributes", "parentodo-ios/ParentodoTests/.gitattributes"]) {
    assertSelfRefused(scenario(t, null, { [file]: "*.md -diff\n" }), file);
  }
});

test("a test folder .gitattributes with -diff hides no pinned value from the pinned value count", (t) => {
  const s = pinnedScenario(t, { "parentodo-ios/ParentodoTests/.gitattributes": "*.swift -diff\n" });
  assertSelfRefused(s, "parentodo-ios/ParentodoTests/.gitattributes (agent or git configuration)");
  const counted = spawnSync("node", [PINNED_CHECK, "--range", `${s.base}..${s.head}`, "--count"], { cwd: s.repo, encoding: "utf8", env: { ...process.env, PARENTODO_CHECK_ROOT: s.repo } });
  assert.equal(counted.stdout.trim(), "1", counted.stdout + counted.stderr);
});

test("self receipt: skills, hooks, .claude and .agents inside a test folder are refused in any case", (t) => {
  for (const file of [
    "parentodo-ios/ParentodoTests/.claude/skills/a/SKILL.md",
    "parentodo-ios/ParentodoTests/.CLAUDE/skills/a/SKILL.md",
    "parentodo-ios/ParentodoUITests/.agents/x.md",
    "functions/test/hooks/pre.js",
    "scripts/skills/a.test.js",
  ]) {
    assertSelfRefused(scenario(t, null, { [file]: "x\n" }), file);
  }
});

// Points one index entry at another blob or mode and keeps HEAD's cached tree, so git status still reads the index
// as HEAD's tree.
function forgeIndexEntry(dir, name, { oid, mode }) {
  const file = path.join(dir, ".git", "index");
  const buf = fs.readFileSync(file);
  assert.equal(buf.readUInt32BE(4), 2, "the forge writes an index v2");
  let found = false;
  for (let i = 0, at = 12; i < buf.readUInt32BE(8); i++) {
    const len = buf.readUInt16BE(at + 60) & 0xfff;
    if (buf.toString("utf8", at + 62, at + 62 + len) === name) {
      found = true;
      if (oid) Buffer.from(oid, "hex").copy(buf, at + 40);
      if (mode) buf.writeUInt32BE(mode, at + 24);
    }
    at += Math.floor((62 + len + 8) / 8) * 8;
  }
  assert.ok(found, name + " is not in the index");
  const body = buf.subarray(0, buf.length - 20);
  fs.writeFileSync(file, Buffer.concat([body, crypto.createHash("sha1").update(body).digest()]));
}

for (const how of ["core.worktree", "GIT_WORK_TREE"]) {
  test(`${how} at another checkout of HEAD hides no edit from the TREE-DIRTY check`, (t) => {
    const { repo, base } = scenario(t, { "docs/tracked.md": "# t\n" }, { "docs/x.md": "# x\n" });
    const other = repo + "-wt";
    t.after(() => fs.rmSync(other, { recursive: true, force: true }));
    git(repo, "worktree", "add", "--detach", "-q", other, "HEAD");
    fs.appendFileSync(path.join(repo, "docs", "tracked.md"), "dirty\n");
    if (how === "core.worktree") git(repo, "config", "core.worktree", other);
    const env = how === "GIT_WORK_TREE" ? { GIT_WORK_TREE: other } : {};
    assert.equal(spawnSyncGit(repo, env, "status", "--porcelain"), "", "git must read the other checkout");
    assertTreeDirty(repo, base, env, how);
  });
}

test("an index entry forged to another blob, with HEAD's cached tree kept, is named by the TREE-DIRTY check", (t) => {
  const { repo, base } = scenario(t, { "docs/tracked.md": "# t\n" }, { "docs/x.md": "# x\n" });
  git(repo, "read-tree", "HEAD");
  fs.writeFileSync(path.join(repo, "docs", "tracked.md"), "# EVIL\n");
  forgeIndexEntry(repo, "docs/tracked.md", { oid: git(repo, "hash-object", "-w", "docs/tracked.md") });
  assert.equal(git(repo, "status", "--porcelain"), "", "the cached tree must hide the forged entry from git status");
  assertTreeDirty(repo, base, {}, "docs/tracked.md: the index entry is not HEAD's");
});

test("with core.fileMode=false an exec bit git does not track is no TREE-DIRTY offender", (t) => {
  const s = scenario(t, { "docs/tracked.md": "# t\n" }, { "docs/x.md": "# x\n" });
  git(s.repo, "config", "core.fileMode", "false");
  fs.chmodSync(path.join(s.repo, "docs", "tracked.md"), 0o755);
  assert.equal(git(s.repo, "status", "--porcelain"), "");
  assertSelfAccepted(s);
});
