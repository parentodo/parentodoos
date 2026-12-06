const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const test = require("node:test");
const { ZERO, hookTree, env, repoWithRemote, output } = require("./git-hooks.fixture.js");

const withoutMarker = { ...env };
delete withoutMarker.PARENTODO_LANDING;

// A clone on dev/build with a pushed seed commit and the real hooks armed after setup. bare() runs git as an agent does,
// without the landing marker; fx.git runs it with the marker, as the landing tool does.
function armed(t, setup = () => {}) {
  const tree = hookTree(t);
  const fx = repoWithRemote(t);
  const seed = fx.ok("rev-parse", "HEAD");
  const result = setup(fx);
  fx.ok("config", "core.hooksPath", tree.hooks);
  const bare = (...args) => spawnSync("git", args, { cwd: fx.repo, encoding: "utf8", env: withoutMarker });
  const rev = (name) => fx.ok("rev-parse", name);
  return { ...fx, tree, bare, rev, seed, result };
}

// A commit on fix/lane, with dev/build checked out again.
function addLane({ ok, commit }) {
  ok("checkout", "-q", "-b", "fix/lane");
  const head = commit("lane.txt", "lane\n", "fix(lane): a");
  ok("checkout", "-q", "dev/build");
  return head;
}

// The remote dev/build is one commit ahead of the local one, and the clone has a remote named origin that has not been fetched.
function remoteAhead(fx) {
  const head = addLane(fx);
  fx.ok("push", "-q", "fixture", "fix/lane:dev/build");
  fx.ok("remote", "add", "origin", path.join(fx.repo, "..", "origin.git"));
  return head;
}

function assertRefused(result, branch, from, to) {
  assert.notEqual(result.status, 0, output(result));
  assert.match(result.stderr, new RegExp(`LEAD-BRANCH-MOVE: this (moves|deletes) the local branch ${branch} by hand .*${from.slice(0, 7)}.*at refs/heads/${branch}\\.\n`));
  if (to) assert.match(result.stderr, new RegExp(`from ${from.slice(0, 7)} to ${to.slice(0, 7)}`));
  assert.match(result.stderr, /\nFix: land dev\/build with scripts\/verify\/land-ff\.sh <head>.*PARENTODO_LANDING=1.*git reset --keep HEAD\^.*git fetch origin.*origin\/dev\/build.*Do not use --no-verify\./);
}

test("a git merge --ff-only of a lane onto dev/build is refused without the landing marker, and dev/build stays", (t) => {
  const { bare, rev, seed, result: lane } = armed(t, addLane);
  const merged = bare("merge", "--ff-only", "fix/lane");
  assertRefused(merged, "dev/build", seed, lane);
  assert.equal(rev("dev/build"), seed);
});

test("the same git merge --ff-only with PARENTODO_LANDING=1 lands the lane", (t) => {
  const { git, rev, result: lane } = armed(t, addLane);
  const merged = git("merge", "--ff-only", "fix/lane");
  assert.equal(merged.status, 0, output(merged));
  assert.equal(rev("dev/build"), lane);
});

test("git branch -f dev/build <lane> is refused without the landing marker", (t) => {
  const { bare, rev, seed, result: lane } = armed(t, (fx) => {
    const head = addLane(fx);
    fx.ok("checkout", "-q", "fix/lane");
    return head;
  });
  const moved = bare("branch", "-f", "dev/build", lane);
  assertRefused(moved, "dev/build", seed, lane);
  assert.equal(rev("dev/build"), seed);
});

test("a forward git update-ref of main is refused without the landing marker", (t) => {
  const { bare, rev, seed, result: lane } = armed(t, (fx) => {
    fx.ok("branch", "main");
    return addLane(fx);
  });
  const moved = bare("update-ref", "refs/heads/main", lane);
  assertRefused(moved, "main", seed, lane);
  assert.equal(rev("main"), seed);
});

// APFS ignores case, so these spellings write the file of main and dev/build, or shadow a packed main.
test("a spelling of main or dev/build in another case is refused as the branch itself", (t) => {
  const { ok, bare, rev, seed, result: lane } = armed(t, (fx) => {
    fx.ok("branch", "main");
    return addLane(fx);
  });
  assertRefused(bare("update-ref", "refs/heads/Main", lane), "main", seed, lane);
  assertRefused(bare("update-ref", "refs/heads/DEV/build", lane), "dev/build", seed, lane);
  ok("pack-refs", "--all");
  assertRefused(bare("branch", "-f", "Main", lane), "main", seed, lane);
  assert.deepEqual([rev("main"), rev("dev/build")], [seed, seed]);
});

test("deleting main is refused without the landing marker and done with it", (t) => {
  const { git, bare, rev, seed } = armed(t, (fx) => fx.ok("branch", "main"));
  const refused = bare("update-ref", "-d", "refs/heads/main");
  assertRefused(refused, "main", seed, null);
  assert.match(refused.stderr, /this deletes the local branch main by hand/);
  assert.equal(rev("main"), seed);
  const deleted = git("update-ref", "-d", "refs/heads/main");
  assert.equal(deleted.status, 0, output(deleted));
  assert.notEqual(git("rev-parse", "--verify", "--quiet", "refs/heads/main").status, 0);
});

test("deleting a packed main is refused too: only the prune of pack-refs may delete a ref the packed-refs file holds", (t) => {
  const { repo, bare, rev, seed } = armed(t, (fx) => {
    fx.ok("branch", "main");
    fx.ok("pack-refs", "--all");
  });
  assert.match(fs.readFileSync(path.join(repo, ".git", "packed-refs"), "utf8"), /refs\/heads\/main/);
  const refused = bare("update-ref", "-d", "refs/heads/main");
  assertRefused(refused, "main", seed, null);
  assert.equal(rev("main"), seed);
});

test("git reset --keep HEAD^ on dev/build rewinds it without the landing marker", (t) => {
  const { bare, rev, seed } = armed(t, ({ commitNoHooks }) => commitNoHooks("a.txt", "a\n", "chore: a"));
  const reset = bare("reset", "--keep", "HEAD^");
  assert.equal(reset.status, 0, output(reset));
  assert.equal(rev("dev/build"), seed);
});

test("git pull --ff-only origin dev/build syncs dev/build to the remote without the landing marker", (t) => {
  const { bare, rev, result: lane } = armed(t, remoteAhead);
  const pulled = bare("pull", "--ff-only", "origin", "dev/build");
  assert.equal(pulled.status, 0, output(pulled));
  assert.equal(rev("dev/build"), lane);
});

test("git fetch origin dev/build:dev/build from a lane checkout syncs dev/build, the same transaction sets origin/dev/build", (t) => {
  const { bare, rev, result: lane } = armed(t, (fx) => {
    const head = remoteAhead(fx);
    fx.ok("checkout", "-q", "fix/lane");
    return head;
  });
  const fetched = bare("fetch", "origin", "dev/build:dev/build");
  assert.equal(fetched.status, 0, output(fetched));
  assert.equal(rev("dev/build"), lane);
  assert.equal(rev("origin/dev/build"), lane);
});

test("git fetch origin dev/build:dev/build syncs dev/build when origin/dev/build is a fetch behind", (t) => {
  const { bare, rev, seed, result: lane } = armed(t, (fx) => {
    fx.ok("remote", "add", "origin", path.join(fx.repo, "..", "origin.git"));
    fx.ok("fetch", "-q", "origin");
    const head = addLane(fx);
    fx.ok("push", "-q", "fixture", "fix/lane:dev/build");
    fx.ok("checkout", "-q", "fix/lane");
    return head;
  });
  assert.equal(rev("origin/dev/build"), seed);
  const fetched = bare("fetch", "origin", "dev/build:dev/build");
  assert.equal(fetched.status, 0, output(fetched));
  assert.equal(rev("dev/build"), lane);
  assert.equal(rev("origin/dev/build"), lane);
});

test("a fetch refspec that writes another branch into dev/build is refused, from origin and from the clone itself", (t) => {
  const { bare, rev, seed, result: lane } = armed(t, (fx) => {
    const head = addLane(fx);
    fx.ok("push", "-q", "fixture", "fix/lane");
    fx.ok("remote", "add", "origin", path.join(fx.repo, "..", "origin.git"));
    fx.ok("checkout", "-q", "fix/lane");
    return head;
  });
  assertRefused(bare("fetch", "origin", "fix/lane:dev/build"), "dev/build", seed, lane);
  assertRefused(bare("fetch", ".", "fix/lane:dev/build"), "dev/build", seed, lane);
  assert.equal(rev("dev/build"), seed);
});

test("a git -c or GIT_CONFIG_COUNT that points origin at another repository does not make a lane the tip of origin", (t) => {
  const { repo, bare, rev, seed, result: lane } = armed(t, (fx) => {
    fx.ok("remote", "add", "origin", path.join(fx.repo, "..", "origin.git"));
    const head = addLane(fx);
    const fake = path.join(fx.repo, "..", "fake.git");
    fx.ok("init", "-q", "--bare", fake);
    fx.ok("push", "-q", fake, "fix/lane:refs/heads/dev/build");
    return head;
  });
  const fake = path.join(repo, "..", "fake.git");
  const origin = path.join(repo, "..", "origin.git");
  assertRefused(bare("-c", `url.${fake}.insteadOf=${origin}`, "merge", "--ff-only", "fix/lane"), "dev/build", seed, lane);
  const env = { ...withoutMarker, GIT_CONFIG_COUNT: "1", GIT_CONFIG_KEY_0: `url.${fake}.insteadOf`, GIT_CONFIG_VALUE_0: origin };
  assertRefused(spawnSync("git", ["update-ref", "refs/heads/dev/build", lane], { cwd: repo, encoding: "utf8", env }), "dev/build", seed, lane);
  assert.equal(rev("dev/build"), seed);
});

test("one git update-ref --stdin that moves dev/build and origin/dev/build to a lane is refused", (t) => {
  const { tree, repo, rev, seed, result: lane } = armed(t, (fx) => {
    fx.ok("remote", "add", "origin", path.join(fx.repo, "..", "origin.git"));
    fx.ok("fetch", "-q", "origin");
    return addLane(fx);
  });
  const input = `update refs/heads/dev/build ${lane}\nupdate refs/remotes/origin/dev/build ${lane}\n`;
  const moved = spawnSync("git", ["update-ref", "--stdin"], { cwd: repo, encoding: "utf8", env: withoutMarker, input });
  assertRefused(moved, "dev/build", seed, lane);
  assert.deepEqual([rev("dev/build"), rev("origin/dev/build")], [seed, seed]);
});

test("git branch -f on a lane branch is not guarded", (t) => {
  const { bare, rev, seed } = armed(t, addLane);
  const moved = bare("branch", "-f", "fix/lane", seed);
  assert.equal(moved.status, 0, output(moved));
  assert.doesNotMatch(output(moved), /LEAD-BRANCH-MOVE/);
  assert.equal(rev("fix/lane"), seed);
});

test("git pack-refs --all and git gc leave dev/build alone without the landing marker", (t) => {
  const { bare, rev, seed } = armed(t);
  for (const args of [["pack-refs", "--all"], ["gc", "--prune=now", "--quiet"]]) {
    const result = bare(...args);
    assert.equal(result.status, 0, `${args.join(" ")}: ${output(result)}`);
    assert.doesNotMatch(output(result), /LEAD-BRANCH-MOVE/);
  }
  assert.equal(rev("dev/build"), seed);
});

// Only the prepared state may refuse: the ref has moved already when git runs committed or aborted.
for (const state of ["committed", "aborted"]) {
  test(`the hook allows in state ${state} a line it refuses in state prepared`, (t) => {
    const { tree, repo, seed, result: lane } = armed(t, addLane);
    const hook = path.join(tree.hooks, "reference-transaction");
    const run = (name) => spawnSync(hook, [name], { cwd: repo, encoding: "utf8", env: withoutMarker, input: `${seed} ${lane} refs/heads/dev/build\n` });
    assert.equal(run("prepared").status, 1);
    const result = run(state);
    assert.equal(result.status, 0, output(result));
    assert.equal(result.stderr, "");
  });
}

test("a first commit in a sha256 repository is a creation, and a forward move of main there is still refused", (t) => {
  const tree = hookTree(t);
  const only = fs.mkdtempSync(path.join(os.tmpdir(), "parentodo-ref-hook-"));
  t.after(() => fs.rmSync(only, { recursive: true, force: true }));
  fs.symlinkSync(path.join(tree.hooks, "reference-transaction"), path.join(only, "reference-transaction"));
  const repo = path.join(only, "repo");
  const git = (...args) => spawnSync("git", args, { cwd: repo, encoding: "utf8", env: withoutMarker });
  const init = spawnSync("git", ["init", "-q", "--object-format=sha256", "-b", "dev/build", repo], { encoding: "utf8", env: withoutMarker });
  assert.equal(init.status, 0, output(init));
  assert.equal(git("config", "core.hooksPath", only).status, 0);
  fs.writeFileSync(path.join(repo, "a.txt"), "a\n");
  assert.equal(git("add", "-A").status, 0);
  const first = git("commit", "-q", "-m", "chore: a");
  assert.equal(first.status, 0, output(first));
  const head = git("rev-parse", "HEAD").stdout.trim();
  assert.equal(head.length, 64);
  assert.equal(git("branch", "main").status, 0);
  assert.equal(git("checkout", "-q", "-b", "fix/lane").status, 0);
  fs.writeFileSync(path.join(repo, "b.txt"), "b\n");
  assert.equal(git("add", "-A").status, 0);
  assert.equal(git("commit", "-q", "-m", "fix(lane): b").status, 0);
  const lane = git("rev-parse", "HEAD").stdout.trim();
  const moved = git("update-ref", "refs/heads/main", lane);
  assertRefused(moved, "main", head, lane);
  assert.equal(git("rev-parse", "main").stdout.trim(), head);
});

test("the hook calls no git when the transaction holds no dev/build or main", (t) => {
  const { tree, repo } = armed(t);
  const lines = [`${ZERO} ${"1".repeat(40)} refs/heads/fix/lane`, `${"1".repeat(40)} ${"2".repeat(40)} refs/heads/fix/lane`, `${ZERO} ${"2".repeat(40)} refs/tags/v1`, `${ZERO} ${"2".repeat(40)} refs/remotes/origin/dev/build`];
  const result = spawnSync(path.join(tree.hooks, "reference-transaction"), ["prepared"], { cwd: repo, encoding: "utf8", env: { ...withoutMarker, PATH: "/var/empty" }, input: lines.join("\n") + "\n" });
  assert.equal(result.status, 0, output(result));
  assert.equal(result.stderr, "");
});
