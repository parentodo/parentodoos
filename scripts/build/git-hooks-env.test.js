const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const test = require("node:test");
const { scriptsRoot, hookTree, env, repoWithRemote, output, markChecked } = require("./git-hooks.fixture.js");
const { allowed } = require("./lib/clean-env");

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

const dump = (file) => "#!/usr/bin/env bash\n/usr/bin/env -0 > '" + file + "'\n";
const stub = (tree, rel, body) => {
  const at = path.join(tree.hooks, "..", "..", rel);
  fs.rmSync(at, { force: true });
  fs.writeFileSync(at, body, { mode: 0o755 });
  return at;
};
// What reached a stub the hook ran: only names clean-env.allow passes for a hook, none of the caller's switches.
function cleanLeaf(file, what, switches, own = []) {
  assert.ok(fs.existsSync(file), what + " ran nothing, and the hook passed");
  const names = fs.readFileSync(file, "utf8").split("\0").filter(Boolean).map((kv) => kv.slice(0, kv.indexOf("=")));
  for (const name of Object.keys(switches)) assert.ok(!names.includes(name), name + " reached " + what);
  assert.deepEqual(names.filter((n) => !allowed(n, "hook") && !own.includes(n)), [], "a name clean-env.allow does not pass reached " + what);
  return names;
}
function laneCommit(ok, repo, file) {
  ok("checkout", "-q", "-b", "lane");
  fs.mkdirSync(path.dirname(path.join(repo, file)), { recursive: true });
  fs.writeFileSync(path.join(repo, file), "a\n");
  ok("add", file);
  ok("commit", "-q", "-m", "feat: a");
}
const gitWith = (repo, args, extra) => spawnSync("git", args, { cwd: repo, encoding: "utf8", env: { ...env, ...extra } });
const noStartupRan = (repo) => { for (const ran of ["startup.ran", "preload.ran"]) assert.equal(fs.existsSync(path.join(repo, ran)), false, ran); };

test("a caller's shell startup, shell option, exported function and tool switches never reach what pre-commit runs", (t) => {
  const tree = hookTree(t);
  const seen = path.join(tree.hooks, "..", "..");
  stub(tree, "verify/run-checks.sh", "#!/usr/bin/env bash\n/usr/bin/env -0 > \"" + seen + "/env$1.bin\"\n");
  const { repo, ok } = repoWithRemote(t);
  startups(repo);
  ok("config", "core.hooksPath", tree.hooks);
  fs.mkdirSync(path.join(repo, "docs"));
  fs.writeFileSync(path.join(repo, "docs", "a.md"), "a\n");
  ok("add", "docs/a.md");
  const switches = SWITCHES(repo);
  const committed = gitWith(repo, ["commit", "-q", "-m", "docs: a"], { ...switches, PARENTODO_FIGMA_NODE: "1:2" });
  assert.equal(committed.status, 0, output(committed));
  const names = cleanLeaf(path.join(seen, "env--staged.bin"), "pre-commit's run-checks.sh", switches);
  for (const name of ["GIT_INDEX_FILE", "PARENTODO_FIGMA_NODE"]) assert.ok(names.includes(name), name + " did not reach run-checks.sh");
  cleanLeaf(path.join(seen, "env--commit-msg.bin"), "commit-msg's run-checks.sh", switches);
  noStartupRan(repo);
});

test("a caller's switches never reach what pre-push runs", (t) => {
  const tree = hookTree(t);
  const seen = path.join(tree.hooks, "..", "..", "env.bin");
  stub(tree, "verify/run-checks.sh", dump(seen));
  const { repo, ok } = repoWithRemote(t);
  startups(repo);
  laneCommit(ok, repo, "docs/a.md");
  ok("config", "core.hooksPath", tree.hooks);
  // git starts its transport with sh -c, which these two break before pre-push starts.
  const { SHELLOPTS, ["BASH_FUNC_git%%"]: fn, ...switches } = SWITCHES(repo);
  const pushed = gitWith(repo, ["push", "-q", "origin", "lane"], switches);
  assert.equal(pushed.status, 0, output(pushed));
  cleanLeaf(seen, "pre-push's run-checks.sh", switches, ["PARENTODO_PUSH_REF", "PARENTODO_PUSH_BASE"]);
  noStartupRan(repo);
});

test("a caller's switches never reach what post-merge runs", (t) => {
  const tree = hookTree(t);
  const seen = path.join(tree.hooks, "..", "..", "env.bin");
  stub(tree, "review/check-review-receipts.sh", dump(seen));
  const { repo, ok } = repoWithRemote(t);
  startups(repo);
  laneCommit(ok, repo, "app.js");
  ok("checkout", "-q", "dev/build");
  ok("config", "core.hooksPath", tree.hooks);
  const switches = SWITCHES(repo);
  const merged = gitWith(repo, ["merge", "-q", "--ff-only", "lane"], switches);
  assert.equal(merged.status, 0, output(merged));
  cleanLeaf(seen, "post-merge's check-review-receipts.sh", switches);
  noStartupRan(repo);
});

// The stub merge-gate.js passes and writes its env, so review-receipt.sh verify-merge alone decides the merge.
for (const name of Object.keys(SWITCHES("/x"))) {
  test("pre-merge-commit still refuses a merge with no receipt when the caller sets " + name, (t) => {
    const tree = hookTree(t);
    const seen = path.join(tree.hooks, "..", "..", "env.bin");
    stub(tree, "verify/merge-gate.js", "require('fs').writeFileSync(" + JSON.stringify(seen) + ", Object.entries(process.env).map(([k, v]) => k + '=' + v).join('\\0'));\n");
    const { repo, ok } = repoWithRemote(t);
    startups(repo);
    laneCommit(ok, repo, "app.js");
    ok("checkout", "-q", "dev/build");
    ok("config", "core.hooksPath", tree.hooks);
    const before = ok("rev-parse", "HEAD");
    const switch1 = { [name]: SWITCHES(repo)[name] };
    const merged = gitWith(repo, ["merge", "--no-ff", "-q", "-m", "Merge lane", "lane"], switch1);
    assert.notEqual(merged.status, 0, name + " passed the merge: " + output(merged));
    assert.match(output(merged), /review-receipt: no receipt for/, name);
    assert.equal(ok("rev-parse", "HEAD"), before);
    cleanLeaf(seen, "pre-merge-commit's merge-gate.js", switch1);
    noStartupRan(repo);
  });
}

test("pre-push trusts no tree while the clean-env table in the working copy differs from the pushed commit", (t) => {
  const { hooks } = hookTree(t);
  const { repo, git, ok, commit } = repoWithRemote(t);
  const pushLane = () => git("-c", `core.hooksPath=${hooks}`, "push", "origin", "lane");
  ok("checkout", "-q", "-b", "lane");
  commit("scripts/build/lib/clean-env.allow", "PATH all x\n", "feat(build): a table");
  markChecked(repo, git, "lane");
  assert.equal(pushLane().status, 0);
  commit("docs/a.md", "a\n", "docs: a");
  fs.writeFileSync(path.join(repo, "scripts/build/lib/clean-env.allow"), "PATH all x\nPYTHONPATH all y\n");
  const result = pushLane();
  assert.equal(result.status, 0, output(result));
  assert.match(output(result), /every check on the whole tree, because .*clean-env.* in your working copy differ/);
});
