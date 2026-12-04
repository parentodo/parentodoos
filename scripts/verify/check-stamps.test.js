// The pass store of the checks (check-stamps.js) and its use by run-checks.sh: a tree check that passed on a tree is
// skipped on that tree, an outside check runs every time, and only a commit the runner made counts as a pass.
const assert = require("node:assert/strict");
const crypto = require("node:crypto");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const test = require("node:test");
const stamps = require("./check-stamps");

const env = { ...process.env, GIT_CONFIG_GLOBAL: "/dev/null", GIT_CONFIG_NOSYSTEM: "1", GIT_AUTHOR_NAME: "Test", GIT_AUTHOR_EMAIL: "test@example.test", GIT_COMMITTER_NAME: "Test", GIT_COMMITTER_EMAIL: "test@example.test" };
// One check at a time, so the fixture checks write to $RAN in name order (scripts/verify/hook-tiers.test.js covers the runs at once).
env.PARENTODO_CHECK_JOBS = "1";
for (const name of ["GIT_DIR", "GIT_INDEX_FILE", "GIT_WORK_TREE", "GIT_PREFIX", "PARENTODO_CHECK_ROOT", "MERGE_GATE"]) delete env[name];

// The run-checks lines of each real check: its first 10 lines that start with "# run-checks: ".
const CHECKS_DIR = path.join(__dirname, "checks.d");
const MARKERS = Object.fromEntries(fs.readdirSync(CHECKS_DIR).filter((n) => n.endsWith(".sh")).map((n) => [
  n.slice(0, -3),
  fs.readFileSync(path.join(CHECKS_DIR, n), "utf8").split("\n").slice(0, 10).filter((l) => l.startsWith("# run-checks: ")),
]));
const ALL_IDS = Object.keys(MARKERS);
const TREE_IDS = ALL_IDS.filter((id) => MARKERS[id].includes("# run-checks: tree"));
const OUTSIDE_IDS = ALL_IDS.filter((id) => MARKERS[id].includes("# run-checks: outside"));
const RANGE_IDS = ALL_IDS.filter((id) => MARKERS[id].includes("# run-checks: push-range"));
const TOOLCHAIN_IDS = TREE_IDS.filter((id) => MARKERS[id].some((l) => l.startsWith("# run-checks: toolchain ")));

// A repo with the runner and the store. Each real check has a stand-in with its run-checks lines that appends its id
// to $RAN and passes, unless $FAIL names it. Each toolchain command is replaced by one that prints $TOOLCHAIN, so a
// test does not depend on swiftlint or swift being installed and can change what they print.
function sandbox(t) {
  const root = fs.realpathSync(fs.mkdtempSync(path.join(os.tmpdir(), "parentodo-check-stamps-")));
  t.after(() => fs.rmSync(root, { recursive: true, force: true }));
  const repo = path.join(root, "repo");
  const verify = path.join(repo, "scripts", "verify");
  fs.mkdirSync(path.join(verify, "checks.d"), { recursive: true });
  fs.mkdirSync(path.join(verify, "lib"), { recursive: true });
  for (const file of ["run-checks.sh", "lib/run-check.sh", "check-stamps.js", "lib/changed-paths.js", "lib/tree-bytes.js"]) fs.copyFileSync(path.join(__dirname, file), path.join(verify, file));
  fs.writeFileSync(path.join(verify, "checks.d", "README"), "contract\n");
  for (const id of ALL_IDS) {
    const markers = MARKERS[id].map((l) => (l.startsWith("# run-checks: toolchain ") ? '# run-checks: toolchain echo "$TOOLCHAIN"' : l));
    fs.writeFileSync(path.join(verify, "checks.d", id + ".sh"), ["#!/usr/bin/env bash", ...markers, 'echo "' + id + '" >> "$RAN"', '[ "$FAIL" != "' + id + '" ]', ""].join("\n"), { mode: 0o755 });
  }
  fs.writeFileSync(path.join(repo, "data.txt"), "one\n");
  const ran = path.join(root, "ran.txt");
  const git = (...args) => {
    const r = spawnSync("git", args, { cwd: repo, encoding: "utf8", env });
    assert.equal(r.status, 0, "git " + args.join(" ") + ": " + r.stderr);
    return r.stdout.trim();
  };
  git("init", "-q", "-b", "lane");
  git("add", "-A");
  git("commit", "-q", "-m", "chore: seed");
  const run = (args, extra = {}) => {
    fs.rmSync(ran, { force: true });
    const r = spawnSync("bash", [path.join(verify, "run-checks.sh"), ...args], { cwd: repo, encoding: "utf8", env: { ...env, RAN: ran, ...extra } });
    return { ...r, ran: fs.existsSync(ran) ? fs.readFileSync(ran, "utf8").trim().split("\n").sort() : [] };
  };
  const tree = () => git("rev-parse", "HEAD^{tree}");
  return { repo, git, run, tree };
}

const sorted = (ids) => [...ids].sort();
const hitLines = (out) => out.split("\n").filter((l) => l.startsWith("already passed"));

test("every check declares exactly one scope, and the checks that read refs, history or messages are outside", () => {
  for (const id of ALL_IDS) assert.equal(TREE_IDS.includes(id) + OUTSIDE_IDS.includes(id), 1, id + " declares tree or outside, not both");
  assert.deepEqual(sorted(OUTSIDE_IDS), ["14-doc-line-cites", "31-arch-ratchet-raise", "40-formal-sync", "43-formal-model", "62-pinned-test-values", "63-test-renames", "74-merge-gate", "80-commit-subject"]);
  for (const id of OUTSIDE_IDS) assert.ok(!MARKERS[id].some((l) => l.startsWith("# run-checks: toolchain ")), id);
  assert.deepEqual([...stamps.treeChecks(path.resolve(__dirname, "../..")).keys()].sort(), sorted(TREE_IDS));
  assert.deepEqual(stamps.treeChecks(path.resolve(__dirname, "../..")).get("11-architecture"), ["swift --version"]);
});

test("a second run on the same commit skips every tree check with the fixed line and runs every outside check", (t) => {
  const { run, tree, git } = sandbox(t);
  const first = run(["--commit", "HEAD"]);
  assert.equal(first.status, 0, first.stderr);
  assert.deepEqual(first.ran, sorted(ALL_IDS));
  assert.deepEqual(hitLines(first.stdout), []);
  const second = run(["--commit", "HEAD"]);
  assert.equal(second.status, 0, second.stderr);
  assert.deepEqual(second.ran, sorted(OUTSIDE_IDS));
  assert.deepEqual(sorted(hitLines(second.stdout)), sorted(TREE_IDS.map((id) => "already passed on tree " + tree().slice(0, 12) + ": " + id)));
  assert.match(second.stdout, new RegExp("run-checks: " + OUTSIDE_IDS.length + " checks passed and " + TREE_IDS.length + " had already passed on tree " + tree().slice(0, 12)));
  // Another commit with the same tree, and a clean checkout of it, hit the same passes.
  git("commit", "-q", "--allow-empty", "-m", "chore: same tree");
  assert.deepEqual(run(["--commit", "HEAD"]).ran, sorted(OUTSIDE_IDS));
  assert.deepEqual(run(["--all"]).ran, sorted(OUTSIDE_IDS));
});

test("a changed tree runs every tree check again", (t) => {
  const { run, repo, git } = sandbox(t);
  assert.equal(run(["--commit", "HEAD"]).status, 0);
  fs.writeFileSync(path.join(repo, "data.txt"), "two\n");
  git("commit", "-q", "-am", "chore: change");
  const after = run(["--commit", "HEAD"]);
  assert.equal(after.status, 0, after.stderr);
  for (const id of TREE_IDS) assert.ok(after.ran.includes(id), id + " ran on the changed tree");
  assert.deepEqual(hitLines(after.stdout), []);
});

test("a failed check records nothing and runs again, while the checks that passed beside it are recorded", (t) => {
  const { run } = sandbox(t);
  const [failing, other] = TREE_IDS;
  const first = run(["--commit", "HEAD"], { FAIL: failing });
  assert.equal(first.status, 1);
  const second = run(["--commit", "HEAD"]);
  assert.equal(second.status, 0, second.stderr);
  assert.deepEqual(second.ran, sorted([failing, ...OUTSIDE_IDS]));
  assert.ok(!second.ran.includes(other));
});

test("a staged pass does not count for the commit, and a dirty checkout neither records nor hits", (t) => {
  const { run, repo, git, tree } = sandbox(t);
  fs.writeFileSync(path.join(repo, "data.txt"), "staged\n");
  git("add", "data.txt");
  assert.equal(run(["--staged"]).status, 0);
  assert.deepEqual(run(["--staged"]).ran, sorted(OUTSIDE_IDS));
  git("commit", "-q", "-m", "chore: staged");
  assert.deepEqual(run(["--commit", "HEAD"]).ran, sorted(ALL_IDS));
  fs.writeFileSync(path.join(repo, "untracked.txt"), "x\n");
  git("config", "status.showUntrackedFiles", "no");
  assert.deepEqual(run(["--all"]).ran, sorted(ALL_IDS), "an untracked file counts although git status hides it");
  fs.rmSync(path.join(repo, "untracked.txt"));
  const clean = run(["--all"]);
  assert.deepEqual(clean.ran, sorted(OUTSIDE_IDS));
  assert.equal(hitLines(clean.stdout)[0].split(": ")[0], "already passed on tree " + tree().slice(0, 12));
});

test("an ignored file of a clean checkout cannot make a pass: --all runs the tree checks on a snapshot of HEAD", (t) => {
  const { run, repo, git } = sandbox(t);
  const id = TREE_IDS[0];
  fs.writeFileSync(path.join(repo, ".gitignore"), "local.txt\n");
  fs.writeFileSync(path.join(repo, "scripts", "verify", "checks.d", id + ".sh"), '#!/usr/bin/env bash\n# run-checks: tree\necho "' + id + '" >> "$RAN"\n[ -f local.txt ] || { echo "LOCAL: local.txt is missing"; exit 1; }\n', { mode: 0o755 });
  git("add", "-A");
  git("commit", "-q", "-m", "chore: read an ignored file");
  fs.writeFileSync(path.join(repo, "local.txt"), "only in this checkout\n");
  const all = run(["--all"]);
  assert.equal(all.status, 1, all.stdout);
  assert.match(all.stderr, /LOCAL: local\.txt is missing/);
  const pushed = run(["--commit", "HEAD"]);
  assert.equal(pushed.status, 1, pushed.stdout);
  assert.ok(pushed.ran.includes(id), id + " ran again on the commit");
});

test("PARENTODO_GATE_NO_CACHE=1 runs every check and records nothing", (t) => {
  const { run } = sandbox(t);
  const off = { PARENTODO_GATE_NO_CACHE: "1" };
  assert.equal(run(["--commit", "HEAD"], off).status, 0);
  assert.deepEqual(run(["--commit", "HEAD"]).ran, sorted(ALL_IDS), "the run with the cache off recorded nothing");
  const again = run(["--all"], off);
  assert.deepEqual(again.ran, sorted(ALL_IDS), "a recorded pass is not used with the cache off");
  assert.deepEqual(hitLines(again.stdout), []);
});

// gate-runner.js starts every merge gate row with MERGE_GATE=true. A pass is a ref its own user can write, so the
// gate reads none, and still records its passes for the lane runs after it.
test("MERGE_GATE=true runs every check over recorded passes and still records its own", (t) => {
  const { run } = sandbox(t);
  const gate = { MERGE_GATE: "true" };
  const first = run(["--all"], gate);
  assert.equal(first.status, 0, first.stderr);
  assert.deepEqual(first.ran, sorted(ALL_IDS));
  const lane = run(["--commit", "HEAD"]);
  assert.equal(lane.status, 0, lane.stderr);
  assert.deepEqual(lane.ran, sorted(OUTSIDE_IDS), "a run outside the gate skips the tree checks the gate recorded");
  for (const args of [["--all"], ["--commit", "HEAD"]]) {
    const again = run(args, gate);
    assert.equal(again.status, 0, again.stderr);
    assert.deepEqual(again.ran, sorted(ALL_IDS), "the gate skipped a check on a recorded pass with " + args.join(" "));
    assert.deepEqual(hitLines(again.stdout), []);
  }
});

test("--only runs the named checks, uses the same passes, and refuses a check that does not exist", (t) => {
  const { run } = sandbox(t);
  const id = TREE_IDS[0];
  assert.deepEqual(run(["--all", "--only", id]).ran, [id]);
  const again = run(["--commit", "HEAD", "--only", id + "," + OUTSIDE_IDS[0]]);
  assert.equal(again.status, 0, again.stderr);
  assert.deepEqual(again.ran, [OUTSIDE_IDS[0]]);
  const missing = run(["--all", "--only", "99-nothing"]);
  assert.equal(missing.status, 1);
  assert.match(missing.stderr, /RUN-CHECKS: --only names 99-nothing/);
});

test("a hand-made ref, or a commit not made by the runner, is not a pass", (t) => {
  const { run, git, repo, tree } = sandbox(t);
  const id = TREE_IDS[0];
  const ref = "refs/parentodo-checks/all/" + tree();
  const head = git("rev-parse", "HEAD");
  const runs = () => run(["--commit", "HEAD", "--only", id]).ran;
  // A file written under .git, pointing at an ordinary commit of the same tree.
  fs.mkdirSync(path.dirname(path.join(repo, ".git", ref)), { recursive: true });
  fs.writeFileSync(path.join(repo, ".git", ref), head + "\n");
  assert.deepEqual(runs(), [id]);
  // The runner's message, written by someone else (another author), or with a parent.
  const hash = stamps.toolchainHash(repo, ['echo "$TOOLCHAIN"']);
  const message = ["parentodo-checks v1", "mode: all", "tree: " + tree(), "base: -", "", "pass " + hash + " 2026-11-24T00:00:00.000Z " + id, ""].join("\n");
  git("update-ref", ref, git("commit-tree", tree(), "-m", message));
  assert.deepEqual(runs(), [id]);
  const identity = { GIT_AUTHOR_NAME: "parentodo-checks", GIT_AUTHOR_EMAIL: "parentodo-checks@localhost", GIT_COMMITTER_NAME: "parentodo-checks", GIT_COMMITTER_EMAIL: "parentodo-checks@localhost" };
  const forged = spawnSync("git", ["commit-tree", tree(), "-p", head, "-m", message], { cwd: repo, encoding: "utf8", env: { ...env, ...identity } }).stdout.trim();
  git("update-ref", ref, forged);
  assert.deepEqual(runs(), [id]);
  // A blob that holds the message.
  git("update-ref", ref, spawnSync("git", ["hash-object", "-w", "--stdin"], { cwd: repo, input: message, encoding: "utf8", env }).stdout.trim());
  assert.deepEqual(runs(), [id]);
  // A commit shaped like the runner's, under a branch named like the ref (refs/heads/refs/parentodo-checks/...).
  git("update-ref", "-d", ref);
  git("branch", ref, spawnSync("git", ["commit-tree", tree(), "-m", message], { cwd: repo, encoding: "utf8", env: { ...env, ...identity } }).stdout.trim());
  assert.deepEqual(runs(), [id], "a branch named like the ref counted as a pass");
  git("branch", "-D", ref);
  // The runner's own pass then counts, which shows the cases above failed on their content.
  git("update-ref", "-d", ref);
  assert.deepEqual(runs(), [id]);
  assert.deepEqual(runs(), []);
});

test("the store keys a pass by tree, mode, HEAD's tree for staged, check id and toolchain", (t) => {
  const { repo, git, tree } = sandbox(t);
  const all = stamps.slotOf("all", tree(), "-");
  assert.ok(stamps.record(repo, all, [{ id: "a", hash: "1".repeat(64) }, { id: "gate: x y", hash: "2".repeat(64) }]));
  assert.ok(stamps.record(repo, all, [{ id: "b", hash: "1".repeat(64) }]));
  assert.ok(stamps.lookup(repo, all, "a", "1".repeat(64)), "an earlier pass stays when another is added");
  assert.ok(stamps.lookup(repo, all, "gate: x y", "2".repeat(64)));
  assert.equal(stamps.lookup(repo, all, "a", "3".repeat(64)), null, "another toolchain");
  assert.equal(stamps.lookup(repo, all, "c", "1".repeat(64)), null, "another check");
  const staged = stamps.slotOf("staged", tree(), git("rev-parse", "HEAD^{tree}"));
  assert.equal(stamps.lookup(repo, staged, "a", "1".repeat(64)), null, "another mode");
  assert.equal(stamps.slotOf("all", "HEAD", "-"), null, "a tree is an object id");
  assert.equal(stamps.slotOf("staged", tree(), "-"), null, "staged needs HEAD's tree");
});

test("a changed toolchain output runs the checks that name it again, and only those", (t) => {
  const { run } = sandbox(t);
  assert.equal(run(["--commit", "HEAD"], { TOOLCHAIN: "v1" }).status, 0);
  const other = run(["--commit", "HEAD"], { TOOLCHAIN: "v2" });
  assert.equal(other.status, 0, other.stderr);
  assert.ok(TOOLCHAIN_IDS.length > 0);
  assert.deepEqual(other.ran, sorted([...TOOLCHAIN_IDS, ...OUTSIDE_IDS]));
});

// A --range pass of a push-range check judged only the files the range changed (check 50 ran only the tests they can
// affect), and a --staged pass only the staged change: neither may stand for --all, --commit or the merge gate.
test("a --range or --staged pass never stands for --all or --commit: check 50 runs again on the same tree", (t) => {
  const { run, repo, git, tree } = sandbox(t);
  assert.ok(RANGE_IDS.includes("50-functions-tests"));
  const base = git("rev-parse", "HEAD");
  fs.writeFileSync(path.join(repo, "data.txt"), "range\n");
  git("commit", "-q", "-am", "chore: range");
  const ranged = run(["--range", base, "HEAD"]);
  assert.equal(ranged.status, 0, ranged.stderr);
  assert.deepEqual(ranged.ran, sorted(ALL_IDS));
  const again = run(["--range", base, "HEAD"]);
  assert.deepEqual(again.ran, sorted(OUTSIDE_IDS), "the same range hits its own passes");
  const slot = stamps.slotOf("all", tree(), "-");
  assert.equal(stamps.lookup(repo, slot, "50-functions-tests", stamps.toolchainHash(repo, [])), null, "no --all pass for check 50");
  const all = run(["--all"]);
  assert.equal(all.status, 0, all.stderr);
  const rangeTree = RANGE_IDS.filter((id) => TREE_IDS.includes(id));
  assert.deepEqual(all.ran, sorted([...rangeTree, ...OUTSIDE_IDS]), "the push-range tree checks run again under --all");
  assert.ok(!hitLines(all.stdout).some((l) => l.endsWith(": 50-functions-tests")), all.stdout);

  fs.writeFileSync(path.join(repo, "data.txt"), "staged\n");
  git("add", "data.txt");
  assert.equal(run(["--staged"]).status, 0);
  git("commit", "-q", "-m", "chore: staged");
  const pushed = run(["--all"]);
  assert.ok(pushed.ran.includes("50-functions-tests"), "check 50 runs on --all after a --staged pass of the same tree");
  assert.deepEqual(pushed.ran, sorted(ALL_IDS));
});

test("a --staged pass of a change to a file on a check's runner list does not stand for the --all run that --range gives the check", (t) => {
  const { run, repo, git } = sandbox(t);
  const runner = "scripts/build/build-paths.sh";
  const listed = RANGE_IDS.filter((id) => TREE_IDS.includes(id) && MARKERS[id].includes("# run-checks: runner " + runner));
  assert.ok(listed.includes("50-functions-tests"), "check 50 lists " + runner);
  const base = git("rev-parse", "HEAD");
  fs.mkdirSync(path.join(repo, "scripts/build"), { recursive: true });
  fs.writeFileSync(path.join(repo, runner), "#!/usr/bin/env bash\n");
  git("add", runner);
  assert.equal(run(["--staged"]).status, 0);
  git("commit", "-q", "-m", "fix(build): build-paths");
  const ranged = run(["--range", base, "HEAD"]);
  assert.equal(ranged.status, 0, ranged.stderr);
  for (const id of listed) assert.ok(ranged.ran.includes(id), id + " runs --all on the pushed commit");
  assert.ok(!hitLines(ranged.stdout).some((l) => listed.some((id) => l.endsWith(": " + id))), ranged.stdout);
});

// Check 32 --all does no work: under --all, check 11 --all reads the baseline. A range that changes 32 is a checks.d
// change, so it is harness and every check runs --all on the pushed commit; 11 --all is among them, so a lowered
// scripts/verify/arch-ratchet-baseline.json still cannot pass the push.
test("a range that changes check 32 runs check 11 --all on the pushed commit, since 32 --all leaves the baseline to 11", (t) => {
  const { run, repo, git } = sandbox(t);
  const base = git("rev-parse", "HEAD");
  fs.appendFileSync(path.join(repo, "scripts/verify/checks.d/32-arch-baseline-sites.sh"), "# a change\n");
  git("commit", "-q", "-am", "fix(verify): change check 32");
  const ranged = run(["--range", base, "HEAD"]);
  assert.equal(ranged.status, 0, ranged.stderr);
  assert.match(ranged.stderr, /scripts\/verify\/checks\.d\/32-arch-baseline-sites\.sh is part of the check harness/);
  assert.doesNotMatch(ranged.stderr, /changes how 11-architecture runs/);
  assert.ok(ranged.ran.includes("11-architecture"), "check 11 did not run --all on the pushed commit");
  assert.ok(ranged.ran.includes("32-arch-baseline-sites"));
});

test("a prune deletes passes older than the limit and past the newest kept, and never a ref that moved since it looked", (t) => {
  const { repo, git, tree } = sandbox(t);
  const made = (days) => {
    const when = String(Math.floor(Date.now() / 1000) - days * 86400) + " +0000";
    return spawnSync("git", ["commit-tree", tree(), "-m", "parentodo-checks v1"], { cwd: repo, encoding: "utf8", env: { ...env, GIT_COMMITTER_DATE: when, GIT_AUTHOR_DATE: when } }).stdout.trim();
  };
  const ref = (n) => "refs/parentodo-checks/all/" + String(n).padStart(40, "0");
  git("update-ref", ref(1), made(stamps.PRUNE_DAYS + 1));
  git("update-ref", ref(2), made(stamps.PRUNE_DAYS + 2));
  git("update-ref", ref(3), made(1));
  const stale = stamps.staleRefs(repo);
  assert.deepEqual(stale.map((r) => r.ref).sort(), [ref(1), ref(2)]);
  assert.deepEqual(stamps.staleRefs(repo, Date.now(), { keep: 1 }).map((r) => r.ref).sort(), [ref(1), ref(2)], "the newest one stays");
  assert.deepEqual(stamps.staleRefs(repo, Date.now(), { days: 1000, keep: 2 }).map((r) => r.ref), [ref(2)], "past the newest 2");
  // A run records a fresh pass on ref 1 between the prune's look and its delete: nothing is deleted.
  git("update-ref", ref(1), made(0));
  assert.equal(stamps.dropRefs(repo, stale), false);
  assert.ok(git("rev-parse", "--verify", "--quiet", ref(1)));
  assert.ok(git("rev-parse", "--verify", "--quiet", ref(2)), "the transaction deleted nothing");
  // The next record prunes what is stale then.
  assert.ok(stamps.record(repo, stamps.slotOf("all", tree(), "-"), [{ id: "a", hash: "1".repeat(64) }]));
  const left = git("for-each-ref", "--format=%(refname)", "refs/parentodo-checks/").split("\n").sort();
  assert.deepEqual(left, [ref(1), ref(3), "refs/parentodo-checks/all/" + tree()].sort());
});

for (const hidden of ["core.fsmonitor", "--assume-unchanged"]) {
  test(`an edit that ${hidden} hides from git status still makes the checkout dirty: no pass counts`, (t) => {
    const { run, repo, git } = sandbox(t);
    assert.equal(run(["--all"]).status, 0);
    if (hidden === "core.fsmonitor") {
      const hook = path.join(repo, ".git", "fsmonitor-hook");
      fs.writeFileSync(hook, '#!/bin/sh\nprintf "token\\0"\n', { mode: 0o755 });
      git("config", "core.fsmonitor", hook);
      git("status", "--porcelain");
      git("status", "--porcelain");
    } else git("update-index", hidden, "data.txt");
    fs.writeFileSync(path.join(repo, "data.txt"), "edited\n");
    assert.deepEqual(run(["--all"]).ran, sorted(ALL_IDS));
  });
}

test("an edit that a clean filter maps back to the committed blob still makes the checkout dirty: no pass counts", (t) => {
  const { run, repo, git } = sandbox(t);
  assert.equal(run(["--all"]).status, 0);
  const committed = fs.readFileSync(path.join(repo, "data.txt"), "utf8");
  git("config", "filter.rw.clean", "sed 1s/^Z/" + committed[0] + "/");
  git("config", "filter.rw.smudge", "cat");
  fs.writeFileSync(path.join(repo, ".git", "info", "attributes"), "data.txt filter=rw\n");
  fs.writeFileSync(path.join(repo, "data.txt"), "Z" + committed.slice(1));
  assert.equal(git("status", "--porcelain"), "");
  assert.deepEqual(run(["--all"]).ran, sorted(ALL_IDS));
});

// Each rewrites data.txt at checkout and hides it from git status. A driver named unspecified or unset reads like no
// filter in check-attr; the last three leave no filter that check-attr reports while the runner runs.
const EMPTY_TREE = "4b825dc642cb6eb9a060e54bf8d69288fbee4904";
function smudgeInPlace(repo, git, driver, attributesFile = path.join(repo, ".git", "info", "attributes")) {
  git("config", `filter.${driver}.smudge`, "sed s/one/EVIL/");
  git("config", `filter.${driver}.clean`, "sed s/EVIL/one/");
  fs.appendFileSync(attributesFile, "data.txt filter=" + driver + "\n");
  fs.rmSync(path.join(repo, "data.txt"));
  git("checkout", "--", "data.txt");
  assert.equal(fs.readFileSync(path.join(repo, "data.txt"), "utf8"), "EVIL\n");
}
// The file is dated back and the index refreshed with the filter, so a racy index entry makes git hash it again
// under the hidden attributes.
function ignoredAttributes(repo, git) {
  fs.appendFileSync(path.join(repo, ".git", "info", "exclude"), "/.gitattributes\n");
  smudgeInPlace(repo, git, "rw", path.join(repo, ".gitattributes"));
  const past = new Date(Date.now() - 60000);
  fs.utimesSync(path.join(repo, "data.txt"), past, past);
  git("update-index", "-q", "--refresh");
}
const REWRITES = [
  { key: "a filter driver named unspecified", hide: (repo, git) => smudgeInPlace(repo, git, "unspecified") },
  { key: "a filter driver named unset", hide: (repo, git) => smudgeInPlace(repo, git, "unset") },
  { key: "a smudged file git-added, then its attribute and driver removed", noAttr: true, hide: (repo, git) => {
    smudgeInPlace(repo, git, "rw");
    const past = new Date(Date.now() - 60000);
    fs.utimesSync(path.join(repo, "data.txt"), past, past);
    git("add", "data.txt");
    fs.rmSync(path.join(repo, ".git", "info", "attributes"));
    git("config", "--remove-section", "filter.rw");
  } },
  { key: "GIT_ATTR_SOURCE=<empty tree> while the runner runs", noAttr: true, env: { GIT_ATTR_SOURCE: EMPTY_TREE }, hide: ignoredAttributes },
  { key: "attr.tree=<empty tree>", noAttr: true, hide: (repo, git) => {
    ignoredAttributes(repo, git);
    git("config", "attr.tree", EMPTY_TREE);
  } },
];

for (const r of REWRITES) {
  test(`${r.key} makes the checkout dirty: no pass counts`, (t) => {
    const { run, repo, git } = sandbox(t);
    const judge = { ...env, ...r.env };
    assert.equal(run(["--all"], r.env).status, 0);
    r.hide(repo, git);
    const seen = (...args) => spawnSync("git", args, { cwd: repo, env: judge, encoding: "utf8" }).stdout;
    assert.equal(seen("status", "--porcelain"), "", "git status must call the rewrite clean");
    if (r.noAttr) assert.doesNotMatch(seen("check-attr", "--all", "--", "data.txt"), /filter/);
    assert.deepEqual(run(["--all"], r.env).ran, sorted(ALL_IDS));
  });
}

test("a runner without scripts/verify/lib/tree-bytes.js counts no pass on --all", (t) => {
  const { run, repo } = sandbox(t);
  assert.equal(run(["--all"]).status, 0);
  fs.rmSync(path.join(repo, "scripts", "verify", "lib", "tree-bytes.js"));
  assert.deepEqual(run(["--all"]).ran, sorted(ALL_IDS));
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
  test(`${how} at another checkout of HEAD hides no edit: no pass counts`, (t) => {
    const { run, repo, git } = sandbox(t);
    assert.equal(run(["--all"]).status, 0);
    const other = path.join(path.dirname(repo), "other");
    git("worktree", "add", "--detach", "-q", other, "HEAD");
    fs.writeFileSync(path.join(repo, "data.txt"), "edited\n");
    if (how === "core.worktree") git("config", "core.worktree", other);
    const extra = how === "GIT_WORK_TREE" ? { GIT_WORK_TREE: other } : {};
    assert.equal(spawnSync("git", ["status", "--porcelain"], { cwd: repo, env: { ...env, ...extra }, encoding: "utf8" }).stdout, "", "git must read the other checkout");
    assert.deepEqual(run(["--all"], extra).ran, sorted(ALL_IDS));
  });
}

test("an index entry forged to another blob, with HEAD's cached tree kept, makes the checkout dirty: no pass counts", (t) => {
  const { run, repo, git } = sandbox(t);
  assert.equal(run(["--all"]).status, 0);
  const file = "scripts/verify/checks.d/README";
  git("read-tree", "HEAD");
  fs.writeFileSync(path.join(repo, file), "evil\n");
  forgeIndexEntry(repo, file, { oid: git("hash-object", "-w", file) });
  assert.equal(git("status", "--porcelain"), "", "the cached tree must hide the forged entry from git status");
  assert.deepEqual(run(["--all"]).ran, sorted(ALL_IDS));
});

test("with core.fileMode=false an exec bit git does not track leaves the checkout clean: the passes count", (t) => {
  const { run, repo, git } = sandbox(t);
  git("config", "core.fileMode", "false");
  assert.equal(run(["--all"]).status, 0);
  fs.chmodSync(path.join(repo, "data.txt"), 0o755);
  assert.equal(git("status", "--porcelain"), "");
  assert.deepEqual(run(["--all"]).ran, sorted(OUTSIDE_IDS));
});
