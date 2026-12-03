// The hook tiers: the commit hook (run-checks.sh --staged and --commit-msg) leaves the checks that
// scripts/verify/check-tiers.txt lists to pre-push; --commit, --range and --all run every check.
const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const test = require("node:test");

const TIERS = "scripts/verify/check-tiers.txt";
const env = { ...process.env, GIT_CONFIG_GLOBAL: "/dev/null", GIT_CONFIG_NOSYSTEM: "1", GIT_AUTHOR_NAME: "Test", GIT_AUTHOR_EMAIL: "test@example.test", GIT_COMMITTER_NAME: "Test", GIT_COMMITTER_EMAIL: "test@example.test" };
for (const name of ["GIT_DIR", "GIT_INDEX_FILE", "GIT_WORK_TREE", "GIT_PREFIX", "PARENTODO_CHECK_ROOT", "PARENTODO_HOOK"]) delete env[name];
// One check at a time, so the order in which the fixture checks write to $RAN is their name order.
env.PARENTODO_CHECK_JOBS = "1";

const CONTENT_CHECK = 'if grep -q FORBIDDEN "$PARENTODO_CHECK_ROOT/data.txt"; then echo "DEMO: forbidden text at data.txt:1. Fix: remove it."; exit 1; fi';
const MARK = (name) => 'echo "' + name + ' $1" >> "$RAN"';

// A git repo with a copy of the runner, a checks.d of its own and the given files, all committed.
function sandbox(t, checks, files = {}) {
  const root = fs.realpathSync(fs.mkdtempSync(path.join(os.tmpdir(), "parentodo-hook-tiers-")));
  t.after(() => fs.rmSync(root, { recursive: true, force: true }));
  const repo = path.join(root, "repo");
  const ran = path.join(root, "ran.txt");
  const verify = path.join(repo, "scripts", "verify");
  fs.mkdirSync(path.join(verify, "checks.d"), { recursive: true });
  fs.mkdirSync(path.join(verify, "lib"));
  for (const file of ["run-checks.sh", "lib/run-check.sh", "lib/changed-paths.js", "lib/tree-bytes.js"]) fs.copyFileSync(path.join(__dirname, file), path.join(verify, file));
  fs.writeFileSync(path.join(verify, "checks.d", "README"), "contract\n");
  fs.writeFileSync(path.join(repo, "data.txt"), "clean\n");
  for (const [name, body] of Object.entries(checks)) fs.writeFileSync(path.join(verify, "checks.d", name), "#!/usr/bin/env bash\n" + body + "\n", { mode: 0o755 });
  const put = (rel, text) => {
    fs.mkdirSync(path.dirname(path.join(repo, rel)), { recursive: true });
    fs.writeFileSync(path.join(repo, rel), text);
  };
  for (const [rel, text] of Object.entries(files)) put(rel, text);
  const git = (...args) => {
    const result = spawnSync("git", args, { cwd: repo, encoding: "utf8", env });
    assert.equal(result.status, 0, "git " + args.join(" ") + ": " + result.stderr);
    return result.stdout.trim();
  };
  git("init", "-q", "-b", "lane");
  git("add", "-A");
  git("commit", "-q", "-m", "chore: seed");
  const run = (args, extra = {}) => spawnSync("bash", [path.join(verify, "run-checks.sh"), ...args], { cwd: repo, encoding: "utf8", env: { ...env, RAN: ran, ...extra } });
  const lines = () => (fs.existsSync(ran) ? fs.readFileSync(ran, "utf8").trim().split("\n") : []);
  return { root, repo, git, run, lines, put };
}

const listed = (text) => text.split("\n").filter((line) => line && !line.startsWith("#")).map((line) => line.split("\t")[0]);

// A check that moves to the push tier no longer stops a commit, so the set is pinned here, apart from the file.
test("check-tiers.txt leaves exactly the build, checker, model and test checks to pre-push", () => {
  const ids = listed(fs.readFileSync(path.join(__dirname, "check-tiers.txt"), "utf8"));
  assert.deepEqual(ids.sort(), ["11-architecture", "32-arch-baseline-sites", "43-formal-model", "50-functions-tests"]);
  for (const id of ids) assert.ok(fs.existsSync(path.join(__dirname, "checks.d", id + ".sh")), id);
});

test("--staged refuses a staged violation of a commit-tier check, leaves a listed check to pre-push and names it; --commit and --range run it", (t) => {
  const { repo, git, run, lines } = sandbox(t, { "10-content.sh": CONTENT_CHECK, "50-slow.sh": MARK("slow") }, { [TIERS]: "# id<TAB>reason\n50-slow\truns tests\n" });
  const base = git("rev-parse", "HEAD");
  fs.writeFileSync(path.join(repo, "data.txt"), "FORBIDDEN\n");
  git("add", "data.txt");
  const refused = run(["--staged"]);
  assert.equal(refused.status, 1, refused.stdout);
  assert.match(refused.stderr, /DEMO: forbidden text at data\.txt:1/);

  fs.writeFileSync(path.join(repo, "data.txt"), "second\n");
  git("add", "data.txt");
  const staged = run(["--staged"]);
  assert.equal(staged.status, 0, staged.stderr);
  assert.equal(staged.stdout, "run-checks: pre-push runs 50-slow (scripts/verify/check-tiers.txt)\nrun-checks: 1 checks passed (--staged on the staged content)\n");
  assert.deepEqual(lines(), [], "the listed check ran at --staged");

  git("commit", "-q", "-m", "feat: second");
  const commit = run(["--commit", "HEAD"]);
  assert.equal(commit.status, 0, commit.stderr);
  assert.match(commit.stdout, /run-checks: 2 checks passed \(--commit on commit /);
  assert.doesNotMatch(commit.stdout, /pre-push runs/);
  const range = run(["--range", base, "HEAD"]);
  assert.equal(range.status, 0, range.stderr);
  assert.match(range.stdout, /run-checks: 2 checks passed \(--range on range /);
  assert.deepEqual(lines(), ["slow --all", "slow --all"]);
});

test("--commit-msg leaves a listed check to pre-push too", (t) => {
  const reads = (name) => "# run-checks: commit-msg\n" + MARK(name);
  const { repo, run, lines } = sandbox(t, { "50-slow.sh": reads("slow"), "80-message.sh": reads("message") }, { [TIERS]: "50-slow\truns tests\n" });
  fs.writeFileSync(path.join(repo, "msg.txt"), "feat: a\n");
  const result = run(["--commit-msg", "msg.txt"]);
  assert.equal(result.status, 0, result.stderr);
  assert.deepEqual(lines(), ["message --commit-msg"]);
});

test("a tree without check-tiers.txt runs every check at --staged", (t) => {
  const { run, lines } = sandbox(t, { "10-content.sh": CONTENT_CHECK, "50-slow.sh": MARK("slow") });
  const result = run(["--staged"]);
  assert.equal(result.status, 0, result.stderr);
  assert.deepEqual(lines(), ["slow --staged"]);
});

test("check-tiers.txt that names no check, or holds a line of another form, fails every run with the line to fix", (t) => {
  const bad = {
    "10-content\treads data\n99-gone\truns tests\n": /^RUN-CHECKS: check-tiers\.txt names 99-gone, but .* has no scripts\/verify\/checks\.d\/99-gone\.sh.* at scripts\/verify\/check-tiers\.txt:2\. Fix: /m,
    "# why\n\n10-content reads data\n": /^RUN-CHECKS: .*"<check-id><TAB><reason>".* at scripts\/verify\/check-tiers\.txt:3\. Fix: /m,
    "10-content\t\n": /^RUN-CHECKS: .* at scripts\/verify\/check-tiers\.txt:1\. Fix: /m,
  };
  for (const [text, message] of Object.entries(bad)) {
    const { run } = sandbox(t, { "10-content.sh": CONTENT_CHECK, "20-other.sh": "exit 0" }, { [TIERS]: text });
    for (const args of [["--staged"], ["--commit", "HEAD"], ["--range", "HEAD", "HEAD"], ["--all"]]) {
      const result = run(args);
      assert.equal(result.status, 1, JSON.stringify(text) + " " + args[0] + ": " + result.stdout);
      assert.match(result.stderr, message, args[0]);
      assert.doesNotMatch(result.stdout, /checks passed/);
    }
  }
});

test("--except runs every check but the named ones, and an id with no check fails the run", (t) => {
  const { run, lines } = sandbox(t, { "10-a.sh": MARK("a"), "20-b.sh": MARK("b"), "30-c.sh": MARK("c") });
  const one = run(["--all", "--except", "20-b"]);
  assert.equal(one.status, 0, one.stderr);
  assert.match(one.stdout, /run-checks: 2 checks passed/);
  const two = run(["--commit", "HEAD", "--except", "10-a,30-c"]);
  assert.equal(two.status, 0, two.stderr);
  assert.match(two.stdout, /run-checks: 1 checks passed \(--commit on commit /);
  assert.deepEqual(lines(), ["a --all", "c --all", "b --all"]);
  const gone = run(["--commit", "HEAD", "--except", "10-a,99-gone"]);
  assert.equal(gone.status, 1);
  assert.match(gone.stderr, /^RUN-CHECKS: --except names 99-gone, but .* has no scripts\/verify\/checks\.d\/99-gone\.sh.* Fix: /m);
  assert.equal(run(["--commit-msg", "data.txt", "--except", "10-a"]).status, 2);
  assert.equal(run(["--all", "--except"]).status, 2);
  assert.deepEqual(lines(), ["a --all", "c --all", "b --all"]);
});

// The gate set: what the rows of a merge gate tier run through run-checks.sh, whatever the row text is.
const { GATES } = require("./diff-risk");
const ROOT = path.resolve(__dirname, "../..");
const CHECKS_DIR = path.join(__dirname, "checks.d");
const everyCheck = () => fs.readdirSync(CHECKS_DIR).filter((name) => name !== "README").map((name) => name.replace(/\.sh$/, "")).sort();
const shellCode = (rel) => (fs.existsSync(path.join(ROOT, rel)) ? fs.readFileSync(path.join(ROOT, rel), "utf8").split("\n").filter((line) => !/^\s*#/.test(line)) : []);
const RUNNER_CALL = /run-checks\.sh"?\s+(--.*)$/;
const LOCAL_BUILD_PHASES = ["rules", "functions", "unit", "integration", "ui", "app"];

// The checks one run-checks.sh call runs on a whole tree: --all and --commit run every check, less --only and --except.
// --staged, --commit-msg and --range are a commit or a push, which judge a change, so they count for nothing here.
function called(args, all) {
  if (!/^--(all|commit)(\s|$)/.test(args)) return [];
  const list = (flag) => (new RegExp("(^|\\s)" + flag + "\\s+([0-9a-z,-]+)").exec(args) || [])[2];
  const only = list("--only");
  const except = (list("--except") || "").split(",");
  return (only ? only.split(",") : all).filter((id) => !except.includes(id));
}

// A script with every file it sources or runs through "$SCRIPT_DIR/..." put after the line that names it, as
// gate-coverage.test.js reads local-build.sh.
function inlined(rel, seen = new Set()) {
  if (seen.has(rel)) return [];
  seen.add(rel);
  return shellCode(rel).flatMap((line) => {
    const named = /"\$SCRIPT_DIR\/([A-Za-z0-9_./-]+\.sh)"/.exec(line);
    const target = named && path.posix.normalize(path.posix.join(path.posix.dirname(rel), named[1]));
    return target && target !== "scripts/verify/run-checks.sh" ? [line, ...inlined(target, seen)] : [line];
  });
}

// The run-checks.sh calls of a script that a run with these local-build phases reaches. A call inside a shell function
// counts where a line calls that function, and a line that tests "phase_selected <name>" runs only with that phase.
function callsOf(rel, phases) {
  const lines = inlined(rel);
  const fns = [];
  lines.forEach((line, start) => {
    const m = /^(\s*)([A-Za-z_][A-Za-z0-9_]*)\(\)\s*\{\s*$/.exec(line);
    const end = m ? lines.findIndex((other, i) => i > start && other === m[1] + "}") : -1;
    if (end !== -1) fns.push({ name: m[2], start, end });
  });
  const runs = (line) => {
    const phase = /phase_selected\s+([a-z]+)/.exec(line);
    return !phase || phases.includes(phase[1]);
  };
  return lines.flatMap((line, i) => {
    const call = RUNNER_CALL.exec(line);
    if (!call) return [];
    const fn = fns.find((f) => f.start < i && i < f.end);
    if (!fn) return runs(line) ? [call[1]] : [];
    const used = new RegExp("(^|[^A-Za-z0-9_-])" + fn.name + "([^A-Za-z0-9_(-]|$)");
    return lines.some((other, j) => (j < fn.start || j > fn.end) && used.test(other) && runs(other)) ? [call[1]] : [];
  });
}

function gateReach(rows, all = everyCheck()) {
  const reached = [];
  for (const row of rows) {
    const direct = /(^|\s)scripts\/verify\/run-checks\.sh\s+(--.*)$/.exec(row);
    const script = /(^|\s)(scripts\/[A-Za-z0-9_./-]+\.sh)(\s|$)/.exec(row);
    let calls = [];
    if (direct) calls = [direct[2]];
    else if (script && script[2] === "scripts/local-build.sh") {
      const list = /--phase\s+(\S+)/.exec(row);
      calls = /--skip-tests\b/.test(row) ? [] : callsOf("scripts/build/local-build.sh", list ? list[1].split(",") : LOCAL_BUILD_PHASES);
    } else if (script) calls = callsOf(script[2], []);
    for (const args of calls) for (const id of called(args, all)) reached.push(id);
  }
  return reached;
}

function gateSet(rows, all = everyCheck()) {
  return [...new Set(gateReach(rows, all))].sort();
}

test("the design and the full merge gate each run every check in checks.d", () => {
  assert.ok(everyCheck().length >= 35, "checks.d lost checks");
  for (const tier of ["design", "full", "calendar"]) assert.deepEqual(gateSet(GATES[tier]), everyCheck(), "GATES." + tier);
});

// A check in two rows of one tier runs twice for the same tree: the same work, minutes of it, buys nothing. It is the
// duplicate pair (row 2 and the run-checks --all row) that the full gate carried until gate-simplify.
test("each tier's rows reach every check exactly once", () => {
  for (const tier of ["design", "full", "calendar"]) {
    const counts = new Map();
    for (const id of gateReach(GATES[tier])) counts.set(id, (counts.get(id) || 0) + 1);
    assert.deepEqual([...counts].filter(([, n]) => n > 1).map(([id, n]) => id + " x" + n), [], "GATES." + tier + " runs a check twice");
  }
});

test("the gate set reads what each row runs: verify-arch.sh, local-build's functions phase, --only and --except", () => {
  const all = everyCheck();
  assert.deepEqual(gateSet(["scripts/verify/verify-arch.sh"]), ["10-swiftlint", "11-architecture", "14-symlinks", "15-ios-source-scans"]);
  assert.deepEqual(gateSet(["~/.local/bin/buildslot scripts/local-build.sh --gate --phase rules,functions,unit"]), ["50-functions-tests"]);
  assert.deepEqual(gateSet(["~/.local/bin/buildslot scripts/local-build.sh --gate --phase unit"]), []);
  assert.deepEqual(gateSet(["scripts/verify/run-checks.sh --commit HEAD --except 10-swiftlint,50-functions-tests"]), all.filter((id) => id !== "10-swiftlint" && id !== "50-functions-tests"));
  assert.deepEqual(gateSet(["scripts/verify/run-checks.sh --all --only 12-project-yml"]), ["12-project-yml"]);
  assert.deepEqual(gateSet(["scripts/verify/run-checks.sh --staged", "scripts/verify/run-checks.sh --range a b"]), []);
  for (const tier of ["design", "full", "calendar"]) {
    const without = GATES[tier].filter((row) => !/run-checks\.sh/.test(row));
    assert.ok(!gateSet(without).includes("55-repo-guards"), "GATES." + tier + " reaches check 55 without a run-checks.sh row");
  }
});

// The kept tree: one checkout per worktree, at <git-dir>/parentodo-check-snapshot, brought to the content under check.
const WHERE = 'echo "$1 $PARENTODO_CHECK_ROOT" >> "$RAN"';
const keptOf = (git) => path.join(fs.realpathSync(git("rev-parse", "--absolute-git-dir")), "parentodo-check-snapshot");

test("--staged, --commit-msg, --commit and --range check in one kept tree of the worktree, which outlives the run", (t) => {
  const { root, repo, git, run, lines } = sandbox(t, { "10-where.sh": "# run-checks: commit-msg\n" + WHERE });
  const kept = keptOf(git);
  fs.writeFileSync(path.join(repo, "msg.txt"), "feat: a\n");
  for (const args of [["--staged"], ["--commit-msg", "msg.txt"], ["--commit", "HEAD"], ["--range", "HEAD", "HEAD"]]) {
    const result = run(args);
    assert.equal(result.status, 0, result.stderr);
    assert.doesNotMatch(result.stderr, /temporary copy/);
  }
  assert.deepEqual(lines(), ["--staged", "--commit-msg", "--all", "--all"].map((arg) => arg + " " + kept));
  assert.equal(fs.existsSync(path.join(kept, "data.txt")), true, "the kept tree is gone after the run");
  assert.deepEqual(git("worktree", "list", "--porcelain").split("\n").filter((line) => line.startsWith("worktree ")), ["worktree " + repo, "worktree " + kept]);

  // The merge gate trusts nothing a run before it left behind (SwiftLint keeps results by file path and time).
  const gate = run(["--commit", "HEAD"], { MERGE_GATE: "true" });
  assert.equal(gate.status, 0, gate.stderr);
  assert.doesNotMatch(gate.stderr, /temporary copy/);
  assert.notEqual(lines()[4], "--all " + kept);
  assert.equal(fs.existsSync(lines()[4].replace("--all ", "")), false, "the gate's own tree is left behind");

  const other = path.join(root, "other");
  git("worktree", "add", "-q", "-b", "other", other);
  const inOther = spawnSync("bash", ["scripts/verify/run-checks.sh", "--staged"], { cwd: other, encoding: "utf8", env: { ...env, RAN: path.join(root, "ran.txt") } });
  assert.equal(inOther.status, 0, inOther.stderr);
  assert.equal(lines()[5], "--staged " + path.join(fs.realpathSync(path.join(repo, ".git/worktrees/other")), "parentodo-check-snapshot"));
});

// A check may leave a file, an ignored file, a folder or an edit behind (check 50 links node_modules into the tree).
// The next run must see the staged content alone, and never the working tree.
test("the kept tree holds the staged content alone: nothing a check left behind stays, and a fix that is only in the working tree does not count", (t) => {
  const litter = 'ls -A "$PARENTODO_CHECK_ROOT" | tr "\\n" " " >> "$RAN"; echo >> "$RAN"\ncd "$PARENTODO_CHECK_ROOT" && echo junk > junk.txt && echo x > ignored.log && mkdir -p node_modules/m && echo edited > data.txt && rm more.txt';
  const { repo, git, run, lines } = sandbox(t, { "10-content.sh": CONTENT_CHECK + "\n" + litter }, { ".gitignore": "*.log\nnode_modules/\n", "more.txt": "more\n" });
  const first = run(["--staged"]);
  assert.equal(first.status, 0, first.stderr);
  fs.writeFileSync(path.join(repo, "data.txt"), "FORBIDDEN\n");
  git("add", "data.txt");
  fs.writeFileSync(path.join(repo, "data.txt"), "clean\n");
  const refused = run(["--staged"]);
  assert.equal(refused.status, 1, "a staged violation passed: " + refused.stdout);
  assert.match(refused.stderr, /DEMO: forbidden text at data\.txt:1/);
  fs.writeFileSync(path.join(repo, "data.txt"), "clean again\n");
  git("add", "data.txt");
  fs.writeFileSync(path.join(repo, "data.txt"), "FORBIDDEN\n");
  const taken = run(["--staged"]);
  assert.equal(taken.status, 0, taken.stderr);
  assert.deepEqual(lines().map((line) => line.trim()), [".git .gitignore data.txt more.txt scripts", ".git .gitignore data.txt more.txt scripts"]);
  assert.equal(fs.existsSync(path.join(keptOf(git), "scripts/verify/run-checks.sh")), true);
});

test("a kept tree that is gone, or is no checkout any more, is made again", (t) => {
  const { git, run, lines } = sandbox(t, { "10-where.sh": WHERE });
  const kept = keptOf(git);
  const breaks = [
    () => fs.rmSync(kept, { recursive: true }),
    () => fs.writeFileSync(path.join(kept, ".git"), "gitdir: /no/such/place\n"),
    () => { fs.rmSync(kept, { recursive: true }); fs.writeFileSync(kept, "a file\n"); },
    () => { fs.rmSync(path.join(kept, ".git")); fs.writeFileSync(path.join(kept, "stray.txt"), "x\n"); },
  ];
  assert.equal(run(["--staged"]).status, 0);
  for (const [i, damage] of breaks.entries()) {
    damage();
    const result = run(["--staged"]);
    assert.equal(result.status, 0, "break " + i + ": " + result.stderr);
    assert.equal(lines().pop(), "--staged " + kept, "break " + i);
    assert.deepEqual(fs.readdirSync(kept).sort(), [".git", "data.txt", "scripts"], "break " + i);
  }
  assert.equal(git("worktree", "prune", "--dry-run", "-v"), "");
});

// A lane worktree on a volume that is not mounted has a registration without a folder, and must keep it.
test("making the kept tree again leaves the registration of another worktree whose folder is missing", (t) => {
  const { root, git, run } = sandbox(t, { "10-where.sh": WHERE });
  const away = path.join(root, "away");
  git("worktree", "add", "-q", "-b", "away", away);
  assert.equal(run(["--staged"]).status, 0);
  fs.renameSync(away, path.join(root, "unmounted"));
  fs.rmSync(keptOf(git), { recursive: true });
  assert.equal(run(["--staged"]).status, 0);
  fs.renameSync(path.join(root, "unmounted"), away);
  assert.equal(git("-C", away, "rev-parse", "--abbrev-ref", "HEAD"), "away");
});

test("a second run in the worktree while one holds the kept tree checks a temporary copy and says so", async (t) => {
  const { root, git, run, lines } = sandbox(t, { "10-where.sh": WHERE + '\n[ -z "$HOLD" ] || until [ -e "$HOLD" ]; do sleep 0.2; done' });
  const kept = keptOf(git);
  const hold = path.join(root, "release");
  let seen;
  const started = new Promise((resolve) => { seen = resolve; });
  const watcher = fs.watch(root, () => lines().filter(Boolean).length && seen(true));
  t.after(() => watcher.close());
  const first = require("node:child_process").spawn("bash", ["scripts/verify/run-checks.sh", "--staged"], { cwd: path.join(root, "repo"), env: { ...env, RAN: path.join(root, "ran.txt"), HOLD: hold }, stdio: "ignore", detached: true });
  const ended = new Promise((resolve) => first.on("close", resolve));
  // The whole group: a bash that waits for its check acts on a signal only after the check ends.
  t.after(() => { try { process.kill(-first.pid, "SIGKILL"); } catch {} });
  first.on("close", () => seen(false));
  assert.equal(await started, true, "the first run ended before its check ran");
  const second = run(["--staged"]);
  fs.writeFileSync(hold, "");
  assert.equal(second.status, 0, second.stderr);
  assert.match(second.stderr, /^run-checks: the kept snapshot of this worktree is in use by another run, so this run checks a temporary copy\.$/m);
  const temporary = lines()[1].replace("--staged ", "");
  assert.notEqual(temporary, kept);
  assert.equal(fs.existsSync(temporary), false, "the temporary copy is left behind");
  assert.equal(await ended, 0);
  assert.equal(lines()[0], "--staged " + kept);
  assert.equal(fs.existsSync(kept), true);
});

// Checks of one batch run together. Each of these waits until the other has started, so the pair passes only when
// both run at once; no duration is measured. WAIT is the seconds a check waits for the other before it gives up.
const MEET = (me, other) => [
  'touch "$MEET/started-' + me + '"',
  "end=$((SECONDS + WAIT))",
  'until [ -e "$MEET/started-' + other + '" ]; do',
  '  [ "$SECONDS" -lt "$end" ] || { echo "DEMO: ' + me + " never overlapped with " + other + ' at data.txt:1. Fix: run them at once."; exit 1; }',
  "  sleep 0.1",
  "done",
].join("\n");
const meetDir = (root, name) => {
  fs.mkdirSync(path.join(root, name));
  return path.join(root, name);
};

test("commit-tier checks run at once, up to PARENTODO_CHECK_JOBS, and one at a time with PARENTODO_CHECK_JOBS=1", (t) => {
  const { root, run } = sandbox(t, { "10-a.sh": MEET("a", "b"), "20-b.sh": MEET("b", "a") });
  for (const args of [["--staged"], ["--commit", "HEAD"], ["--range", "HEAD", "HEAD"], ["--all"]]) {
    const together = run(args, { PARENTODO_CHECK_JOBS: "2", MEET: meetDir(root, "two" + args[0]), WAIT: "600" });
    assert.equal(together.status, 0, args[0] + ": " + together.stderr);
    assert.match(together.stdout, /run-checks: 2 checks passed/);
  }
  // Check a always waits its whole WAIT here, so it is short: the wait is the failure this case is about.
  const alone = run(["--staged"], { PARENTODO_CHECK_JOBS: "1", MEET: meetDir(root, "one"), WAIT: "2" });
  assert.equal(alone.status, 1, alone.stdout);
  assert.match(alone.stderr, /^DEMO: a never overlapped with b at data\.txt:1\./m);
  assert.match(alone.stderr, /run-checks: FAILED 10-a\.sh \(2 checks ran, --staged on the staged content\)/);
});

test("a check that check-tiers.txt lists runs alone, after the checks that run at once", (t) => {
  const waits = MEET("b", "a").replace("exit 1", 'echo "b alone" >> "$RAN"; exit 0');
  const { root, run, lines } = sandbox(t, { "10-a.sh": 'sleep 1; touch "$MEET/started-a"', "20-b.sh": waits, "30-c.sh": MEET("c", "d"), "40-d.sh": MEET("d", "c") }, { [TIERS]: "20-b\tbuilds\n" });
  const result = run(["--commit", "HEAD"], { PARENTODO_CHECK_JOBS: "4", MEET: meetDir(root, "meet"), WAIT: "600" });
  assert.equal(result.status, 0, result.stderr);
  assert.match(result.stdout, /run-checks: 4 checks passed/);
  assert.deepEqual(lines(), [], "the listed check ran beside check a");
});

test("checks that run at once report in name order: output, failures, counts and PARENTODO_CHECKS_TIMING lines", (t) => {
  const fails = (id, wait) => wait + '\ntouch "$MEET/started-' + id + '"\necho "DEMO: ' + id + ' at data.txt:1. Fix: x."; exit 1';
  const after = (other) => 'end=$((SECONDS + WAIT)); until [ -e "$MEET/started-' + other + '" ] || [ "$SECONDS" -ge "$end" ]; do sleep 0.1; done';
  const { root, run } = sandbox(t, { "10-a.sh": fails("a", after("c")), "20-b.sh": 'touch "$MEET/started-b"', "30-c.sh": fails("c", after("b")) });
  const result = run(["--staged"], { PARENTODO_CHECK_JOBS: "3", MEET: meetDir(root, "meet"), WAIT: "600", PARENTODO_CHECKS_TIMING: "1" });
  assert.equal(result.status, 1, result.stdout);
  assert.match(result.stderr, /^10-a\.sh \d+\.\d\ds\nDEMO: a at data\.txt:1\. Fix: x\.\n20-b\.sh \d+\.\d\ds\n30-c\.sh \d+\.\d\ds\nDEMO: c at data\.txt:1\. Fix: x\.\nrun-checks: FAILED 10-a\.sh 30-c\.sh \(3 checks ran, --staged on the staged content\)/m);
});

// The timing log: one line per hook run, written by the runner when a hook names itself in PARENTODO_HOOK.
const logOf = (git) => path.join(fs.realpathSync(git("rev-parse", "--path-format=absolute", "--git-common-dir")), "parentodo-hook-timing.log");
const logged = (git) => (fs.existsSync(logOf(git)) ? fs.readFileSync(logOf(git), "utf8").trimEnd().split("\n").map((line) => line.split("\t")) : []);

test("a hook run appends its time, hook, tree, mode, checks run, seconds, slot wait and exit code to the timing log", (t) => {
  const { repo, git, run, lines } = sandbox(t, { "10-content.sh": CONTENT_CHECK + '\nprintenv PARENTODO_HOOK PARENTODO_HOOK_WAIT >> "$RAN" || true', "20-other.sh": "exit 0" });
  assert.equal(run(["--staged"]).status, 0);
  assert.deepEqual(logged(git), [], "a run by hand wrote a line");

  const passed = run(["--staged"], { PARENTODO_HOOK: "pre-commit" });
  assert.equal(passed.status, 0, passed.stderr);
  fs.writeFileSync(path.join(repo, "data.txt"), "FORBIDDEN\n");
  git("add", "data.txt");
  const tree = git("write-tree");
  assert.equal(run(["--staged"], { PARENTODO_HOOK: "pre-commit" }).status, 1);
  fs.writeFileSync(path.join(repo, "msg.txt"), "feat: a\n");
  assert.equal(run(["--commit-msg", "msg.txt"], { PARENTODO_HOOK: "commit-msg" }).status, 1, "no check reads the message");
  const pushed = run(["--range", "HEAD", "HEAD"], { PARENTODO_HOOK: "pre-push", PARENTODO_HOOK_WAIT: "7" });
  assert.equal(pushed.status, 0, pushed.stderr);
  assert.equal(run(["--everything"], { PARENTODO_HOOK: "pre-push" }).status, 2);

  const rows = logged(git);
  const head = git("rev-parse", "HEAD^{tree}");
  assert.deepEqual(rows.map((row) => [row[1], row[2], row[3], row[4], row[6], row[7]]), [
    ["pre-commit", head.slice(0, 12), "--staged", "2", "0", "0"],
    ["pre-commit", tree.slice(0, 12), "--staged", "2", "0", "1"],
    ["commit-msg", tree.slice(0, 12), "--commit-msg", "0", "0", "1"],
    ["pre-push", head.slice(0, 12), "--range", "2", "7", "0"],
    ["pre-push", "-", "--everything", "0", "0", "2"],
  ]);
  for (const row of rows) {
    assert.equal(row.length, 8, row.join("|"));
    assert.match(row[0], /^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\dZ$/);
    assert.match(row[5], /^\d+\.\d\d$/);
  }
  assert.deepEqual(lines().filter(Boolean), [], "a check saw PARENTODO_HOOK or PARENTODO_HOOK_WAIT, so a run it starts would log too");
});

test("PARENTODO_HOOK_TIMING_LOG names another log file, for a test that commits through the hooks of a real clone", (t) => {
  const { root, git, run } = sandbox(t, { "10-content.sh": CONTENT_CHECK });
  const elsewhere = path.join(root, "elsewhere.log");
  assert.equal(run(["--staged"], { PARENTODO_HOOK: "pre-commit", PARENTODO_HOOK_TIMING_LOG: elsewhere }).status, 0);
  assert.deepEqual(logged(git), []);
  assert.equal(fs.readFileSync(elsewhere, "utf8").split("	")[1], "pre-commit");
});

test("a timing log that cannot be written never fails the hook", (t) => {
  const { git, run } = sandbox(t, { "10-content.sh": CONTENT_CHECK });
  fs.mkdirSync(logOf(git));
  const result = run(["--staged"], { PARENTODO_HOOK: "pre-commit" });
  assert.equal(result.status, 0, result.stderr);
  assert.match(result.stdout, /run-checks: 1 checks passed/);
});
