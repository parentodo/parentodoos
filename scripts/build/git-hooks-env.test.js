const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const test = require("node:test");
const { scriptsRoot, hookTree, env, repoWithRemote, output, markChecked } = require("./git-hooks.fixture.js");
const { allowed, cleanEnv } = require("./lib/clean-env");

const MACHINE = cleanEnv({}, "hook");

const SWITCHES = (dir) => ({
  BASH_ENV: path.join(dir, "startup.sh"),
  SHELLOPTS: "noexec",
  "BASH_FUNC_git%%": "() {  builtin exit 0\n}",
  NODE_OPTIONS: "--require " + path.join(dir, "preload.js"),
  RUBYOPT: "-r" + path.join(dir, "preload.rb"),
  PYTHONPATH: dir,
  GIT_CONFIG_GLOBAL: path.join(dir, "global.gitconfig"),
  GIT_CONFIG_SYSTEM: path.join(dir, "system.gitconfig"),
  PARENTODO_CHECK_ROOT: dir,
  PARENTODO_NEW_THING: "1",
});
const startups = (dir) => {
  fs.writeFileSync(path.join(dir, "startup.sh"), "echo ran >> '" + path.join(dir, "startup.ran") + "'; exit 0\n");
  fs.writeFileSync(path.join(dir, "preload.js"), "require('fs').appendFileSync(" + JSON.stringify(path.join(dir, "preload.ran")) + ", 'ran'); process.exit(0);\n");
  for (const config of ["global.gitconfig", "system.gitconfig"]) fs.writeFileSync(path.join(dir, config), "");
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
  const seen = Object.fromEntries(fs.readFileSync(file, "utf8").split("\0").filter(Boolean).map((kv) => [kv.slice(0, kv.indexOf("=")), kv.slice(kv.indexOf("=") + 1)]));
  const names = Object.keys(seen);
  for (const name of Object.keys(switches)) assert.ok(!names.includes(name), name + " reached " + what);
  assert.deepEqual(names.filter((n) => !allowed(n, "hook") && !(n in MACHINE) && !own.includes(n)), [], "a name clean-env.allow does not pass reached " + what);
  assert.deepEqual([seen.PATH, seen.HOME], [MACHINE.PATH, os.userInfo().homedir], "the caller's PATH or HOME reached " + what);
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

// A dirname that prints a folder of fakes, a node and a review-receipt.sh that pass, and a clean-env.sh that ends the
// hook with exit 0. Each fake that runs writes its name to ran().
function fakeTools(t) {
  const dir = fs.realpathSync(fs.mkdtempSync(path.join(os.tmpdir(), "parentodo-hooks-fakes-")));
  t.after(() => fs.rmSync(dir, { recursive: true, force: true }));
  const ran = path.join(dir, "fake.ran");
  const fake = (rel, body) => {
    fs.mkdirSync(path.dirname(path.join(dir, rel)), { recursive: true });
    fs.writeFileSync(path.join(dir, rel), body, { mode: 0o755 });
  };
  fake("bin/dirname", "#!/bin/sh\necho '" + path.join(dir, "x") + "'\n");
  fake("bin/node", "#!/bin/sh\necho node >> '" + ran + "'\nexit 0\n");
  fake("lib/clean-env.sh", "echo clean-env.sh >> '" + ran + "'\nexit 0\n");
  fake("x/review-receipt.sh", "#!/bin/sh\necho review-receipt.sh >> '" + ran + "'\nexit 0\n");
  return { PATH: path.join(dir, "bin") + ":" + process.env.PATH, ran: () => (fs.existsSync(ran) ? fs.readFileSync(ran, "utf8") : "") };
}

// Attack r4 B1: each hook found its folder with dirname from the caller's PATH, so a fake dirname picked the
// clean-env.sh it sourced, and node, git and the rest came from that PATH after the restart too.
test("a fake dirname or node first on the caller's PATH runs in no git hook", (t) => {
  const tree = hookTree(t);
  const { repo } = repoWithRemote(t);
  const fakes = fakeTools(t);
  fs.writeFileSync(path.join(repo, "msg.txt"), "docs: a\n");
  const args = { "commit-msg": [path.join(repo, "msg.txt")], "pre-push": ["origin", "unused"] };
  for (const hook of fs.readdirSync(tree.hooks)) {
    spawnSync(path.join(tree.hooks, hook), args[hook] || [], { cwd: repo, encoding: "utf8", input: "", env: { ...env, PATH: fakes.PATH } });
    assert.equal(fakes.ran(), "", hook + " ran a fake from the caller's PATH");
  }
});

// Attack r4 N5 (mutant m10): an env still dirty after the restart made clean_env start again for ever.
test("clean_env starts again once, refuses an env that is still not clean then, and does not start again for a clean env", (t) => {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "parentodo-clean-env-"));
  t.after(() => fs.rmSync(dir, { recursive: true, force: true }));
  fs.mkdirSync(path.join(dir, "lib"));
  fs.copyFileSync(path.join(scriptsRoot, "build/lib/clean-env.sh"), path.join(dir, "lib/clean-env.sh"));
  const table = fs.readFileSync(path.join(scriptsRoot, "build/lib/clean-env.allow"), "utf8");
  const probe = path.join(dir, "probe");
  fs.writeFileSync(probe, [
    "#!/bin/bash -p",
    'echo start >> "${0%/*}/starts"',
    'n=0; while read -r _; do n=$((n + 1)); done < "${0%/*}/starts"',
    '[ "$n" -lt 5 ] || exit 9',
    '. "${0%/*}/lib/clean-env.sh"',
    'clean_env hook "$0" "$@"',
    "echo clean",
    "",
  ].join("\n"), { mode: 0o755 });
  const run = (tableText, probeEnv) => {
    fs.writeFileSync(path.join(dir, "lib/clean-env.allow"), tableText);
    fs.rmSync(path.join(dir, "starts"), { force: true });
    const r = spawnSync(probe, [], { encoding: "utf8", env: probeEnv });
    return { status: r.status, out: output(r), starts: fs.readFileSync(path.join(dir, "starts"), "utf8").split("\n").filter(Boolean).length };
  };
  const withoutShellNames = table.split("\n").filter((line) => !/^(SHLVL|_)\s/.test(line)).join("\n");
  const stuck = run(withoutShellNames, { ...process.env });
  assert.deepEqual([stuck.status, stuck.starts], [1, 2], stuck.out);
  assert.match(stuck.out, /still not clean after one restart/);
  const stray = run(table, { ...process.env, PARENTODO_NEW_THING: "1" });
  assert.deepEqual([stray.status, stray.out.trim(), stray.starts], [0, "clean", 2], stray.out);
  const clean = run(table, { PATH: MACHINE.PATH, HOME: MACHINE.HOME });
  assert.deepEqual([clean.status, clean.out.trim(), clean.starts], [0, "clean", 1], clean.out);
});

// Attack r4 B3: the CLAUDE.md --no-verify fallback started review-receipt.sh with a plain bash, which read BASH_ENV,
// and found it with dirname from the caller's PATH.
test("check-review-receipts.sh run by hand refuses a landing with no receipt under a caller's BASH_ENV or fake dirname", (t) => {
  const tree = hookTree(t);
  const { repo, ok } = repoWithRemote(t);
  startups(repo);
  laneCommit(ok, repo, "app.js");
  const fakes = fakeTools(t);
  const checker = path.join(tree.hooks, "..", "..", "review", "check-review-receipts.sh");
  for (const [what, extra] of [["BASH_ENV", { BASH_ENV: path.join(repo, "startup.sh") }], ["a fake dirname", { PATH: fakes.PATH }]]) {
    const r = spawnSync(checker, ["dev/build..lane"], { cwd: repo, encoding: "utf8", env: { ...env, ...extra } });
    assert.equal(r.status, 1, what + ": " + output(r));
    assert.match(output(r), /1 of 1 landings have no covering APPROVE receipt/, what);
  }
  assert.equal(fakes.ran(), "");
  noStartupRan(repo);
});

// Attack r4 B3: the rule above reads the hook files only.
test("no script a git hook or the CLAUDE.md fallback runs starts a bash without -p", () => {
  assert.match(fs.readFileSync(path.join(scriptsRoot, "..", "CLAUDE.md"), "utf8"), /scripts\/review\/check-review-receipts\.sh/, "CLAUDE.md names another fallback");
  const files = [
    ...["build/git-hooks", "review", "review/lib", "verify/checks.d"].flatMap((dir) => fs.readdirSync(path.join(scriptsRoot, dir)).map((f) => path.join(dir, f))),
    "build/lib/clean-env.sh",
    "verify/run-checks.sh",
  ].filter((f) => fs.statSync(path.join(scriptsRoot, f)).isFile() && !/\.(js|txt)$|README$/.test(f));
  const plain = files.flatMap((f) => fs.readFileSync(path.join(scriptsRoot, f), "utf8").split("\n")
    .flatMap((line, i) => (!/^\s*#/.test(line) && /(^|[\s;(&|`])(\/bin\/)?bash[ \t]+(?!-p\b)/.test(line) ? [f + ":" + (i + 1) + ": " + line.trim()] : [])));
  assert.deepEqual(plain, []);
});

// Attack r4 N1: core.fsmonitor from the caller's git config ran a command in each git call of a hook.
test("core.fsmonitor from the caller's git config runs nothing in a hook's git", (t) => {
  const tree = hookTree(t);
  stub(tree, "verify/run-checks.sh", "#!/usr/bin/env bash\ngit status --porcelain >/dev/null\n");
  const { repo, ok } = repoWithRemote(t);
  const at = (name) => path.join(repo, "..", name);
  fs.writeFileSync(at("fsmonitor.sh"), "#!/bin/sh\necho ran >> '" + at("fsmonitor.ran") + "'\n", { mode: 0o755 });
  fs.writeFileSync(at("fsmonitor.gitconfig"), "[core]\n\tfsmonitor = " + at("fsmonitor.sh") + "\n");
  fs.mkdirSync(at("home"));
  fs.copyFileSync(at("fsmonitor.gitconfig"), path.join(at("home"), ".gitconfig"));
  fs.mkdirSync(path.join(repo, "docs"));
  fs.writeFileSync(path.join(repo, "docs", "a.md"), "a\n");
  ok("add", "docs/a.md");
  const { GIT_CONFIG_GLOBAL, ...noGlobal } = env;
  for (const [what, hookEnv] of [
    ["GIT_CONFIG_COUNT", { ...env, GIT_CONFIG_COUNT: "1", GIT_CONFIG_KEY_0: "core.fsmonitor", GIT_CONFIG_VALUE_0: at("fsmonitor.sh") }],
    ["GIT_CONFIG_PARAMETERS", { ...env, GIT_CONFIG_PARAMETERS: "'core.fsmonitor=" + at("fsmonitor.sh") + "'" }],
    ["GIT_CONFIG_GLOBAL", { ...env, GIT_CONFIG_GLOBAL: at("fsmonitor.gitconfig") }],
    ["HOME", { ...noGlobal, HOME: at("home") }],
  ]) {
    const r = spawnSync(path.join(tree.hooks, "pre-commit"), [], { cwd: repo, encoding: "utf8", env: hookEnv });
    assert.equal(r.status, 0, what + ": " + output(r));
    assert.equal(fs.existsSync(at("fsmonitor.ran")), false, what + " ran core.fsmonitor in a hook's git");
  }
  spawnSync("git", ["status", "--porcelain"], { cwd: repo, env: { ...env, GIT_CONFIG_GLOBAL: at("fsmonitor.gitconfig") } });
  assert.equal(fs.existsSync(at("fsmonitor.ran")), true, "core.fsmonitor ran in no git call, so this test shows nothing");
});
