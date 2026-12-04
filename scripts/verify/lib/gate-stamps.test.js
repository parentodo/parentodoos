"use strict";
const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { execFileSync } = require("node:child_process");
const { stamped, stampedSegments } = require("./gate-stamps");

function repo(t) {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), "gate-stamps-"));
  t.after(() => fs.rmSync(root, { recursive: true, force: true }));
  const git = (...args) => execFileSync("git", args, { cwd: root, encoding: "utf8" }).trim();
  git("init", "-q", "-b", "dev/build");
  git("config", "user.email", "t@example.com");
  git("config", "user.name", "t");
  const commit = (name) => {
    fs.writeFileSync(path.join(root, name), name + "\n");
    git("add", name);
    git("commit", "-qm", name);
    return { sha: git("rev-parse", "HEAD"), tree: git("rev-parse", "HEAD^{tree}") };
  };
  const stamp = (tier, c) => git("update-ref", "refs/gates/" + tier + "/" + c.tree, c.sha);
  return { root, git, commit, stamp };
}

test("cuts the first-parent line after each stamped commit and keeps an unstamped tail", (t) => {
  const { root, commit, stamp } = repo(t);
  const base = commit("base");
  const a = commit("a");
  const b = commit("b");
  const c = commit("c");
  const d = commit("d");
  stamp("full", b);
  stamp("design", c);
  assert.deepEqual(stampedSegments(root, base.sha, "HEAD"), [
    { base: base.sha, tip: b.sha, tree: b.tree, tier: "full", commits: [a.sha, b.sha] },
    { base: b.sha, tip: c.sha, tree: c.tree, tier: "design", commits: [c.sha] },
    { base: c.sha, tip: d.sha, tree: d.tree, tier: null, commits: [d.sha] },
  ]);
});

test("a stamp of a higher tier counts, a lower one does not, and a branch named like a stamp is none", (t) => {
  const { root, git, commit, stamp } = repo(t);
  const a = commit("a");
  const b = commit("b");
  stamp("full", a);
  assert.equal(stamped(root, "design", a.tree), true);
  assert.equal(stamped(root, "full", a.tree), true);
  stamp("design", b);
  assert.equal(stamped(root, "full", b.tree), false);
  git("branch", "refs/gates/full/" + b.tree);
  assert.equal(stamped(root, "full", b.tree), false);
  assert.deepEqual(stampedSegments(root, a.sha).map((s) => s.tier), ["design"]);
});
