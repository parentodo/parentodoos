const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const childProcess = require("node:child_process");

// Each fixture process gets the next second as its commit date, as in review-receipt-merge.test.js.
const realSpawnSync = childProcess.spawnSync;
let fixtureSecond = 1_700_000_000;
childProcess.spawnSync = (command, args, options = {}) => {
  fixtureSecond += 1;
  const date = `@${fixtureSecond} +0000`;
  return realSpawnSync(command, args, { ...options, env: { ...(options.env ?? process.env), GIT_AUTHOR_DATE: date, GIT_COMMITTER_DATE: date } });
};

const test = require("node:test");
const { git, run, commitFiles, record, recordSelf, receiptDir, mergeThroughHook, sh, checkerPath, gitEnv, outputOf, integrationRepo } = require("./review-receipt.fixture.js");

// A train lands several lanes on fix/train one after another; dev/build fast-forwards to it only at the end.
const HOOKLESS = ["-c", "core.hooksPath=/dev/null"];
const short = (sha) => sha.slice(0, 12);
const cleanMergeRefusal = (merge) => new RegExp(`git's clean merge[^\\n]*but ${short(merge)} is not`);

function train(t, { setup, lanes }) {
  const repo = integrationRepo(t, "dev/build");
  if (setup) commitFiles(repo, "setup", setup);
  const start = git(repo, "rev-parse", "HEAD");
  for (const [name, files, kind] of lanes) {
    git(repo, "checkout", "-q", "-b", name, start);
    const head = commitFiles(repo, name, files);
    if (kind) assert.equal((kind === "self" ? recordSelf : record)(repo, `${start}..${head}`).status, 0);
  }
  git(repo, "checkout", "-q", "-b", "fix/train", start);
  return { repo, start };
}

function land(repo, name) {
  const merged = mergeThroughHook(repo, name);
  assert.equal(merged.status, 0, outputOf(merged));
  return git(repo, "rev-parse", "HEAD");
}

const checkRange = (repo, range, env = {}, cwd = repo, flags = []) => childProcess.spawnSync("bash", [checkerPath, ...flags, range], { cwd, encoding: "utf8", env: gitEnv(env) });

// The verdict on base..tip must not depend on whether dev/build has fast-forwarded to tip yet.
function checkBeforeAndAfterFastForward(repo, base, tip = "fix/train", env = {}, flags = []) {
  const range = `${base}..${tip}`;
  const before = checkRange(repo, range, env, repo, flags);
  git(repo, "update-ref", "refs/heads/dev/build", git(repo, "rev-parse", tip));
  const after = checkRange(repo, range, env, repo, flags);
  git(repo, "update-ref", "refs/heads/dev/build", base);
  return { before, after };
}

test("range mode accepts a train of receipted lanes before dev/build moves to it", (t) => {
  const { repo, start } = train(t, { lanes: [
    ["tests-lane", { "scripts/review/one.test.js": 'test("one", () => {});\n' }, "self"],
    ["code-lane", { "functions/src/b.js": "module.exports = 2;\n" }, "independent"],
    ["docs-lane", { "docs/x.md": "# x\n" }, "self"],
  ] });
  for (const name of ["tests-lane", "code-lane", "docs-lane"]) land(repo, name);
  const { before, after } = checkBeforeAndAfterFastForward(repo, start);
  assert.equal(after.status, 0, outputOf(after));
  assert.equal(before.status, 0, outputOf(before));
});

test("range mode refuses a train whose second lane has no receipt", (t) => {
  const { repo, start } = train(t, { lanes: [
    ["docs-lane", { "docs/x.md": "# x\n" }, "independent"],
    ["bare-lane", { "functions/src/b.js": "module.exports = 2;\n" }, null],
  ] });
  land(repo, "docs-lane");
  assert.equal(sh(repo, ...HOOKLESS, "merge", "--no-ff", "-m", "merge bare-lane", "bare-lane").status, 0);
  const bare = git(repo, "rev-parse", "HEAD");
  for (const [when, checked] of Object.entries(checkBeforeAndAfterFastForward(repo, start))) {
    assert.notEqual(checked.status, 0, `${when}: bare-lane has no receipt`);
    assert.ok(outputOf(checked).includes(short(bare)), `${when}: ${outputOf(checked)}`);
  }
});

test("range mode refuses a train's second merge that adds content of its own", (t) => {
  const { repo, start } = train(t, { lanes: [
    ["docs-lane", { "docs/x.md": "# x\n" }, "self"],
    ["tests-lane", { "scripts/review/one.test.js": 'test("one", () => {});\n' }, "self"],
  ] });
  land(repo, "docs-lane");
  assert.equal(sh(repo, ...HOOKLESS, "merge", "--no-commit", "--no-ff", "tests-lane").status, 0);
  fs.mkdirSync(path.join(repo, "functions/src"), { recursive: true });
  fs.writeFileSync(path.join(repo, "functions/src/a.js"), "module.exports = 1;\n");
  git(repo, "add", "-A");
  assert.equal(sh(repo, ...HOOKLESS, "commit", "-m", "merge tests-lane").status, 0);
  for (const [when, checked] of Object.entries(checkBeforeAndAfterFastForward(repo, start))) {
    assert.notEqual(checked.status, 0, `${when}: the merge adds code of its own`);
    assert.match(outputOf(checked), /functions\/src\/a\.js/, when);
    assert.match(outputOf(checked), /resolve the conflict on the lane/, when);
  }
});

test("range mode refuses a train's self-receipted docs lane whose merge takes the lane's copy of a code file (A1)", (t) => {
  const { repo, start } = train(t, { setup: { "functions/src/c.js": "module.exports = 1;\n" }, lanes: [
    ["code-lane", { "functions/src/c.js": "module.exports = 2;\n" }, "independent"],
    ["docs-lane", { "docs/x.md": "# x\n" }, "self"],
  ] });
  land(repo, "code-lane");
  assert.equal(sh(repo, ...HOOKLESS, "merge", "--no-commit", "--no-ff", "docs-lane").status, 0);
  git(repo, "checkout", "docs-lane", "--", "functions/src/c.js");
  assert.equal(sh(repo, ...HOOKLESS, "commit", "-m", "merge docs-lane").status, 0);
  for (const [when, checked] of Object.entries(checkBeforeAndAfterFastForward(repo, start))) {
    assert.notEqual(checked.status, 0, `${when}: the merge lands a code revert`);
    assert.match(outputOf(checked), /must keep both sides, but [0-9a-f]{12} does not at functions\/src\/c\.js/, `${when}: ${outputOf(checked)}`);
  }
});

function refusesOursMerge(t, { atOriginTip }) {
  const repo = integrationRepo(t, "dev/build");
  const start = commitFiles(repo, "setup", { "functions/src/c.js": "module.exports = 1;\n" });
  git(repo, "checkout", "-q", "-b", "code-lane");
  const reviewed = commitFiles(repo, "code-lane", { "functions/src/c.js": "module.exports = 2;\n" });
  assert.equal(record(repo, `${start}..${reviewed}`).status, 0);
  git(repo, "checkout", "-q", "dev/build");
  git(repo, "merge", "-q", "--ff-only", "code-lane");
  if (atOriginTip) git(repo, "update-ref", "refs/remotes/origin/dev/build", reviewed);
  git(repo, "checkout", "-q", "-b", "docs-lane", start);
  commitFiles(repo, "docs-lane", { "docs/b.md": "b\n" });
  assert.equal(sh(repo, ...HOOKLESS, "merge", "-q", "-s", "ours", "-m", "merge dev/build into docs-lane", "dev/build").status, 0);
  const merge = git(repo, "rev-parse", "HEAD");
  assert.match(git(repo, "diff", "--name-only", reviewed, merge), /functions\/src\/c\.js/, "pushing docs-lane to dev/build reverts code-lane");
  for (const [when, checked] of Object.entries(checkBeforeAndAfterFastForward(repo, reviewed, "docs-lane"))) {
    assert.notEqual(checked.status, 0, `${when}: the merge drops code-lane: ${outputOf(checked)}`);
    assert.ok(outputOf(checked).includes(short(merge)), `${when}: ${outputOf(checked)}`);
  }
}

test("range mode refuses a lane that merges dev/build with -s ours and drops a receipted change", (t) => refusesOursMerge(t, { atOriginTip: false }));

// With dev/build at origin's tip, the lane merge has the graph of a pull of origin.
test("range mode refuses a lane that merges dev/build at origin's tip with -s ours", (t) => refusesOursMerge(t, { atOriginTip: true }));

// The lane is cut at the range start, origin's tip, while local dev/build already holds a receipted code-lane, and
// pre-push judges start..docs-lane for git push origin docs-lane:dev/build.
test("range mode refuses a lane cut at the range start that merges a dev/build ahead of origin with -s ours", (t) => {
  const shapes = {
    "a fast-forward landing": { landing: ["--ff-only"], docs: { "docs/b.md": "b\n" } },
    "a --no-ff landing": { landing: ["--no-ff", "-m", "merge code-lane"], docs: { "docs/b.md": "b\n" } },
    "a fast-forward landing and a conflicting docs file": { landing: ["--ff-only"], docs: { "docs/b.md": "b\n", "docs/d.md": "d from docs-lane\n" } },
  };
  const problems = [];
  for (const [how, { landing, docs }] of Object.entries(shapes)) {
    const repo = integrationRepo(t, "dev/build");
    const start = commitFiles(repo, "setup", { "functions/src/c.js": "module.exports = 1;\n", "docs/d.md": "d\n" });
    git(repo, "update-ref", "refs/remotes/origin/dev/build", start);
    git(repo, "checkout", "-q", "-b", "code-lane");
    const reviewed = commitFiles(repo, "code-lane", { "functions/src/c.js": "module.exports = 2;\n", "docs/d.md": "d from code-lane\n" });
    assert.equal(record(repo, `${start}..${reviewed}`).status, 0);
    git(repo, "checkout", "-q", "dev/build");
    assert.equal(sh(repo, ...HOOKLESS, "merge", "-q", ...landing, "code-lane").status, 0, how);
    git(repo, "checkout", "-q", "-b", "docs-lane", start);
    commitFiles(repo, "docs-lane", docs);
    assert.equal(sh(repo, ...HOOKLESS, "merge", "-q", "-s", "ours", "-m", "merge dev/build into docs-lane", "dev/build").status, 0, how);
    const merge = git(repo, "rev-parse", "HEAD");
    assert.match(git(repo, "diff", "--name-only", reviewed, merge), /functions\/src\/c\.js/, `${how}: pushing docs-lane to dev/build reverts code-lane`);
    for (const [when, devBuild] of Object.entries({ "dev/build ahead of origin": git(repo, "rev-parse", "dev/build"), "dev/build at origin": start, "dev/build at the merge": merge })) {
      git(repo, "update-ref", "refs/heads/dev/build", devBuild);
      const checked = checkRange(repo, `${start}..docs-lane`);
      if (checked.status === 0 || !outputOf(checked).includes(short(merge))) problems.push(`${how}, ${when}: exit ${checked.status}: ${outputOf(checked).trim()}`);
    }
  }
  assert.deepEqual(problems, []);
});

// A push to origin failed because origin moved, so the train is rebuilt on origin's new tip while local dev/build still
// holds the old train.
test("range mode accepts a train rebuilt on origin's tip while local dev/build holds the old train", (t) => {
  const repo = integrationRepo(t, "dev/build");
  const start = commitFiles(repo, "setup", { "functions/src/c.js": "module.exports = 1;\n", "docs/d.md": "d\n" });
  for (const [name, files] of [["code-lane", { "functions/src/c.js": "module.exports = 2;\n", "docs/d.md": "d from code-lane\n" }], ["docs-lane", { "docs/d.md": "d from docs-lane\n" }]]) {
    git(repo, "checkout", "-q", "-b", name, start);
    const head = commitFiles(repo, name, files);
    assert.equal(record(repo, `${start}..${head}`).status, 0);
  }
  // The second merge conflicts on docs/d.md and keeps both lanes' lines.
  const landBoth = () => {
    land(repo, "code-lane");
    assert.notEqual(sh(repo, ...HOOKLESS, "merge", "--no-ff", "-m", "merge docs-lane", "docs-lane").status, 0, "docs-lane conflicts");
    fs.writeFileSync(path.join(repo, "docs/d.md"), "d from code-lane\nd from docs-lane\n");
    git(repo, "add", "docs/d.md");
    assert.equal(sh(repo, ...HOOKLESS, "commit", "--no-edit").status, 0);
    return git(repo, "rev-parse", "HEAD");
  };
  git(repo, "checkout", "-q", "-b", "fix/old", start);
  const old = landBoth();
  git(repo, "checkout", "-q", "-b", "origin-tip", start);
  const tip = commitFiles(repo, "bot: weekly", { "docs/bot.md": "bot\n" });
  assert.equal(recordSelf(repo, `${start}..${tip}`).status, 0);
  git(repo, "update-ref", "refs/remotes/origin/dev/build", tip);
  git(repo, "checkout", "-q", "-b", "fix/new", tip);
  const rebuilt = landBoth();
  for (const [when, devBuild] of Object.entries({ "dev/build at the old train": old, "dev/build at the rebuilt train": rebuilt })) {
    git(repo, "update-ref", "refs/heads/dev/build", devBuild);
    const checked = checkRange(repo, `${tip}..fix/new`);
    assert.equal(checked.status, 0, `${when}: ${outputOf(checked)}`);
  }
});

// A non-fast-forward pull: origin/dev/build moved to tip while local dev/build made a docs commit of its own.
function pullRepo(t, { origin, originReceipt = "self", setup = { "docs/a.md": "a\n" }, local = { "docs/l.md": "l\n" } }) {
  const repo = integrationRepo(t, "dev/build");
  const start = commitFiles(repo, "setup", setup);
  git(repo, "checkout", "-q", "-b", "origin-tip");
  const tip = commitFiles(repo, "bot: weekly", origin);
  if (originReceipt) assert.equal((originReceipt === "self" ? recordSelf : record)(repo, `${start}..${tip}`).status, 0);
  git(repo, "checkout", "-q", "dev/build");
  commitFiles(repo, "local docs", local);
  git(repo, "update-ref", "refs/remotes/origin/dev/build", tip);
  return { repo, tip };
}

function pullMerge(repo, ...args) {
  const merged = sh(repo, ...HOOKLESS, "merge", ...args);
  assert.equal(merged.status, 0, outputOf(merged));
  return git(repo, "rev-parse", "HEAD");
}

// pre-push judges tip..merge: local dev/build is still at tip, or already at the pull merge.
function checkPull(repo, tip, merge, env = {}, flags = []) {
  git(repo, "checkout", "-q", "--detach");
  git(repo, "update-ref", "refs/heads/dev/build", tip);
  return Object.entries(checkBeforeAndAfterFastForward(repo, tip, merge, env, flags));
}

test("range mode accepts a pull of origin/dev/build that keeps both sides, with the puller's self receipt", (t) => {
  const { repo, tip } = pullRepo(t, { origin: { "docs/bot.md": "bot\n" } });
  const merge = pullMerge(repo, "--no-ff", "-m", "pull origin dev/build", tip);
  for (const [when, checked] of checkPull(repo, tip, merge)) assert.equal(checked.status, 0, `${when}: ${outputOf(checked)}`);
});

test("range mode refuses a pull of origin/dev/build that adds content of its own", (t) => {
  const { repo, tip } = pullRepo(t, { origin: { "docs/bot.md": "bot\n" } });
  pullMerge(repo, "--no-commit", "--no-ff", tip);
  fs.writeFileSync(path.join(repo, "docs/own.md"), "own\n");
  git(repo, "add", "-A");
  const merge = pullMerge(repo, "--continue");
  for (const [when, checked] of checkPull(repo, tip, merge)) {
    assert.notEqual(checked.status, 0, `${when}: the pull merge adds docs/own.md`);
    assert.match(outputOf(checked), /may not add content of its own/, `${when}: ${outputOf(checked)}`);
    assert.ok(outputOf(checked).includes("docs/own.md"), `${when}: ${outputOf(checked)}`);
  }
});

test("range mode refuses a pull of origin/dev/build that drops origin's change", (t) => {
  const drops = {
    "-s ours": (repo, tip) => pullMerge(repo, "-s", "ours", "-m", "pull origin dev/build", tip),
    "the local copy of a file": (repo, tip) => {
      pullMerge(repo, "--no-commit", "--no-ff", tip);
      git(repo, "checkout", "HEAD", "--", "docs/a.md");
      return pullMerge(repo, "--continue");
    },
  };
  for (const [how, drop] of Object.entries(drops)) {
    const { repo, tip } = pullRepo(t, { origin: { "docs/a.md": "a from origin\n" } });
    const merge = drop(repo, tip);
    assert.match(git(repo, "diff", "--name-only", tip, merge), /docs\/a\.md/, `${how}: pushing the pull reverts origin's docs/a.md`);
    for (const [when, checked] of checkPull(repo, tip, merge)) {
      assert.notEqual(checked.status, 0, `${how}, ${when}: ${outputOf(checked)}`);
      assert.match(outputOf(checked), /git's clean merge/, `${how}, ${when}: ${outputOf(checked)}`);
      assert.ok(outputOf(checked).includes(short(merge)), `${how}, ${when}: ${outputOf(checked)}`);
    }
  }
});

const FIVE_LINES = "one\ntwo\nthree\nfour\nfive\n";
const PAIRS = {
  clean: { origin: "ONE FROM ORIGIN\ntwo\nthree\nfour\nfive\n", local: "one\ntwo\nthree\nfour\nFIVE LOCAL\n" },
  conflict: { origin: "two\nthree\nfour\nfive\n", local: "one local\ntwo\nthree\nfour\nfive\n" },
};
const UNION_BY_ENV = { GIT_CONFIG_COUNT: "1", GIT_CONFIG_KEY_0: "merge.default", GIT_CONFIG_VALUE_0: "union" };
const UNION_CONFIG = "[merge]\n\tdefault = union\n";
const REAL_GIT = childProcess.execFileSync("sh", ["-c", "command -v git"], { encoding: "utf8" }).trim();

test("range mode refuses a pull that local merge config makes drop origin's change", (t) => {
  const infoAttributes = (repo, line) => fs.appendFileSync(path.join(repo, ".git/info/attributes"), `${line}\n`);
  const initDir = (repo, file, content) => {
    const dir = `${repo}-init`;
    t.after(() => fs.rmSync(dir, { recursive: true, force: true }));
    fs.mkdirSync(path.dirname(path.join(dir, file)), { recursive: true });
    fs.writeFileSync(path.join(dir, file), content);
    return dir;
  };
  const unionFile = (repo, name, content) => {
    const file = path.join(`${repo}-env`, name);
    t.after(() => fs.rmSync(`${repo}-env`, { recursive: true, force: true }));
    fs.mkdirSync(path.dirname(file), { recursive: true });
    fs.writeFileSync(file, content, { mode: 0o755 });
    return file;
  };
  // No env var moves the system gitattributes file, so a git on PATH stands in for one with "* merge=union" that GIT_ATTR_NOSYSTEM hides.
  const systemAttributesGit = (repo) => path.dirname(unionFile(repo, "bin/git", [
    "#!/bin/sh",
    'case " $* " in *" merge-tree "*) [ "${GIT_ATTR_NOSYSTEM:-}" = 1 ] || set -- -c merge.default=union "$@" ;; esac',
    `exec ${REAL_GIT} "$@"`,
    "",
  ].join("\n")));
  const unionAttributesTree = (repo) => {
    const blob = childProcess.spawnSync("git", ["hash-object", "-w", "--stdin"], { cwd: repo, input: "docs/a.md merge=union\n", encoding: "utf8", env: gitEnv() });
    return childProcess.spawnSync("git", ["mktree"], { cwd: repo, input: `100644 blob ${blob.stdout.trim()}\t.gitattributes\n`, encoding: "utf8", env: gitEnv() }).stdout.trim();
  };
  const shapes = {
    "a merge driver in .git/config and .git/info/attributes": ["clean", (repo) => {
      git(repo, "config", "merge.keep.driver", "true");
      infoAttributes(repo, "docs/a.md merge=keep");
      return {};
    }],
    "merge=union in .git/info/attributes": ["conflict", (repo) => (infoAttributes(repo, "docs/a.md merge=union"), {})],
    "merge.default=union in .git/config": ["conflict", (repo) => (git(repo, "config", "merge.default", "union"), {})],
    "merge.default=union from git -c": ["conflict", () => UNION_BY_ENV],
    "merge=union from a GIT_ATTR_SOURCE tree": ["conflict", (repo) => ({ GIT_ATTR_SOURCE: unionAttributesTree(repo) })],
    "merge=union in GIT_TEMPLATE_DIR info/attributes": ["conflict", (repo) => ({ ...UNION_BY_ENV, GIT_TEMPLATE_DIR: initDir(repo, "info/attributes", "* merge=union\n") })],
    "merge.default=union in a GIT_TEMPLATE_DIR config": ["conflict", (repo) => ({ ...UNION_BY_ENV, GIT_TEMPLATE_DIR: initDir(repo, "config", "[merge]\n\tdefault = union\n") })],
    "merge.default=union in GIT_CONFIG_GLOBAL": ["conflict", (repo) => ({ GIT_CONFIG_GLOBAL: unionFile(repo, "global", UNION_CONFIG) })],
    "merge.default=union in GIT_CONFIG_SYSTEM": ["conflict", (repo) => ({ GIT_CONFIG_SYSTEM: unionFile(repo, "system", UNION_CONFIG), GIT_CONFIG_NOSYSTEM: "" })],
    "merge=union in XDG_CONFIG_HOME/git/attributes": ["conflict", (repo) => ({ XDG_CONFIG_HOME: path.dirname(path.dirname(unionFile(repo, "xdg/git/attributes", "* merge=union\n"))) })],
    "merge=union in the system gitattributes": ["conflict", (repo) => ({ ...UNION_BY_ENV, PATH: `${systemAttributesGit(repo)}:${process.env.PATH}` })],
  };
  const problems = [];
  for (const [how, [pair, configure]] of Object.entries(shapes)) {
    const { repo, tip } = pullRepo(t, {
      setup: { "docs/a.md": FIVE_LINES },
      origin: { "docs/a.md": PAIRS[pair].origin, "docs/bot.md": "bot\n" },
      local: { "docs/a.md": PAIRS[pair].local },
    });
    const env = configure(repo);
    const merged = childProcess.spawnSync("git", [...HOOKLESS, "merge", "--no-ff", "-m", "pull origin dev/build", tip], { cwd: repo, encoding: "utf8", env: gitEnv(env) });
    assert.equal(merged.status, 0, `${how}: the configured merge completes: ${outputOf(merged)}`);
    const merge = git(repo, "rev-parse", "HEAD");
    assert.match(git(repo, "diff", "--name-only", tip, merge), /docs\/a\.md/, `${how}: pushing the pull reverts origin's docs/a.md`);
    for (const [when, checked] of checkPull(repo, tip, merge, env)) {
      const refusal = cleanMergeRefusal(merge);
      if (checked.status === 0 || !refusal.test(outputOf(checked))) problems.push(`${how}, ${when}: exit ${checked.status}: ${outputOf(checked).trim()}`);
    }
  }
  assert.deepEqual(problems, []);
});

test("range mode accepts a clean pull checked from a linked worktree or with the hook's git env", (t) => {
  const { repo, tip } = pullRepo(t, {
    setup: { "docs/a.md": FIVE_LINES },
    origin: { "docs/a.md": PAIRS.clean.origin, "docs/bot.md": "bot\n" },
    local: { "docs/a.md": PAIRS.clean.local },
  });
  const merge = pullMerge(repo, "--no-ff", "-m", "pull origin dev/build", tip);
  git(repo, "checkout", "-q", "--detach");
  git(repo, "update-ref", "refs/heads/dev/build", tip);
  const linked = `${repo}-linked`;
  t.after(() => fs.rmSync(linked, { recursive: true, force: true }));
  git(repo, "worktree", "add", "-q", "--detach", linked, merge);
  const gitDir = path.join(repo, ".git");
  const checks = {
    "a linked worktree": checkRange(repo, `${tip}..${merge}`, {}, linked),
    "GIT_DIR and GIT_INDEX_FILE exported": checkRange(repo, `${tip}..${merge}`, { GIT_DIR: gitDir, GIT_INDEX_FILE: path.join(gitDir, "index") }),
  };
  for (const [where, checked] of Object.entries(checks)) assert.equal(checked.status, 0, `${where}: ${outputOf(checked)}`);
});

test("range mode refuses a pull whose merged parent is only a local branch or tag named origin/dev/build", (t) => {
  for (const ref of ["refs/heads/origin/dev/build", "refs/tags/origin/dev/build"]) {
    const { repo, tip } = pullRepo(t, { origin: { "docs/bot.md": "bot\n" } });
    git(repo, "update-ref", "-d", "refs/remotes/origin/dev/build");
    git(repo, "update-ref", ref, tip);
    const merge = pullMerge(repo, "--no-ff", "-m", "pull origin dev/build", tip);
    for (const [when, checked] of checkPull(repo, tip, merge)) {
      assert.notEqual(checked.status, 0, `${ref}, ${when}: only refs/remotes/origin/dev/build names origin's tip`);
      assert.ok(outputOf(checked).includes(short(merge)), `${ref}, ${when}: ${outputOf(checked)}`);
    }
  }
});

test("range mode refuses a pull whose origin tip no receipt covers", (t) => {
  const { repo, tip } = pullRepo(t, { origin: { "functions/src/c.js": "module.exports = 2;\n" }, originReceipt: null });
  // Another lane's independent receipt, so the store is not empty and only the merged-parent cover rule refuses.
  git(repo, "checkout", "-q", "-b", "other-lane", `${tip}~1`);
  const other = commitFiles(repo, "other-lane", { "docs/o.md": "o\n" });
  assert.equal(record(repo, `${tip}~1..${other}`).status, 0);
  git(repo, "checkout", "-q", "dev/build");
  const merge = pullMerge(repo, "--no-ff", "-m", "pull origin dev/build", tip);
  for (const [when, checked] of checkPull(repo, tip, merge)) {
    assert.notEqual(checked.status, 0, `${when}: origin/dev/build is a local ref and vouches for nothing`);
    assert.ok(outputOf(checked).includes(short(merge)), `${when}: ${outputOf(checked)}`);
  }
});

test("verify without --range-base gives a lane's merge of origin's tip the lane verdict", (t) => {
  const repo = integrationRepo(t, "dev/build");
  const start = commitFiles(repo, "setup", { "functions/src/c.js": "module.exports = 1;\n" });
  git(repo, "checkout", "-q", "-b", "lane-x");
  const reviewed = commitFiles(repo, "lane-x", { "functions/src/x.js": "module.exports = 'x';\n" });
  assert.equal(record(repo, `${start}..${reviewed}`).status, 0);
  git(repo, "checkout", "-q", "dev/build");
  git(repo, "merge", "-q", "--ff-only", "lane-x");
  git(repo, "update-ref", "refs/remotes/origin/dev/build", reviewed);
  git(repo, "checkout", "-q", "-b", "lane-l", start);
  const unreviewed = commitFiles(repo, "lane-l", { "functions/src/l.js": "module.exports = require('./x');\n" });
  const merge = pullMerge(repo, "--no-ff", "-m", "merge dev/build into lane-l", "dev/build");
  for (const args of [[merge], ["--base", unreviewed, merge]]) {
    const verified = run(repo, ["verify", ...args]);
    assert.notEqual(verified.status, 0, `verify ${args.join(" ")}: lane-l's code has no receipt: ${outputOf(verified)}`);
    assert.ok(outputOf(verified).includes(merge), `verify ${args.join(" ")}: ${outputOf(verified)}`);
  }
});

test("range mode refuses a criss-cross pull with the clean-merge message", (t) => {
  const repo = integrationRepo(t, "dev/build");
  const start = commitFiles(repo, "setup", { "docs/a.md": "a\n" });
  git(repo, "checkout", "-q", "-b", "origin-tip");
  const o1 = commitFiles(repo, "o1", { "docs/o1.md": "o1\n" });
  git(repo, "checkout", "-q", "dev/build");
  const l1 = commitFiles(repo, "l1", { "docs/l1.md": "l1\n" });
  git(repo, "checkout", "-q", "origin-tip");
  pullMerge(repo, "--no-ff", "-m", "origin merges l1", l1);
  const tip = commitFiles(repo, "bot: weekly", { "docs/bot.md": "bot\n" });
  assert.equal(recordSelf(repo, `${start}..${tip}`).status, 0);
  git(repo, "checkout", "-q", "dev/build");
  pullMerge(repo, "--no-ff", "-m", "local merges o1", o1);
  commitFiles(repo, "l2", { "docs/l2.md": "l2\n" });
  git(repo, "update-ref", "refs/remotes/origin/dev/build", tip);
  assert.equal(git(repo, "merge-base", "--all", "HEAD", tip).split("\n").length, 2, "the pull has two merge bases");
  const merge = pullMerge(repo, "--no-ff", "-m", "pull origin dev/build", tip);
  const refusal = cleanMergeRefusal(merge);
  for (const [when, checked] of checkPull(repo, tip, merge, {}, ["--explain"])) {
    assert.notEqual(checked.status, 0, `${when}: ${outputOf(checked)}`);
    assert.match(outputOf(checked), refusal, when);
  }
});

test("range mode judges the commit that lands, not the one a replace ref shows", (t) => {
  const problems = [];
  const refused = (how, checked, pattern) => {
    if (checked.status === 0 || !pattern.test(outputOf(checked))) problems.push(`${how}: exit ${checked.status}: ${outputOf(checked).trim()}`);
  };
  {
    const { repo, tip } = pullRepo(t, { origin: { "docs/a.md": "a from origin\n", "docs/bot.md": "bot\n" } });
    const local = git(repo, "rev-parse", "HEAD");
    const merge = pullMerge(repo, "-s", "ours", "-m", "pull origin dev/build", tip);
    const clean = git(repo, "merge-tree", "--write-tree", local, tip);
    git(repo, "replace", merge, git(repo, "commit-tree", clean, "-p", local, "-p", tip, "-m", "pull origin dev/build"));
    const refusal = cleanMergeRefusal(merge);
    for (const [when, checked] of checkPull(repo, tip, merge)) refused(`-s ours pull shown as git's merge, ${when}`, checked, refusal);
  }
  {
    const repo = integrationRepo(t, "dev/build");
    const start = commitFiles(repo, "setup", { "functions/src/c.js": "module.exports = 1;\n" });
    git(repo, "checkout", "-q", "-b", "lane-ok");
    const ok = commitFiles(repo, "lane-ok", { "functions/src/ok.js": "module.exports = 'ok';\n" });
    assert.equal(record(repo, `${start}..${ok}`).status, 0);
    git(repo, "checkout", "-q", "-b", "lane-bad", start);
    commitFiles(repo, "lane-bad", { "functions/src/bad.js": "module.exports = 'unreviewed';\n" });
    git(repo, "checkout", "-q", "dev/build");
    const merge = pullMerge(repo, "--no-ff", "-m", "merge lane-bad", "lane-bad");
    const okTree = git(repo, "merge-tree", "--write-tree", start, ok);
    git(repo, "replace", merge, git(repo, "commit-tree", okTree, "-p", start, "-p", ok, "-m", "merge lane-ok"));
    git(repo, "checkout", "-q", "--detach");
    git(repo, "update-ref", "refs/heads/dev/build", start);
    const refusal = new RegExp(short(merge));
    for (const [when, checked] of Object.entries(checkBeforeAndAfterFastForward(repo, start, merge))) refused(`unreceipted lane merge shown as a receipted one, ${when}`, checked, refusal);
    refused("the same merge through review-receipt.sh verify, as the hooks call it", run(repo, ["verify", "--base", start, "--range-base", start, merge]), refusal);
  }
  assert.deepEqual(problems, []);
});

test("range mode refuses a shallow clone cut at the merge base, for a clean pull and a -s ours pull", (t) => {
  // The reports lane's fail-closed SHALLOW guard wins over the earlier rct expectation that a shallow clone still
  // judged a pull: a cut hides the landings under it, so no range check in a shallow clone is trusted.
  const problems = [];
  const pulls = { "a clean pull": ["--no-ff"], "a -s ours pull": ["-s", "ours"] };
  for (const [how, args] of Object.entries(pulls)) {
    const { repo, tip } = pullRepo(t, { origin: { "docs/a.md": "a from origin\n", "docs/bot.md": "bot\n" } });
    const merge = pullMerge(repo, ...args, "-m", "pull origin dev/build", tip);
    const clone = `${repo}-shallow`;
    t.after(() => fs.rmSync(clone, { recursive: true, force: true }));
    git(path.dirname(repo), "clone", "-q", "--no-local", "--depth", "3", "--single-branch", "--branch", "dev/build", `file://${repo}`, clone);
    assert.equal(fs.readFileSync(path.join(clone, ".git/shallow"), "utf8").trim(), git(repo, "merge-base", `${merge}^1`, tip), `${how}: the clone stops at the merge base`);
    git(clone, "update-ref", "refs/remotes/origin/dev/build", tip);
    for (const [when, checked] of checkPull(clone, tip, merge, { PARENTODO_REVIEW_RECEIPTS_DIR: receiptDir(repo) })) {
      const verdict = checked.status !== 0 && /SHALLOW: /.test(outputOf(checked));
      if (!verdict) problems.push(`${how}, ${when}: exit ${checked.status}: ${outputOf(checked).trim()}`);
    }
  }
  assert.deepEqual(problems, []);
});

// check-review-receipts.sh runs clean_env, which drops a caller's PATH, so a shim reaches the merge check only through the
// tool itself. A mktemp that fails, or a git that refuses init after it, leaves the merge check unable to start; the tool
// reports that as a check that could not run and refuses, rather than verdicting the merge.
function mergeCheckShim(t, repo, name, body) {
  const outside = `${repo}-${name}`;
  t.after(() => fs.rmSync(outside, { recursive: true, force: true }));
  const bin = path.join(outside, "bin");
  fs.mkdirSync(bin, { recursive: true });
  fs.writeFileSync(path.join(bin, name), `#!/bin/sh\n${body}`, { mode: 0o755 });
  return { bin, outside };
}
const refusingInit = () => ["git", `[ "$1" = init ] && { echo 'git: init refused by the fixture' >&2; exit 128; }\nexec /usr/bin/git "$@"\n`];

test("range mode refuses a pull whose merge check cannot run, and says the check could not run", (t) => {
  const { repo, tip } = pullRepo(t, { origin: { "docs/bot.md": "bot\n" } });
  const merge = pullMerge(repo, "--no-ff", "-m", "pull origin dev/build", tip);
  for (const [name, body] of [["mktemp", "echo 'mktemp: mkdtemp failed' >&2\nexit 1\n"], refusingInit()]) {
    const { bin } = mergeCheckShim(t, repo, name, body);
    const checked = run(repo, ["verify", "--base", `${merge}^1`, "--range-base", tip, merge], { PATH: `${bin}:${process.env.PATH}` });
    assert.notEqual(checked.status, 0, `${name}: ${outputOf(checked)}`);
    assert.match(outputOf(checked), /could not run git's merge/, name);
    assert.doesNotMatch(outputOf(checked), /drops or changes a side|redo the pull/, name);
  }
});

test("the merge check never removes a scratch dir it did not make", (t) => {
  const { repo, tip } = pullRepo(t, { origin: { "docs/bot.md": "bot\n" } });
  const merge = pullMerge(repo, "--no-ff", "-m", "pull origin dev/build", tip);
  const { bin, outside } = mergeCheckShim(t, repo, "mktemp", "echo 'mktemp: nope' >&2\nexit 1\n");
  const victim = path.join(outside, "victim");
  fs.mkdirSync(victim, { recursive: true });
  fs.writeFileSync(path.join(victim, "keep.txt"), "keep\n");
  const checked = run(repo, ["verify", "--base", `${merge}^1`, "--range-base", tip, merge], { PATH: `${bin}:${process.env.PATH}`, scratch: victim });
  assert.notEqual(checked.status, 0, outputOf(checked));
  assert.ok(fs.existsSync(path.join(victim, "keep.txt")), "an inherited $scratch was deleted");
});

test("verify refuses --range-base without --base", (t) => {
  const repo = integrationRepo(t, "dev/build");
  const head = git(repo, "rev-parse", "HEAD");
  const verified = run(repo, ["verify", "--range-base", head, head]);
  assert.notEqual(verified.status, 0);
  assert.match(verified.stderr, /--range-base needs --base/);
});
