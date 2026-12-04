const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { spawn, spawnSync } = require("node:child_process");
const test = require("node:test");
const { scriptsRoot, ZERO, PUSH_STD, prePushArgv, prePush, bodyFile, hookTree, env, repoWithRemote, checkedLine, markChecked, output, armedRepo, push } = require("./git-hooks.fixture.js");
const { record: recordReceipt } = require("../review/review-receipt.fixture.js");

// --- commit-msg ---
function commitMsg(t, subject, prepare = () => {}) {
  const { repo, git, ok } = armedRepo(t);
  ok("config", "--unset", "core.hooksPath");
  prepare({ repo, git });
  fs.writeFileSync(path.join(repo, ".git", "COMMIT_EDITMSG"), `${subject}\n\nbody\n`);
  return spawnSync("bash", ["scripts/build/git-hooks/commit-msg", ".git/COMMIT_EDITMSG"], { cwd: repo, encoding: "utf8", env });
}

// Real subjects from dev/build that the dead .githooks/commit-msg never saw: 74ebc9a7 and f83bdd19.
// "Merge branch ..." typed by hand on a plain commit: the hook skips real merges before this check runs, so the subject
// only ever reaches the check on a commit that is not a merge.
for (const subject of ["Fix guide creation and manual TestFlight deployment", "Test that verify-onboarding keeps its simulator booted on exit (red)", "fixup! Added a thing", "Merge branch 'lane' into dev/build"]) {
  test(`commit-msg refuses "${subject}" and shows the form to use`, (t) => {
    const result = commitMsg(t, subject);
    assert.equal(result.status, 1);
    assert.match(result.stderr, /COMMIT-MSG: the first line ".*" is not in the form type\(scope\): description at COMMIT_EDITMSG:1\. Fix: commit again with a first line like/);
  });
}

for (const subject of ["fix(ios): keep the Todo row in place", "docs: update service overview", "build(lib): decide whether the unit pass may skip the render suites", 'Revert "fix(ios): keep the Todo row in place"',
  // git commit --fixup and --squash write these; the first review of the hook found them refused.
  "fixup! fix(ios): keep the Todo row in place", "squash! docs: update service overview"]) {
  test(`commit-msg accepts "${subject}"`, (t) => {
    const result = commitMsg(t, subject);
    assert.equal(result.status, 0, result.stderr);
  });
}

test("commit-msg names the scope rule when the scope has an uppercase letter or a slash", (t) => {
  for (const subject of ["fix(iOS): keep the Todo row in place", "fix(dev/build): move the pin"]) {
    const result = commitMsg(t, subject);
    assert.equal(result.status, 1, subject);
    assert.match(result.stderr, /when present it holds only lowercase letters, digits and dashes, like \(ios\) or \(fn-fp\)/);
  }
});

test("git merge with its own Merge subject passes the armed commit-msg hook", (t) => {
  const { wt, inWt } = armedRepo(t);
  assert.equal(inWt("checkout", "-q", "-b", "docs/topic").status, 0);
  fs.writeFileSync(path.join(wt, "data/b.txt"), "clean\n");
  inWt("add", "-A");
  const topic = inWt("commit", "-q", "-m", "docs: b");
  assert.equal(topic.status, 0, output(topic));
  inWt("checkout", "-q", "fix/lane");
  // Only commit-msg is under test: without pre-merge-commit the receipt gate stays out of this merge.
  fs.rmSync(path.join(wt, "scripts/build/git-hooks/pre-merge-commit"));
  const merged = inWt("merge", "--no-ff", "--no-edit", "docs/topic");
  assert.equal(merged.status, 0, output(merged));
  assert.match(inWt("log", "-1", "--format=%s").stdout, /^Merge branch 'docs\/topic' into fix\/lane/);
});

test("commit-msg leaves the message of a merge in progress alone, whatever its first line", (t) => {
  const result = commitMsg(t, "merge lane", ({ repo, git }) => {
    git("checkout", "-q", "-b", "topic");
    fs.writeFileSync(path.join(repo, "a.txt"), "a\n");
    git("add", "-A");
    git("commit", "-q", "-m", "docs: a");
    git("checkout", "-q", "dev/build");
    git("merge", "-q", "--no-ff", "--no-commit", "topic");
  });
  assert.equal(result.status, 0, result.stderr);
});

// --- pre-push ---

// A fast-forward merge makes no merge commit, so pre-merge-commit never ran for it: on 2026-11-12 four lanes
// reached dev/build unreviewed that way and all four were blocked in review afterwards (audit W1-3).
test("pre-push refuses dev/build when a lane was fast-forwarded onto it without a receipt", (t) => {
  const { result, git } = push(t, ({ ok, commit }) => {
    ok("checkout", "-q", "-b", "lane");
    commit("functions/src/a.js", "module.exports = 1;\n", "feat(functions): a");
    ok("checkout", "-q", "dev/build");
    ok("merge", "-q", "--ff-only", "lane");
    return ["dev/build"];
  });
  assert.notEqual(result.status, 0);
  assert.match(output(result), /feat\(functions\): a/);
  assert.match(output(result), /PUSH-RECEIPT: .* go to dev\/build without an APPROVE review receipt.*\nFix: push your own branch .* gh pr create --base dev\/build/);
  assert.match(output(result), /PARENTODO_REVIEW_RECEIPTS_DIR/);
  assert.equal(git("rev-parse", "fixture/dev/build").stdout.trim(), git("rev-parse", "dev/build~1").stdout.trim(), "the remote did not move");
});

test("pre-push refuses a lane branch pushed straight onto the remote dev/build", (t) => {
  const { result } = push(t, ({ ok, commit }) => {
    ok("checkout", "-q", "-b", "lane");
    commit("functions/src/a.js", "module.exports = 1;\n", "feat(functions): a");
    return ["lane:dev/build"];
  });
  assert.notEqual(result.status, 0);
  assert.match(output(result), /PUSH-RECEIPT/);
});

// A lane push ran every check with --all, the functions suite among them, whatever it changed (owner order of 2026-11-25).
// The base of a range is a tree a push of this clone checked: until one is recorded, a lane gets every check once.
test("pre-push checks a lane branch once, against the tree its remote ref or the remote dev/build has, when a push here checked that tree", (t) => {
  const { result, ranModes, ok, commit, git, repo } = push(t, ({ ok, commit }) => {
    ok("checkout", "-q", "-b", "fix/lane");
    for (const name of ["a", "b", "c"]) commit(`functions/src/${name}.js`, "module.exports = 1;\n", `feat(functions): ${name}`);
    // The orphan keeps scripts/: a pushed commit whose scripts differ from the working copy gets every check.
    ok("checkout", "-q", "--orphan", "solo"), ok("rm", "-qf", "README.md");
    commit("docs/b.md", "b\n", "docs: b");
    ok("checkout", "-q", "fix/lane");
    return ["fix/lane"];
  });
  assert.equal(result.status, 0, output(result));
  const devBuild = ok("rev-parse", "dev/build");
  assert.deepEqual(ranModes(), [`--commit ${ok("rev-parse", "fix/lane")}`]);
  assert.match(output(result), /every check on the whole tree, because no push of this clone checked the tree of fixture\/dev\/build/);
  assert.equal(fs.readFileSync(path.join(repo, ".git/parentodo-checked-trees"), "utf8"), checkedLine(git, "fix/lane") + "\n");
  const second = commit("docs/a.md", "a\n", "docs: a");
  assert.match(output(git("push", "fixture", "fix/lane")), /once against the tree of [0-9a-f]{12} \(the commit refs\/heads\/fix\/lane has on fixture now\): 1 changed files/);
  markChecked(repo, git, "dev/build");
  assert.match(output(git("push", "fixture", "solo")), /once against the tree of [0-9a-f]{12} \(fixture\/dev\/build, for a new ref\)/);
  // Moved back to an older commit: compared with the tip it replaces, never the empty range from the tip to itself.
  ok("push", "-q", "-f", "fixture", "fix/lane~1:refs/heads/fix/lane");
  const pushes = () => ranModes().filter((mode) => /^--(range|commit) /.test(mode)).slice(1);
  assert.deepEqual(pushes(), [`--range ${ok("rev-parse", "fix/lane~1")} ${second}`, `--range ${devBuild} ${ok("rev-parse", "solo")}`, `--range ${second} ${ok("rev-parse", "fix/lane~1")}`]);
});

test("pre-push runs a range in a short check slot and every check on the whole tree in a long one", (t) => {
  const { hooks } = hookTree(t);
  const { repo, git, ok, commit } = repoWithRemote(t);
  const remoteTip = ok("rev-parse", "dev/build");
  markChecked(repo, git, "dev/build");
  const head = commit("docs/a.md", "a\n", "docs: a");
  const pool = fs.mkdtempSync(path.join(os.tmpdir(), "parentodo-hooks-classes-"));
  t.after(() => fs.rmSync(pool, { recursive: true, force: true }));
  const run = (input) => prePush(hooks, repo, input, path.join(repo, "..", "origin.git"), { ...env, PARENTODO_HOOK_SLOT_DIR: pool });
  const held = () => fs.readdirSync(pool).filter((name) => name.endsWith(".holder")).sort();
  const lane = run("refs/heads/lane " + head + " refs/heads/chore/x " + remoteTip + "\n");
  assert.equal(lane.status, 0, output(lane));
  assert.match(output(lane), /once against the tree of/);
  assert.deepEqual(held(), ["short-slot0.holder"]);
  assert.match(fs.readFileSync(path.join(pool, "short-slot0.holder"), "utf8"), new RegExp("^\\d+ " + repo + " refs/heads/chore/x since "));
  const next = commit("scripts/verify/run-checks.sh", "#!/usr/bin/env bash\nexit 0\n", "fix(verify): a harness file");
  const whole = run("refs/heads/lane " + next + " refs/heads/chore/x " + head + "\n");
  assert.equal(whole.status, 0, output(whole));
  assert.match(output(whole), /every check on the whole tree/);
  assert.deepEqual(held(), ["long-slot0.holder", "short-slot0.holder"]);
});

// Review r2 of hooks-targeted: X adds functions/src/package.json {"type":"module"} (a cherry-pick runs no pre-commit), T1
// removes it and is pushed, then the lane is reset to X and pushed again as Y. The merge base X..Y showed 1 docs file and
// no functions test ran; the tree the remote held, T1, differs from Y by that package.json.
test("pre-push compares a force push with the tree it replaces, not with a merge base that no check saw", (t) => {
  const { result, ranModes, ok, commit, git } = push(t, ({ ok, commit }) => {
    ok("checkout", "-q", "-b", "fix/lane");
    commit("functions/src/package.json", '{"type":"module"}\n', "feat(functions): x");
    ok("rm", "-q", "functions/src/package.json");
    commit("docs/t1.md", "t1\n", "fix(functions): drop the module type");
    return ["fix/lane"];
  });
  assert.equal(result.status, 0, output(result));
  const t1 = ok("rev-parse", "fix/lane");
  ok("reset", "-q", "--hard", "fix/lane~1");
  const y = commit("docs/y.md", "y\n", "docs: y");
  assert.match(output(git("push", "-f", "fixture", "fix/lane")), /once against the tree of [0-9a-f]{12} .*: 3 changed files/);
  assert.deepEqual(ranModes().filter((mode) => /^--(range|commit) /.test(mode)).slice(1), [`--range ${t1} ${y}`]);
});

// Review r3 of hooks-targeted: a second clone without hooks (as the GitHub editor or "Update branch" would) put
// functions/src/package.json {"type":"module"} on the lane; this clone pulled it, added a docs line, and the push compared
// with that unchecked tip: 1 changed file, no functions test, green.
test("pre-push trusts a remote tip as the base only when a push of this clone checked its tree", (t) => {
  const { result, ranModes, ok, commit, git, repo } = push(t, ({ ok, commit }) => {
    ok("checkout", "-q", "-b", "fix/lane");
    commit("docs/a.md", "a\n", "docs: a");
    return ["fix/lane"];
  });
  assert.equal(result.status, 0, output(result));
  fs.mkdirSync(path.join(repo, "functions/src"), { recursive: true });
  fs.writeFileSync(path.join(repo, "functions/src/package.json"), '{"type":"module"}\n');
  ok("add", "-A");
  ok("-c", "core.hooksPath=/dev/null", "commit", "-q", "-m", "feat(functions): edited on GitHub");
  const unchecked = ok("rev-parse", "HEAD");
  ok("-c", "core.hooksPath=/dev/null", "push", "-q", "fixture", "fix/lane");
  const y = commit("docs/b.md", "b\n", "docs: b");
  const pushed = git("push", "fixture", "fix/lane");
  assert.equal(pushed.status, 0, output(pushed));
  assert.match(output(pushed), /every check on the whole tree, because no push of this clone checked the tree of the commit refs\/heads\/fix\/lane has on fixture now \(the GitHub editor/);
  assert.deepEqual(ranModes().filter((mode) => /^--(range|commit) /.test(mode)).slice(1), [`--commit ${y}`]);
  assert.notEqual(unchecked, y);
});

// Review r4 of hooks-targeted: "git push origin dev/build:refs/heads/chore/x dev/build" sends the chore/x line first, and
// the strength of an entry read the local ref dev/build: one --range ran for the lane and dev/build got no MERGE-GATE.
test("pre-push decides the run of a commit by the remote refs it goes to, never by the local ref name", (t) => {
  const { hooks } = hookTree(t);
  // A runner of this test's own that also writes the remote ref it was told: MERGE-GATE judges dev/build by it.
  const ran = path.join(hooks, "../../../ran-ref.txt");
  fs.rmSync(path.join(hooks, "../../verify/run-checks.sh"));
  fs.writeFileSync(path.join(hooks, "../../verify/run-checks.sh"), `#!/usr/bin/env bash\necho "$* $PARENTODO_PUSH_REF" >> ${JSON.stringify(ran)}\n`, { mode: 0o755 });
  const ranModes = () => (fs.existsSync(ran) ? fs.readFileSync(ran, "utf8").trim().split("\n") : []);
  const { repo, git, ok, commit } = repoWithRemote(t);
  const remoteTip = ok("rev-parse", "dev/build");
  markChecked(repo, git, "dev/build");
  const head = commit("docs/a.md", "a\n", "docs: a");
  const run = (input) => prePush(hooks, repo, input);
  const toLane = (sha) => `refs/heads/dev/build ${sha} refs/heads/chore/x ${remoteTip}\n`;
  for (const [sha, other, target] of [[head, `refs/heads/dev/build ${head} refs/heads/dev/build ${remoteTip}\n`, "refs/heads/dev/build"], [remoteTip, `refs/heads/dev/build ${remoteTip} refs/heads/main ${ZERO}\n`, "refs/heads/main"]]) {
    for (const input of [toLane(sha) + other, other + toLane(sha)]) {
      const before = ranModes().length;
      const result = run(input);
      assert.equal(result.status, 0, output(result));
      assert.deepEqual(ranModes().slice(before), [`--commit ${sha} ${target}`], input);
    }
  }
});

// 2026-11-27 (check63-landing-base): lib/landing-base.js reads PARENTODO_PUSH_REF, and a lane ref at the local dev/build
// tip is its own base there. A commit pushed to main or prod/build and to a lane with no trusted base was run once with
// the first ref listed, so the lane ref could make the protected push's checks judge nothing.
const protectedWithLane = (branch) => (t) => {
  const { hooks } = hookTree(t);
  const ran = path.join(hooks, "../../../ran-ref.txt");
  fs.rmSync(path.join(hooks, "../../verify/run-checks.sh"));
  fs.writeFileSync(path.join(hooks, "../../verify/run-checks.sh"), `#!/usr/bin/env bash\necho "$* $PARENTODO_PUSH_REF" >> ${JSON.stringify(ran)}\n`, { mode: 0o755 });
  const ranModes = () => (fs.existsSync(ran) ? fs.readFileSync(ran, "utf8").trim().split("\n") : []);
  const { repo, ok } = repoWithRemote(t);
  const tip = ok("rev-parse", "dev/build");
  const lane = `refs/heads/dev/build ${tip} refs/heads/chore/y ${ZERO}\n`;
  const prot = `refs/heads/dev/build ${tip} refs/heads/${branch} ${ZERO}\n`;
  for (const input of [lane + prot, prot + lane]) {
    const before = ranModes().length;
    const result = prePush(hooks, repo, input);
    assert.equal(result.status, 0, output(result));
    assert.deepEqual(ranModes().slice(before), [`--commit ${tip} refs/heads/${branch}`], input);
  }
};
test("pre-push runs a commit pushed to main and to an unchecked lane as main, in either order", protectedWithLane("main"));
test("pre-push runs a commit pushed to prod/build and to an unchecked lane as prod/build, in either order", protectedWithLane("prod/build"));

// Review r6 of hooks-targeted: a change to the code that picks how the checks run got the range run from a trusted base.
// The imac pre-push of feat/guide-unsubscribe-script (343a161a) ran every functions test for one operator tool.
test("pre-push gives a lane push that changes the check harness every check on the whole tree, from a trusted base too", (t) => {
  const { hooks, ranModes } = hookTree(t);
  const { repo, git, ok, commit } = repoWithRemote(t);
  const pushLane = () => git("-c", `core.hooksPath=${hooks}`, "push", "fixture", "lane");
  ok("checkout", "-q", "-b", "lane");
  markChecked(repo, git, "dev/build");
  const runner = commit("scripts/verify/run-checks.sh", "#!/usr/bin/env bash\nexit 0\n", "fix(verify): change the runner");
  const result = pushLane();
  assert.equal(result.status, 0, output(result));
  assert.match(output(result), /every check on the whole tree, because scripts\/verify\/run-checks\.sh is part of the check harness/);
  const docs = commit("docs/a.md", "a\n", "docs: a");
  assert.match(output(pushLane()), /once against the tree of [0-9a-f]{12} \(the commit refs\/heads\/lane has on fixture now\): 1 changed files/);
  const ranged = [];
  for (const [file, text] of [["scripts/tools/unsubscribe-legacy-guides-order.js", "module.exports = [];\n"], ["scripts/build/build-paths.sh", '#!/usr/bin/env bash\necho "build-paths: broken" >&2; exit 1\n']]) {
    ranged.push(commit(file, text, "fix: change " + file));
    const pushed = output(pushLane());
    assert.match(pushed, /once against the tree of [0-9a-f]{12} \(the commit refs\/heads\/lane has on fixture now\): 1 changed files/, file);
    assert.doesNotMatch(pushed, /every check on the whole tree/, file);
  }
  assert.deepEqual(ranModes().filter((m) => /^--(range|commit) /.test(m)), [`--commit ${runner}`, `--range ${runner} ${docs}`, `--range ${docs} ${ranged[0]}`, `--range ${ranged[0]} ${ranged[1]}`]);
});

// Review r5 of hooks-targeted: a tree stayed trusted after the checks changed, so a range run of new checks rested on a
// tree only the old ones had judged.
test("pre-push records the tree alone, sends a lane commit that changes a check to the whole tree, and a check helper or the agent settings to the range run", (t) => {
  const { hooks, ranModes } = hookTree(t);
  const { repo, git, ok, commit } = repoWithRemote(t);
  const record = path.join(repo, ".git/parentodo-checked-trees");
  const pushLane = () => git("-c", `core.hooksPath=${hooks}`, "push", "fixture", "lane");
  ok("checkout", "-q", "-b", "lane");
  markChecked(repo, git, "dev/build");
  const docs = commit("docs/a.md", "a\n", "docs: a");
  assert.match(output(pushLane()), /once against the tree of [0-9a-f]{12} \(the local dev\/build, for a new ref\)/);
  assert.equal(fs.readFileSync(record, "utf8").split("\n")[1], ok("rev-parse", "lane^{tree}"));
  // checks.d is harness (isHarness), so the changed check cannot be the one that judges its own change. Every check
  // runs on the whole tree instead, and the tree is still recorded so the next push can use it as a base.
  const check = commit("scripts/verify/checks.d/50-functions-tests.sh", "#!/usr/bin/env bash\nexit 0\n", "chore: change a check");
  assert.match(output(pushLane()), /every check on the whole tree, because scripts\/verify\/checks\.d\/50-functions-tests\.sh is part of the check harness/);
  assert.equal(fs.readFileSync(record, "utf8").trim().split("\n").pop(), ok("rev-parse", "lane^{tree}"));
  const pushed = [check];
  for (const [file, text] of [["scripts/verify/check-new.js", "module.exports = 1;\n"], [".claude/settings.json", "{}\n"]]) {
    pushed.push(commit(file, text, "chore: change " + file));
    const out = output(pushLane());
    assert.match(out, /once against the tree of [0-9a-f]{12} \(the commit refs\/heads\/lane has on fixture now\): 1 changed files/, file);
    assert.equal(fs.readFileSync(record, "utf8").trim().split("\n").pop(), ok("rev-parse", "lane^{tree}"), file);
  }
  assert.deepEqual(ranModes().filter((m) => /^--(range|commit) /.test(m)), [`--range ${ok("rev-parse", "dev/build")} ${docs}`, `--commit ${check}`, `--range ${check} ${pushed[1]}`, `--range ${pushed[1]} ${pushed[2]}`]);
});

// The runner and the hooks run from the working copy; the checks come from the pushed commit. When the two differ, the
// pass says nothing about the checks the commit holds.
test("pre-push trusts no tree and records none while the checks in the working copy differ from the pushed commit", (t) => {
  const { hooks, ranModes } = hookTree(t);
  const { repo, git, ok, commit } = repoWithRemote(t);
  const record = path.join(repo, ".git/parentodo-checked-trees");
  const pushLane = () => git("-c", `core.hooksPath=${hooks}`, "push", "fixture", "lane");
  ok("checkout", "-q", "-b", "lane");
  commit("scripts/verify/check-new.js", "module.exports = 1;\n", "feat(verify): a new check");
  markChecked(repo, git, "lane");
  assert.equal(pushLane().status, 0);
  const docs = commit("docs/a.md", "a\n", "docs: a");
  fs.writeFileSync(path.join(repo, "scripts/verify/check-new.js"), "module.exports = 2;\n");
  const before = fs.readFileSync(record, "utf8");
  const result = pushLane();
  assert.equal(result.status, 0, output(result));
  assert.match(output(result), /every check on the whole tree, because scripts\/verify, scripts\/build\/git-hooks, scripts\/build\/lib\/clean-env\.sh, scripts\/build\/lib\/clean-env\.allow, scripts\/build\/lib\/check-inputs\.sh or scripts\/build\/lib\/hook-slots\.sh in your working copy differ/);
  assert.equal(ranModes().at(-1), `--commit ${docs}`);
  assert.equal(fs.readFileSync(record, "utf8"), before);
});

// The pre-push of a lane takes its check slot from scripts/build/lib/hook-slots.sh in the working copy, so a change to
// that file spoils a trusted base the way a change to the checks does.
test("pre-push trusts no tree while the working copy's check-slot script differs from the pushed commit", (t) => {
  const { hooks, ranModes } = hookTree(t);
  const { repo, git, ok, commit } = repoWithRemote(t);
  const record = path.join(repo, ".git/parentodo-checked-trees");
  const pushLane = () => git("-c", `core.hooksPath=${hooks}`, "push", "fixture", "lane");
  const slots = path.join(repo, "scripts/build/lib/hook-slots.sh");
  ok("checkout", "-q", "-b", "lane");
  commit("scripts/build/lib/hook-slots.sh", "#!/bin/bash\n# a slot stub\n", "build(hooks): a slot stub");
  assert.equal(pushLane().status, 0);
  const a = commit("docs/a.md", "a\n", "docs: a");
  const ranged = pushLane();
  assert.equal(ranged.status, 0, output(ranged));
  assert.equal(ranModes().at(-1), `--range ${ok("rev-parse", "lane~1")} ${a}`);
  const b = commit("docs/b.md", "b\n", "docs: b");
  const before = fs.readFileSync(record, "utf8");
  fs.appendFileSync(slots, "# a local edit\n");
  const result = pushLane();
  assert.equal(result.status, 0, output(result));
  assert.match(output(result), /because scripts\/verify, scripts\/build\/git-hooks, scripts\/build\/lib\/clean-env\.sh, scripts\/build\/lib\/clean-env\.allow, scripts\/build\/lib\/check-inputs\.sh or scripts\/build\/lib\/hook-slots\.sh in your working copy differ/);
  assert.equal(ranModes().at(-1), `--commit ${b}`);
  assert.equal(fs.readFileSync(record, "utf8"), before);
});

// Review r3 of hooks-targeted: "git push origin lane main" with lane listed first ran only the lane's range.
test("pre-push gives a commit pushed to a lane and to main or prod/build every check on the whole tree, in either order", (t) => {
  const { hooks, ranModes } = hookTree(t);
  const { repo, git, ok, commit } = repoWithRemote(t);
  const onDevBuild = ok("rev-parse", "dev/build");
  ok("checkout", "-q", "-b", "lane");
  const remoteLane = commit("docs/a.md", "a\n", "docs: a");
  markChecked(repo, git, "HEAD");
  const run = (input) => prePush(hooks, repo, input);
  for (const branch of ["main", "prod/build"]) {
    const lane = `refs/heads/lane ${onDevBuild} refs/heads/lane ${remoteLane}\n`;
    const prot = `refs/heads/${branch} ${onDevBuild} refs/heads/${branch} ${ZERO}\n`;
    for (const input of [lane + prot, prot + lane]) {
      const before = ranModes().length;
      const result = run(input);
      assert.equal(result.status, 0, output(result));
      assert.deepEqual(ranModes().slice(before), [`--commit ${onDevBuild}`], branch + ": " + input);
    }
  }
});

// 2026-11-28: origin/dev/build lags the local dev/build by about 1800 commits (it is pushed only before a TestFlight
// deploy) and its tree is never recorded, and a push by URL (fenced clones) never resolves refs/remotes/<url>/dev/build,
// so every first push of a lane ran every check on the whole tree. A dev/build of this clone whose tree a pass here
// recorded is a base as good as any other recorded tree; refs/gates/* proves nothing (it is fetched from origin).
function aheadOfRemote(t) {
  const { hooks, ranModes } = hookTree(t);
  const fixture = repoWithRemote(t);
  const remoteTip = fixture.ok("rev-parse", "dev/build");
  const ahead = fixture.commit("docs/landed.md", "landed\n", "docs: landed");
  const pushTo = (to, ref) => fixture.git("-c", `core.hooksPath=${hooks}`, "push", to, ref);
  const runs = () => ranModes().filter((mode) => /^--(range|commit) /.test(mode));
  return { ...fixture, hooks, runs, remoteTip, ahead, pushTo, url: path.join(fixture.repo, "../origin.git") };
}

test("pre-push checks a new lane ref against the local dev/build when this clone recorded its tree, by remote name and by URL", (t) => {
  const { ok, commit, git, repo, runs, ahead, pushTo, url } = aheadOfRemote(t);
  markChecked(repo, git, "dev/build");
  ok("checkout", "-q", "-b", "lane");
  const lane = commit("docs/a.md", "a\n", "docs: a");
  const named = pushTo("fixture", "lane");
  assert.equal(named.status, 0, output(named));
  assert.match(output(named), /once against the tree of [0-9a-f]{12} \(the local dev\/build, for a new ref\): 1 changed files/);
  ok("checkout", "-q", "-b", "by-url", "dev/build");
  const byUrl = commit("docs/b.md", "b\n", "docs: b");
  const unnamed = pushTo(url, "by-url");
  assert.equal(unnamed.status, 0, output(unnamed));
  assert.deepEqual(runs(), [`--range ${ahead} ${lane}`, `--range ${ahead} ${byUrl}`]);
});

test("pre-push checks a new lane ref against refs/remotes/local/dev-build when the clone has no dev/build branch", (t) => {
  const { ok, commit, git, repo, runs, ahead, pushTo, url } = aheadOfRemote(t);
  ok("update-ref", "refs/remotes/local/dev-build", ahead);
  ok("checkout", "-q", "-b", "lane");
  ok("branch", "-D", "dev/build");
  markChecked(repo, git, "refs/remotes/local/dev-build");
  const lane = commit("docs/a.md", "a\n", "docs: a");
  const result = pushTo(url, "lane");
  assert.equal(result.status, 0, output(result));
  assert.match(output(result), /once against the tree of [0-9a-f]{12} \(refs\/remotes\/local\/dev-build/);
  assert.deepEqual(runs(), [`--range ${ahead} ${lane}`]);
});

test("pre-push trusts the local dev/build only as an ancestor with a recorded tree, never through refs/gates, and not for a harness change", (t) => {
  const cases = [
    ["not an ancestor: the remote dev/build as before", ({ ok, git, repo, remoteTip }) => {
      markChecked(repo, git, "dev/build");
      markChecked(repo, git, remoteTip);
      ok("checkout", "-q", "-b", "lane", remoteTip);
    }, (lane, { remoteTip }) => `--range ${remoteTip} ${lane}`, /\(fixture\/dev\/build, for a new ref\)/],
    ["an ancestor whose tree is not recorded", ({ ok }) => ok("checkout", "-q", "-b", "lane"),
      (lane) => `--commit ${lane}`, /no push of this clone checked the tree of fixture\/dev\/build/],
    ["a gate ref for its tree and no recorded tree", ({ ok }) => {
      ok("update-ref", `refs/gates/full/${ok("rev-parse", "dev/build^{tree}")}`, "dev/build");
      ok("checkout", "-q", "-b", "lane");
    }, (lane) => `--commit ${lane}`, /no push of this clone checked the tree of fixture\/dev\/build/],
    ["refs/remotes/local/dev-build as an ancestor whose tree is not recorded", ({ ok }) => {
      ok("update-ref", "refs/remotes/local/dev-build", "dev/build");
      ok("checkout", "-q", "-b", "lane");
      ok("branch", "-D", "dev/build");
    }, (lane) => `--commit ${lane}`, /no push of this clone checked the tree of fixture\/dev\/build/],
  ];
  for (const [name, setup, expected, message] of cases) {
    t.test(name, (t) => {
      const fixture = aheadOfRemote(t);
      setup(fixture);
      const lane = fixture.commit("docs/a.md", "a\n", "docs: a");
      const result = fixture.pushTo("fixture", "lane");
      assert.equal(result.status, 0, output(result));
      assert.match(output(result), message);
      assert.deepEqual(fixture.runs(), [expected(lane, fixture)]);
    });
  }
  t.test("a lane that changes the check harness", (t) => {
    const { ok, commit, git, repo, runs, pushTo } = aheadOfRemote(t);
    markChecked(repo, git, "dev/build");
    ok("checkout", "-q", "-b", "lane");
    const lane = commit("scripts/verify/lib/changed-paths.js", "#!/usr/bin/env bash\nexit 1\n", "fix(build): break build-paths");
    const result = pushTo("fixture", "lane");
    assert.equal(result.status, 0, output(result));
    assert.match(output(result), /every check on the whole tree, because scripts\/verify\/lib\/changed-paths\.js is part of the check harness/);
    assert.deepEqual(runs(), [`--commit ${lane}`]);
  });
});

test("pre-push lets direct docs commits reach dev/build: they need no receipt", (t) => {
  const { result, ranModes, ok } = push(t, ({ commit }) => {
    commit("docs/note.md", "note\n", "docs: note");
    return ["dev/build"];
  });
  assert.equal(result.status, 0, output(result));
  assert.deepEqual(ranModes(), [`--commit ${ok("rev-parse", "dev/build")}`]);
});

test("pre-push refuses to delete dev/build and to rewrite its history", (t) => {
  const deleted = push(t, () => ["--delete", "dev/build"]);
  assert.notEqual(deleted.result.status, 0);
  assert.match(output(deleted.result), /PUSH-PROTECTED: this push deletes dev\/build/);

  const rewritten = push(t, ({ ok, commit }) => {
    commit("docs/one.md", "one\n", "docs: one");
    ok("push", "-q", "fixture", "dev/build");
    ok("reset", "-q", "--hard", "HEAD~1");
    commit("docs/two.md", "two\n", "docs: two");
    return ["--force", "dev/build"];
  });
  assert.notEqual(rewritten.result.status, 0);
  assert.match(output(rewritten.result), /PUSH-PROTECTED: this push rewrites the history of dev\/build.*\nFix: git fetch fixture && git merge fixture\/dev\/build/);
});

test("pre-push lets a lane delete its own remote branch without running the checks", (t) => {
  const { result, ranModes } = push(t, ({ ok }) => {
    ok("checkout", "-q", "-b", "lane");
    ok("push", "-q", "fixture", "lane");
    return ["--delete", "lane"];
  });
  assert.equal(result.status, 0, output(result));
  assert.deepEqual(ranModes(), []);
});

test("pre-push reads the remote ref from stdin, so main and prod/build are gated like dev/build", (t) => {
  const { hooks } = hookTree(t);
  const { repo, ok, commit } = repoWithRemote(t);
  const base = ok("rev-parse", "HEAD");
  const head = commit("functions/src/a.js", "module.exports = 1;\n", "feat(functions): a");
  for (const branch of ["main", "prod/build"]) {
    const result = prePush(hooks, repo, `refs/heads/lane ${head} refs/heads/${branch} ${base}\n`);
    assert.equal(result.status, 1, output(result));
    assert.match(output(result), new RegExp(`PUSH-RECEIPT: .* go to ${branch} without`));
  }
  const unknown = prePush(hooks, repo, `refs/heads/lane ${head} refs/heads/main ${ZERO}\n`);
  assert.equal(unknown.status, 1);
  assert.match(output(unknown), /PUSH-RECEIPT|PUSH-PROTECTED/);
});

// origin/prod/build is an ancestor of origin/dev/build and its own first-parent history has no receipts (measured
// 2026-11-21: check-review-receipts.sh on its last five landings refuses all five), so a release push carries
// commits that dev/build already took through this gate.
test("pre-push lets main and prod/build take a commit that is already on the remote dev/build", (t) => {
  const { hooks } = hookTree(t);
  const { repo, ok, commit } = repoWithRemote(t);
  const base = ok("rev-parse", "HEAD");
  const head = commit("docs/note.md", "note\n", "docs: note");
  ok("push", "-q", "fixture", "dev/build");
  ok("-c", "core.hooksPath=/dev/null", "commit", "-q", "--allow-empty", "-m", "chore: local only");
  for (const branch of ["main", "prod/build"]) {
    const published = prePush(hooks, repo, `refs/heads/dev/build ${head} refs/heads/${branch} ${base}\n`);
    assert.equal(published.status, 0, output(published));
  }
});

// The brief's branch policy: a push that writes main is a release, and the artifact tag travels in the same git push.
// The documented lead rule stays, so the release script pushes through push-std --lead-dev-build like any lander.
test("pre-push refuses a push to main without the release flag and the artifact tag in the same push", (t) => {
  const { hooks } = hookTree(t);
  const { repo, ok } = repoWithRemote(t);
  const url = path.join(repo, "..", "origin.git");
  ok("remote", "add", "origin", url);
  ok("fetch", "origin");
  const tip = ok("rev-parse", "dev/build");
  ok("branch", "main", tip);
  ok("tag", "v1.2.0");
  ok("config", "core.hooksPath", hooks);
  const push = (args, extra = {}) => spawnSync("bash", [PUSH_STD, "--lead-dev-build", tip, "origin", ...args], { cwd: repo, encoding: "utf8", env: { ...env, ...extra } });

  const noFlag = push(["main"]);
  assert.notEqual(noFlag.status, 0);
  assert.match(output(noFlag), /PUSH-RELEASE: this push writes main on origin, and main takes a release only.*PARENTODO_RELEASE=1/);

  const noTag = push(["main"], { PARENTODO_RELEASE: "1" });
  assert.notEqual(noTag.status, 0);
  assert.match(output(noTag), /PARENTODO_RELEASE_TAG/);

  const tagNotSent = push(["main"], { PARENTODO_RELEASE: "1", PARENTODO_RELEASE_TAG: "v1.2.0" });
  assert.notEqual(tagNotSent.status, 0);
  assert.match(output(tagNotSent), /the same git push must send refs\/tags\/v1\.2\.0/);

  const released = push(["main", "v1.2.0"], { PARENTODO_RELEASE: "1", PARENTODO_RELEASE_TAG: "v1.2.0" });
  assert.equal(released.status, 0, output(released));
  assert.equal(ok("rev-parse", "origin/main"), tip);
});

test("pre-push lets dev/build take a push only from the landing tool", (t) => {
  const { hooks } = hookTree(t);
  const { repo, ok, commit } = repoWithRemote(t);
  const url = path.join(repo, "..", "origin.git");
  ok("remote", "add", "origin", url);
  ok("fetch", "origin");
  const head = commit("docs/landed.md", "landed\n", "docs: landed");
  ok("config", "core.hooksPath", hooks);
  const push = (args) => spawnSync("bash", [PUSH_STD, ...args], { cwd: repo, encoding: "utf8", env });

  const noTool = push(["origin", "dev/build"]);
  assert.notEqual(noTool.status, 0);
  assert.match(output(noTool), /PUSH-LEAD: this push writes dev\/build on origin, and only the lead pushes/);

  const landed = push(["--lead-dev-build", head, "origin", "dev/build"]);
  assert.equal(landed.status, 0, output(landed));
  assert.equal(ok("rev-parse", "origin/dev/build"), head);
});

// Pre-review attack r4 P2: git reads a grafts file even with replace refs off, so a grafts line that puts a commit under
// the remote dev/build let main and prod/build take it with no receipt check.
test("pre-push refuses every push while a grafts file can rewrite which commits the remote dev/build holds", (t) => {
  const { hooks } = hookTree(t);
  const { repo, ok, commit } = repoWithRemote(t);
  const base = ok("rev-parse", "HEAD");
  const tip = commit("docs/note.md", "note\n", "docs: note");
  ok("push", "-q", "fixture", "dev/build");
  ok("checkout", "-q", "-b", "lane", base);
  const head = commit("functions/src/a.js", "module.exports = 1;\n", "feat(functions): a");
  fs.writeFileSync(path.join(repo, ".git/info/grafts"), `${tip} ${base} ${head}\n`);
  for (const branch of ["main", "prod/build"]) {
    const result = spawnSync("bash", [path.join(hooks, "pre-push"), "fixture", "unused-url"], {
      cwd: repo, encoding: "utf8", env, input: `refs/heads/lane ${head} refs/heads/${branch} ${base}\n`,
    });
    assert.equal(result.status, 1, output(result));
    assert.match(output(result), /GRAFTS: /);
  }
});

// --- post-merge ---
test("post-merge names an unreceipted fast-forward on dev/build and the command that undoes it", (t) => {
  const { hooks } = hookTree(t);
  const { git, ok, commit } = repoWithRemote(t);
  const before = ok("rev-parse", "HEAD");
  ok("checkout", "-q", "-b", "lane");
  commit("functions/src/a.js", "module.exports = 1;\n", "feat(functions): a");
  ok("checkout", "-q", "dev/build");
  ok("config", "core.hooksPath", hooks);
  const merged = git("merge", "--ff-only", "lane");
  assert.match(output(merged), /LANDING-RECEIPT: .* without an APPROVE review receipt/);
  assert.ok(output(merged).includes(`Fix: undo it now with: git reset --keep ${before}`), output(merged));
});

test("post-merge is quiet for a docs-only fast-forward and on a lane branch", (t) => {
  const { hooks } = hookTree(t);
  const { git, ok, commit } = repoWithRemote(t);
  ok("checkout", "-q", "-b", "lane");
  commit("docs/a.md", "a\n", "docs: a");
  ok("checkout", "-q", "dev/build");
  ok("config", "core.hooksPath", hooks);
  assert.doesNotMatch(output(git("merge", "--ff-only", "lane")), /LANDING-RECEIPT/);
  ok("checkout", "-q", "-b", "docs/other");
  ok("-c", "core.hooksPath=/dev/null", "checkout", "-q", "-b", "docs/code", "dev/build");
  commit("docs/b.md", "b\n", "docs: b");
  ok("checkout", "-q", "docs/other");
  assert.doesNotMatch(output(git("merge", "--ff-only", "docs/code")), /LANDING-RECEIPT/);
});

// A landing on dev/build keeps its tree a trusted base for lane pushes (pre-push reads parentodo-checked-trees): the
// landed range is checked the way a lane push from the old tree would be, and only a pass is recorded.
function landing(t, { record = true, files = { "docs/a.md": "a\n" }, fails = false, seed = {} } = {}) {
  const { hooks } = hookTree(t);
  const ran = path.join(hooks, "../../../ran-env.txt");
  fs.rmSync(path.join(hooks, "../../verify/run-checks.sh"));
  fs.writeFileSync(path.join(hooks, "../../verify/run-checks.sh"), `#!/usr/bin/env bash\necho "$* ${"$"}{PARENTODO_PUSH_REF-unset} [${"$"}{PARENTODO_PUSH_BASE-unset}]" >> ${JSON.stringify(ran)}\n${fails ? "exit 1\n" : ""}`, { mode: 0o755 });
  const fixture = repoWithRemote(t);
  const { repo, git, ok } = fixture;
  const put = (entries) => {
    for (const [file, content] of Object.entries(entries)) {
      fs.mkdirSync(path.dirname(path.join(repo, file)), { recursive: true });
      fs.writeFileSync(path.join(repo, file), content);
    }
  };
  if (Object.keys(seed).length) {
    put(seed);
    ok("add", "-A");
    ok("commit", "-q", "-m", "chore: seed");
  }
  const before = ok("rev-parse", "HEAD");
  if (record) markChecked(repo, git, "dev/build");
  ok("checkout", "-q", "-b", "lane");
  put(files);
  ok("add", "-A");
  ok("commit", "-q", "-m", "docs: landed");
  const head = ok("rev-parse", "HEAD");
  return { ...fixture, hooks, before, head, runs: () => (fs.existsSync(ran) ? fs.readFileSync(ran, "utf8").trim().split("\n") : []),
    recorded: () => { const file = path.join(repo, ".git/parentodo-checked-trees"); return fs.existsSync(file) ? fs.readFileSync(file, "utf8").trim().split("\n") : []; },
    land: (dirty = {}) => { ok("checkout", "-q", "dev/build"); put(dirty); ok("config", "core.hooksPath", hooks); return git("merge", "--ff-only", "lane"); } };
}

test("post-merge checks a fast-forward of dev/build from a recorded tree against that tree, as a lane push, and records the new tree", (t) => {
  const { before, head, runs, recorded, land, ok } = landing(t);
  const merged = land();
  assert.equal(merged.status, 0, output(merged));
  assert.equal(runs().length, 1, output(merged));
  assert.match(runs()[0], new RegExp(`^--range ${before} ${head} refs/heads/\\S+ \\[\\]$`));
  assert.doesNotMatch(runs()[0], / refs\/heads\/(dev\/build|main|prod\/build) /);
  assert.deepEqual(recorded(), [ok("rev-parse", `${before}^{tree}`), ok("rev-parse", "HEAD^{tree}")]);
});

test("post-merge records nothing for a landing from an unrecorded tree or when the check fails", (t) => {
  t.test("unrecorded", (t) => {
    const { runs, recorded, land } = landing(t, { record: false });
    assert.equal(land().status, 0);
    assert.deepEqual(runs(), []);
    assert.deepEqual(recorded(), []);
  });
  t.test("failing check", (t) => {
    const { runs, recorded, land, ok, before } = landing(t, { fails: true });
    const merged = land();
    assert.equal(runs().length, 1, output(merged));
    assert.deepEqual(recorded(), [ok("rev-parse", `${before}^{tree}`)]);
    assert.match(output(merged), /because the checks above failed.*git push "\$seed" refs\/heads\/dev\/build/);
  });
});

// Review of the gate-no-stamp-2 merge: post-merge kept the narrow list of the files the checks run from, so a dirty
// clean-env.allow still recorded the new dev/build tree, which pre-push same_checks refuses.
test("post-merge records nothing while a file the hooks run the checks from differs from HEAD in the working copy", (t) => {
  const inputs = { "scripts/verify/probe.txt": "scripts/verify", "scripts/build/git-hooks/probe": "scripts/build/git-hooks" };
  for (const file of ["clean-env.sh", "clean-env.allow", "check-inputs.sh"]) inputs["scripts/build/lib/" + file] = "scripts/build/lib/" + file;
  for (const [file, named] of Object.entries(inputs)) {
    t.test(file, (t) => {
      const { runs, recorded, land, ok, before } = landing(t, { seed: Object.fromEntries(Object.keys(inputs).map((f) => [f, "original\n"])) });
      const merged = land({ [file]: "edited in the working copy\n" });
      assert.equal(merged.status, 0, output(merged));
      assert.deepEqual(runs(), [], output(merged));
      assert.deepEqual(recorded(), [ok("rev-parse", `${before}^{tree}`)], output(merged));
      assert.match(output(merged), /post-merge: the tree of dev\/build at \S+ is not recorded as checked, because (.*) in the working copy differ from HEAD/);
      assert.ok(/because (.*) in the working copy differ/.exec(output(merged))[1].includes(named), output(merged));
    });
  }
});

test("post-merge records nothing for a landing that changes the check harness and names the seed command", (t) => {
  const { runs, recorded, land, ok, repo, before, head } = landing(t, { files: { "scripts/verify/lib/changed-paths.js": "#!/usr/bin/env bash\nexit 1\n" } });
  fs.appendFileSync(path.join(repo, ".git/info/exclude"), "/report.md\n/lane-*.md\n");
  fs.writeFileSync(path.join(repo, "report.md"), "# independent review\n\n- recommendation: APPROVE\n\n## DONE-VERIFIED\n\n✔ Test run with 4 tests in 1 suite passed after 0.200 seconds.\n");
  const receipt = recordReceipt(repo, `${before}..${head}`);
  assert.equal(receipt.status, 0, receipt.stderr);
  const merged = land();
  assert.doesNotMatch(output(merged), /LANDING-RECEIPT/);
  assert.match(output(merged), /scripts\/verify\/lib\/changed-paths\.js is part of the check harness/);
  assert.match(output(merged), /git push "\$seed" refs\/heads\/dev\/build:refs\/heads\/seed/);
  assert.deepEqual(runs(), []);
  assert.deepEqual(recorded(), [ok("rev-parse", `${before}^{tree}`)]);
});

// --- the hooks with the real runner ---
test("pre-commit runs the staged checks for a lane commit in a worktree", (t) => {
  const { wt, inWt } = armedRepo(t);
  fs.mkdirSync(path.join(wt, "functions/src"), { recursive: true });
  fs.writeFileSync(path.join(wt, "functions/src/a.js"), "module.exports = 1;\n");
  inWt("add", "-A");
  const committed = inWt("commit", "-m", "feat(functions): a");
  assert.equal(committed.status, 0, output(committed));
  assert.match(output(committed), /run-checks: 2 checks passed \(--staged on the staged content\)/);
  assert.match(output(committed), /run-checks: 1 checks passed \(--commit-msg on the staged content\)/);
  const refused = inWt("commit", "-q", "--allow-empty", "-m", "Added a thing");
  assert.notEqual(refused.status, 0);
  assert.match(output(refused), /COMMIT-MSG/);
});

// git commit reads MERGE_HEAD's line as a revision, so a hand-edited MERGE_HEAD that names a branch instead of a sha
// still makes the merge. pre-commit must judge that merge: reading MERGE_HEAD with rev-parse skipped every check on it.
test("pre-commit judges a merge whose MERGE_HEAD names a branch instead of a sha", (t) => {
  const { wt, inWt } = armedRepo(t);
  inWt("checkout", "-q", "-b", "feat/other");
  fs.mkdirSync(path.join(wt, "functions/src"), { recursive: true });
  fs.writeFileSync(path.join(wt, "functions/src/other.js"), "module.exports = 2;\n");
  inWt("add", "-A");
  assert.equal(inWt("-c", "core.hooksPath=/dev/null", "commit", "-q", "-m", "feat(functions): other").status, 0);
  inWt("checkout", "-q", "fix/lane");
  assert.equal(inWt("-c", "core.hooksPath=/dev/null", "merge", "-q", "--no-commit", "--no-ff", "feat/other").status, 0);
  fs.writeFileSync(inWt("rev-parse", "--path-format=absolute", "--git-path", "MERGE_HEAD").stdout.trim(), "feat/other\n");
  const merged = inWt("commit", "-m", "merge feat/other");
  assert.notEqual(merged.status, 0, "a merge with a hand-edited MERGE_HEAD must not land unjudged");
  assert.match(output(merged), /MERGE-GATE|review-receipt|unknown revision/);
});

test("a commit through the hooks logs a pre-commit and a commit-msg line in the timing log of the clone", (t) => {
  const { repo, wt, inWt } = armedRepo(t);
  fs.writeFileSync(path.join(wt, "data/b.txt"), "clean\n");
  inWt("add", "-A");
  const committed = inWt("commit", "-m", "feat: b");
  assert.equal(committed.status, 0, output(committed));
  const rows = fs.readFileSync(path.join(repo, ".git/parentodo-hook-timing.log"), "utf8").trimEnd().split("\n").map((line) => line.split("\t"));
  const tree = inWt("rev-parse", "HEAD^{tree}").stdout.trim().slice(0, 12);
  assert.deepEqual(rows.map((row) => [row[1], row[2], row[3], row[4], row[6], row[7]]), [["pre-commit", tree, "--staged", "2", "0", "0"], ["commit-msg", tree, "--commit-msg", "1", "0", "0"]]);
});

// Review probe A-commit (2026-11-21, head 353ccee8): a real "git commit" of a bad staged file over a clean working
// copy printed "8 checks passed" and went in, and the push of that commit passed too (probe D3).
test("git commit refuses forbidden text that is staged over a clean file on disk, and leaves the index and the file alone", (t) => {
  const { wt, inWt } = armedRepo(t);
  const head = inWt("rev-parse", "HEAD").stdout;
  fs.writeFileSync(path.join(wt, "data/a.txt"), "FORBIDDEN\n");
  inWt("add", "data/a.txt");
  fs.writeFileSync(path.join(wt, "data/a.txt"), "clean\n");
  const refused = inWt("commit", "-m", "feat: a");
  assert.notEqual(refused.status, 0, output(refused));
  assert.match(output(refused), /DEMO: forbidden text at data\/a\.txt:1\. Fix: remove it\./);
  assert.doesNotMatch(output(refused), /parentodo-check/);
  assert.equal(inWt("rev-parse", "HEAD").stdout, head);
  assert.equal(inWt("show", ":data/a.txt").stdout, "FORBIDDEN\n");
  assert.equal(fs.readFileSync(path.join(wt, "data/a.txt"), "utf8"), "clean\n");
  const trees = inWt("worktree", "list", "--porcelain").stdout.split("\n").filter((line) => line.startsWith("worktree "));
  assert.equal(trees.length, 3, "the checkout, the worktree and the check tree it keeps: " + trees.join(", "));
  assert.equal(trees.filter((line) => line.endsWith("/parentodo-check-snapshot")).length, 1, trees.join(", "));
});

test("git commit takes clean staged content although the file on disk has forbidden text, and keeps that edit", (t) => {
  const { wt, inWt } = armedRepo(t);
  fs.writeFileSync(path.join(wt, "data/a.txt"), "clean, second version\n");
  inWt("add", "data/a.txt");
  fs.writeFileSync(path.join(wt, "data/a.txt"), "FORBIDDEN\n");
  const committed = inWt("commit", "-m", "feat: a");
  assert.equal(committed.status, 0, output(committed));
  assert.equal(inWt("show", "HEAD:data/a.txt").stdout, "clean, second version\n");
  assert.equal(inWt("status", "--porcelain").stdout, " M data/a.txt\n");
});

test("git commit -a and git commit <path> are checked on the content they are about to commit", (t) => {
  const { wt, inWt } = armedRepo(t);
  const head = inWt("rev-parse", "HEAD").stdout;
  fs.writeFileSync(path.join(wt, "data/a.txt"), "FORBIDDEN\n");
  for (const args of [["-a"], ["data/a.txt"]]) {
    const refused = inWt("commit", ...args, "-m", "feat: a");
    assert.notEqual(refused.status, 0, output(refused));
    assert.match(output(refused), /DEMO: forbidden text at data\/a\.txt:1/);
  }
  assert.equal(inWt("rev-parse", "HEAD").stdout, head);
});

test("pre-push holds a check slot for its checks: a second run waits, names the holder, and runs when the first ends", async (t) => {
  const { repo, wt, inWt } = armedRepo(t);
  const slots = fs.mkdtempSync(path.join(os.tmpdir(), "parentodo-hooks-slots-"));
  t.after(() => fs.rmSync(slots, { recursive: true, force: true }));
  const ran = path.join(slots, "ran.txt");
  const hold = path.join(slots, "release");
  // The row reads its control from paths written into it, because clean_env drops a caller's own names from the hook.
  fs.writeFileSync(path.join(wt, "scripts/verify/checks.d/20-hold.sh"), '#!/usr/bin/env bash\n[ -n "$PARENTODO_PUSH_REF" ] || exit 0\necho "$PARENTODO_PUSH_REF" >> "' + ran + '"\n[ "$PARENTODO_PUSH_REF" != refs/heads/lane ] || until [ -e "' + hold + '" ]; do sleep 0.1; done\n', { mode: 0o755 });
  inWt("add", "-A");
  const committed = spawnSync("git", ["commit", "-q", "-m", "feat: hold"], { cwd: wt, encoding: "utf8", env });
  assert.equal(committed.status, 0, output(committed));
  const pushEnv = { ...env, PARENTODO_HOOK_SLOTS_LONG: "1", PARENTODO_HOOK_SLOT_DIR: path.join(slots, "pool") };
  const head = inWt("rev-parse", "HEAD").stdout.trim();
  const remote = path.join(repo, "..", "origin.git");
  const start = (ref, extra) => {
    const child = spawn(...prePushArgv(path.join(wt, "scripts/build/git-hooks"), remote), { cwd: wt, env: { ...pushEnv, ...extra }, stdio: ["pipe", "ignore", "pipe"], detached: true });
    child.stdin.on("error", () => {});
    child.stdin.end(`refs/heads/lane ${head} refs/heads/${ref} ${ZERO}\n`);
    t.after(() => { try { process.kill(-child.pid, "SIGKILL"); } catch {} });
    const state = { err: "" };
    const saw = (pattern) => new Promise((resolve) => {
      const look = () => pattern.test(state.err) && resolve(true);
      child.stderr.on("data", (chunk) => { state.err += chunk; look(); });
      child.on("close", () => resolve(pattern.test(state.err)));
      look();
    });
    return { state, saw, ended: new Promise((resolve) => child.on("close", resolve)) };
  };
  const first = start("lane", { HOLD: hold });
  assert.equal(await first.saw(/pre-push: checking refs\/heads\/lane/), true, first.state.err);
  const second = start("other", {});
  assert.equal(await second.saw(new RegExp("pre-push: waiting for a long check slot \\(1 of 1 busy\\): slot 0 held by \\d+ " + wt + " refs/heads/lane since ")), true, second.state.err);
  assert.doesNotMatch(fs.existsSync(ran) ? fs.readFileSync(ran, "utf8") : "", /other/, "the second push ran its checks while the first held the only slot");
  fs.writeFileSync(hold, "");
  assert.equal(await first.ended, 0, first.state.err);
  assert.equal(await second.ended, 0, second.state.err);
  assert.deepEqual(fs.readFileSync(ran, "utf8").trim().split("\n"), ["refs/heads/lane", "refs/heads/other"]);
  const rows = fs.readFileSync(path.join(repo, ".git/parentodo-hook-timing.log"), "utf8").trimEnd().split("\n").map((line) => line.split("\t")).filter((row) => row[1] === "pre-push");
  assert.deepEqual(rows.map((row) => [row[3], row[7]]), [["--commit", "0"], ["--commit", "0"]]);
  assert.equal(rows[0][6], "0", "the first push waited for no slot");
  assert.match(rows[1][6], /^\d+$/);
});

test("git push checks the branch it pushes: a bad branch that is not checked out is refused, and an edit on disk does not block a clean branch", (t) => {
  const { wt, inWt, git } = armedRepo(t);
  inWt("checkout", "-q", "-b", "bad");
  fs.writeFileSync(path.join(wt, "data/a.txt"), "FORBIDDEN\n");
  assert.equal(inWt("-c", "core.hooksPath=/dev/null", "commit", "-q", "-am", "feat: bad").status, 0);
  inWt("checkout", "-q", "fix/lane");
  const refused = inWt("push", "fixture", "bad");
  assert.notEqual(refused.status, 0, output(refused));
  assert.match(output(refused), /pre-push: checking refs\/heads\/bad at [0-9a-f]{12}/);
  assert.match(output(refused), /DEMO: forbidden text at data\/a\.txt:1/);
  assert.notEqual(git("rev-parse", "--verify", "--quiet", "refs/remotes/fixture/bad").status, 0, "the remote did not take the branch");
  assert.ok(!fs.existsSync(path.join(wt, "../clone/.git/parentodo-checked-trees")), "a failed run records no checked tree");

  fs.writeFileSync(path.join(wt, "data/a.txt"), "FORBIDDEN\n");
  const pushed = inWt("push", "fixture", "fix/lane");
  assert.equal(pushed.status, 0, output(pushed));
  assert.match(output(pushed), /run-checks: 2 checks passed \(--commit on commit [0-9a-f]{12}\)/);
});

// The fixtures commit their hooks and checks as symlinks (see bodyFile), so this case keeps a regular executable on the
// path a real clone takes: its mode survives the commit, a checkout, and the snapshots run-checks.sh writes for
// pre-commit and pre-push, where the check runs from the file and refuses to run as a symlink.
test("a regular executable check keeps its mode through commit, checkout and the run-checks snapshot", (t) => {
  const { wt, inWt, ok } = armedRepo(t);
  const check = path.join(wt, "scripts/verify/checks.d/20-regular-file.sh");
  fs.writeFileSync(check, [
    "#!/usr/bin/env bash",
    '[ ! -L "$0" ] || { echo "MODE: $0 is a symlink"; exit 1; }',
    '[ -f "$0" ] && [ -x "$0" ] || { echo "MODE: $0 is not a regular executable"; exit 1; }',
    "",
  ].join("\n"), { mode: 0o755 });
  inWt("add", "scripts/verify/checks.d/20-regular-file.sh");
  const committed = inWt("commit", "-m", "chore: a regular check");
  assert.equal(committed.status, 0, output(committed));
  assert.match(output(committed), /run-checks: 3 checks passed \(--staged on the staged content\)/);
  assert.match(inWt("ls-files", "-s", "scripts/verify/checks.d/20-regular-file.sh").stdout, /^100755 /);

  const other = path.join(path.dirname(wt), "other");
  ok("worktree", "add", "-q", "--detach", other, "fix/lane");
  const checkedOut = fs.lstatSync(path.join(other, "scripts/verify/checks.d/20-regular-file.sh"));
  assert.ok(checkedOut.isFile(), "the checkout is not a regular file");
  assert.equal(checkedOut.mode & 0o111, 0o111, "the checkout lost its executable bits");

  const pushed = inWt("push", "fixture", "fix/lane");
  assert.equal(pushed.status, 0, output(pushed));
  assert.match(output(pushed), /run-checks: 3 checks passed \(--commit on commit [0-9a-f]{12}\)/);
});

test("each hook refuses with a fix when run-checks.sh is missing", (t) => {
  const { wt, inWt } = armedRepo(t);
  fs.rmSync(path.join(wt, "scripts/verify/run-checks.sh"));
  fs.writeFileSync(path.join(wt, "data/b.txt"), "clean\n");
  inWt("add", "data/b.txt");
  const commit = inWt("commit", "-m", "feat: b");
  assert.notEqual(commit.status, 0);
  assert.match(output(commit), /HOOKS: scripts\/verify\/run-checks\.sh is missing or not executable, so this commit cannot be checked.*Fix: git checkout dev\/build -- scripts\/verify\/run-checks\.sh/);
  const push = inWt("push", "fixture", "fix/lane");
  assert.notEqual(push.status, 0);
  assert.match(output(push), /HOOKS: .*so this push cannot be checked/);
  fs.writeFileSync(path.join(wt, "msg.txt"), "feat: b\n");
  const message = spawnSync("bash", ["scripts/build/git-hooks/commit-msg", "msg.txt"], { cwd: wt, encoding: "utf8", env });
  assert.equal(message.status, 1);
  assert.match(output(message), /HOOKS: .*so this commit message cannot be checked/);
});

// Review probe B6: with core.hooksPath unset a bad script and a bad message were committed with exit 0, and nothing
// armed a fresh clone before the first "make setup".
test("the Xcode build arms the git hooks: project.yml runs install-git-hooks.sh --ensure as its first build phase, on every build", () => {
  const yml = fs.readFileSync(path.join(scriptsRoot, "..", "parentodo-ios", "project.yml"), "utf8");
  const phases = yml.slice(yml.indexOf("    preBuildScripts:\n"));
  const first = phases.split(/\n      - name: /)[1];
  assert.match(first, /^"\[Hooks\] Arm git hooks"/);
  assert.match(first, /cd "\$\{SRCROOT\}\/\.\."\n\s+\/bin\/sh scripts\/build\/install-git-hooks\.sh --ensure\n/);
  // The key is read from the parsed YAML by the check itself (yq, else ruby): at 1156a385 it sat at the end of a
  // comment line and a text match passed it. Review hooks-r3 blocker 1: a direct yq call failed on a Mac with only ruby.
  const checkEnv = { ...env, PARENTODO_CHECK_ROOT: path.join(scriptsRoot, "..") };
  const check = spawnSync("bash", [path.join(scriptsRoot, "verify", "checks.d", "12-project-yml.sh"), "--all"], { encoding: "utf8", env: checkEnv });
  assert.equal(check.status, 0, output(check));
});

// Review N1 (hooks-focus-r2): a clone where nobody builds the app stayed unarmed. The SessionStart hook in
// .claude/settings.json arms it when an agent session starts; this runs that exact command in an unarmed clone.
test("the Claude Code SessionStart hook arms an unarmed clone, is silent on an armed one, and fails loud", (t) => {
  const settings = JSON.parse(fs.readFileSync(path.join(scriptsRoot, "..", ".claude", "settings.json"), "utf8"));
  const entry = settings.hooks.SessionStart.find((e) => e.hooks.some((h) => /install-git-hooks\.sh --ensure/.test(h.command)));
  assert.ok(entry, "no SessionStart hook runs install-git-hooks.sh --ensure");
  assert.ok(entry.matcher === undefined || /\bstartup\b/.test(entry.matcher) && /\bresume\b/.test(entry.matcher), entry.matcher);
  const command = entry.hooks.find((h) => /install-git-hooks/.test(h.command)).command;

  const { repo, git } = repoWithRemote(t);
  fs.cpSync(path.join(scriptsRoot, "build", "git-hooks"), path.join(repo, "scripts/build/git-hooks"), { recursive: true });
  for (const file of ["install-git-hooks.sh", "build/install-git-hooks.sh"]) fs.copyFileSync(path.join(scriptsRoot, file), path.join(repo, "scripts", file));
  git("config", "--unset", "core.hooksPath");
  // Claude Code runs hooks in the session's current directory, not the project root (hooks review r3 nit 3), so the
  // first run starts outside any checkout.
  const outside = fs.mkdtempSync(path.join(os.tmpdir(), "parentodo-no-git-"));
  t.after(() => fs.rmSync(outside, { recursive: true, force: true }));
  const hook = (cwd = repo) => spawnSync("sh", ["-c", command], { cwd, encoding: "utf8", env: { ...env, CLAUDE_PROJECT_DIR: repo } });

  const armed = hook(outside);
  assert.equal(armed.status, 0, output(armed));
  assert.equal(git("config", "core.hooksPath").stdout.trim(), "scripts/build/git-hooks");
  const again = hook();
  assert.equal(again.status, 0);
  assert.equal(output(again), "");

  git("config", "--unset", "core.hooksPath");
  fs.rmSync(path.join(repo, "scripts/build/git-hooks/pre-push"));
  const broken = hook();
  assert.equal(broken.status, 2, "exit 2 makes Claude Code show the error to the user");
  assert.match(broken.stderr, /\[HOOKS\]/);
});

// Review probe B6, second half: nothing armed a fresh clone. The Xcode build phase and the SessionStart hook call this.
test("install-git-hooks.sh --ensure arms the clone that holds it from any cwd, says nothing on an armed one, and passes as an exported copy", (t) => {
  const { repo, git } = repoWithRemote(t);
  fs.cpSync(path.join(scriptsRoot, "build", "git-hooks"), path.join(repo, "scripts/build/git-hooks"), { recursive: true });
  fs.copyFileSync(path.join(scriptsRoot, "build", "install-git-hooks.sh"), path.join(repo, "scripts/build/install-git-hooks.sh"));
  const ensure = (cwd) => spawnSync("sh", [path.join(repo, "scripts/build/install-git-hooks.sh"), "--ensure"], { cwd, encoding: "utf8", env });

  const outside = fs.mkdtempSync(path.join(os.tmpdir(), "parentodo-no-git-"));
  t.after(() => fs.rmSync(outside, { recursive: true, force: true }));
  git("config", "core.hooksPath", ".githooks");
  const armed = ensure(outside);
  assert.equal(armed.status, 0, output(armed));
  assert.match(armed.stdout, /note: \[HOOKS\] armed the git hooks of this clone \(core\.hooksPath=scripts\/build\/git-hooks\)\./);
  assert.equal(git("config", "core.hooksPath").stdout.trim(), "scripts/build/git-hooks");

  const again = ensure(repo);
  assert.equal(again.status, 0);
  assert.equal(output(again), "");

  assert.equal(output(ensure(path.join(repo, "scripts"))), "");

  fs.copyFileSync(path.join(scriptsRoot, "build", "install-git-hooks.sh"), path.join(outside, "install-git-hooks.sh"));
  const exported = spawnSync("sh", [path.join(outside, "install-git-hooks.sh"), "--ensure"], { cwd: outside, encoding: "utf8", env });
  assert.equal(exported.status, 0);
  assert.equal(output(exported), "");

  fs.rmSync(path.join(repo, "scripts/build/git-hooks/pre-push"));
  const broken = ensure(repo);
  assert.equal(broken.status, 1);
  assert.match(output(broken), /\[HOOKS\] scripts\/build\/git-hooks\/pre-push is missing or not executable|error: \[HOOKS\] the git hooks of this clone could not be armed/);
});
