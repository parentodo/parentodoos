const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const test = require("node:test");
const { scriptsRoot, hookTree, env, repoWithRemote, output } = require("./git-hooks.fixture.js");
const { allowed } = require("./lib/clean-env");

// Pre-review attack r3 of gate-no-stamp-2, B2: the hooks started "#!/usr/bin/env bash" (pre-merge-commit: sh, then
// "bash review-receipt.sh"), so a BASH_ENV file that exits 0 passed a merge with no receipt, and NODE_OPTIONS, RUBYOPT
// or PYTHONPATH reached every check the hooks run. bash-guard.sh lets an agent set each of them on a git command.
const SWITCHES = (dir) => ({
  BASH_ENV: path.join(dir, "startup.sh"),
  SHELLOPTS: "noexec",
  "BASH_FUNC_git%%": "() {  builtin exit 0\n}",
  NODE_OPTIONS: "--require " + path.join(dir, "preload.js"),
  RUBYOPT: "-r" + path.join(dir, "preload.rb"),
  PYTHONPATH: dir,
  PARENTODO_CHECK_ROOT: dir,
  PARENTODO_NEW_THING: "1",
});
const startups = (dir) => {
  fs.writeFileSync(path.join(dir, "startup.sh"), "echo ran >> '" + path.join(dir, "startup.ran") + "'; exit 0\n");
  fs.writeFileSync(path.join(dir, "preload.js"), "require('fs').appendFileSync(" + JSON.stringify(path.join(dir, "preload.ran")) + ", 'ran'); process.exit(0);\n");
};
const EXECUTED = ["verify/run-checks.sh", "review/review-receipt.sh", "review/check-review-receipts.sh"];

test("every git hook, and each script a hook runs, starts bash with -p, and a hook starts no bash without it", () => {
  const hooks = fs.readdirSync(path.join(scriptsRoot, "build", "git-hooks")).map((h) => path.join("build", "git-hooks", h));
  for (const file of [...hooks, ...EXECUTED]) {
    const text = fs.readFileSync(path.join(scriptsRoot, file), "utf8");
    assert.equal(text.split("\n")[0], "#!/bin/bash -p", file);
    if (hooks.includes(file)) assert.doesNotMatch(text, /(^|[\s;(])bash\s+"/m, file + " starts a bash without -p");
  }
});

// The stub run-checks.sh has an env bash shebang, as every check in checks.d does, so it reads what reaches it.
test("a caller's shell startup, shell option, exported function and tool switches never reach what pre-commit runs", (t) => {
  const tree = hookTree(t);
  const runner = path.join(tree.hooks, "..", "..", "verify", "run-checks.sh");
  const seen = path.join(tree.hooks, "..", "..", "env.bin");
  fs.rmSync(runner);
  fs.writeFileSync(runner, "#!/usr/bin/env bash\n/usr/bin/env -0 > '" + seen + "'\n", { mode: 0o755 });
  const { repo, ok } = repoWithRemote(t);
  startups(repo);
  ok("config", "core.hooksPath", tree.hooks);
  fs.mkdirSync(path.join(repo, "docs"));
  fs.writeFileSync(path.join(repo, "docs", "a.md"), "a\n");
  ok("add", "docs/a.md");
  const switches = SWITCHES(repo);
  const committed = spawnSync("git", ["commit", "-q", "-m", "docs: a"], { cwd: repo, encoding: "utf8", env: { ...env, ...switches } });
  assert.equal(committed.status, 0, output(committed));
  assert.ok(fs.existsSync(seen), "run-checks.sh ran nothing, and the commit passed");
  const names = fs.readFileSync(seen, "utf8").split("\0").filter(Boolean).map((kv) => kv.slice(0, kv.indexOf("=")));
  for (const name of Object.keys(switches)) assert.ok(!names.includes(name), name + " reached run-checks.sh");
  assert.deepEqual(names.filter((n) => !allowed(n, "hook")), [], "a name clean-env.allow does not pass reached run-checks.sh");
  assert.ok(names.includes("GIT_INDEX_FILE") || !("GIT_INDEX_FILE" in process.env), "git's own variables pass");
  for (const ran of ["startup.ran", "preload.ran"]) assert.equal(fs.existsSync(path.join(repo, ran)), false, ran);
});

// A merge of a lane into dev/build with no receipt: the stub merge-gate.js passes, so review-receipt.sh verify-merge
// alone decides, as the attacker's repro ran it.
for (const name of Object.keys(SWITCHES("/x"))) {
  test("pre-merge-commit still refuses a merge with no receipt when the caller sets " + name, (t) => {
    const tree = hookTree(t);
    fs.writeFileSync(path.join(tree.hooks, "..", "..", "verify", "merge-gate.js"), "process.exit(0);\n");
    const { repo, ok } = repoWithRemote(t);
    startups(repo);
    ok("checkout", "-q", "-b", "lane");
    fs.writeFileSync(path.join(repo, "app.js"), "module.exports = 1;\n");
    ok("add", "app.js");
    ok("commit", "-q", "-m", "feat: app");
    ok("checkout", "-q", "dev/build");
    ok("config", "core.hooksPath", tree.hooks);
    const before = ok("rev-parse", "HEAD");
    const merged = spawnSync("git", ["merge", "--no-ff", "-q", "-m", "Merge lane", "lane"], { cwd: repo, encoding: "utf8", env: { ...env, [name]: SWITCHES(repo)[name] } });
    assert.notEqual(merged.status, 0, name + " passed the merge: " + output(merged));
    assert.match(output(merged), /review-receipt: no receipt for/, name);
    assert.equal(ok("rev-parse", "HEAD"), before);
  });
}
