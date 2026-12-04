const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const test = require("node:test");

const env = { ...process.env, GIT_CONFIG_GLOBAL: "/dev/null", GIT_CONFIG_NOSYSTEM: "1", GIT_AUTHOR_NAME: "Test", GIT_AUTHOR_EMAIL: "test@example.test", GIT_COMMITTER_NAME: "Test", GIT_COMMITTER_EMAIL: "test@example.test" };
// One check at a time, so the fixture checks write to $RAN in name order (scripts/verify/hook-tiers.test.js covers the runs at once).
env.PARENTODO_CHECK_JOBS = "1";
for (const name of ["GIT_DIR", "GIT_INDEX_FILE", "GIT_WORK_TREE", "GIT_PREFIX", "PARENTODO_CHECK_ROOT"]) delete env[name];

// FORBIDDEN in data.txt is the stand-in for any mistake a real check finds in a file.
const CONTENT_CHECK = 'if grep -q FORBIDDEN "$PARENTODO_CHECK_ROOT/data.txt"; then echo "DEMO: forbidden text at data.txt:1. Fix: remove it."; exit 1; fi';

// A git repo that holds a copy of the runner and a checks.d of its own, all committed. A check reports through the
// file $RAN, because the tree it runs in can be a temporary one.
function sandbox(t, checks, { commit = true } = {}) {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "parentodo-run-checks-"));
  t.after(() => fs.rmSync(dir, { recursive: true, force: true }));
  const root = fs.realpathSync(dir);
  const repo = path.join(root, "repo");
  const ran = path.join(root, "ran.txt");
  const verify = path.join(repo, "scripts", "verify");
  fs.mkdirSync(path.join(verify, "checks.d"), { recursive: true });
  fs.copyFileSync(path.join(__dirname, "run-checks.sh"), path.join(verify, "run-checks.sh"));
  fs.mkdirSync(path.join(verify, "lib"));
  for (const lib of ["changed-paths.js", "run-check.sh", "tree-bytes.js"]) fs.copyFileSync(path.join(__dirname, "lib", lib), path.join(verify, "lib", lib));
  fs.writeFileSync(path.join(verify, "checks.d", "README"), "contract\n");
  fs.writeFileSync(path.join(repo, "data.txt"), "clean\n");
  for (const [name, { body, mode = 0o755 }] of Object.entries(checks)) {
    fs.writeFileSync(path.join(verify, "checks.d", name), `#!/usr/bin/env bash\n${body}\n`, { mode });
  }
  const git = (...args) => {
    const result = spawnSync("git", args, { cwd: repo, encoding: "utf8", env });
    assert.equal(result.status, 0, `git ${args.join(" ")}: ${result.stderr}`);
    return result.stdout.trim();
  };
  git("init", "-q", "-b", "lane");
  git("add", "-A");
  if (commit) git("commit", "-q", "-m", "chore: seed");
  const runWith = (more, ...args) => spawnSync("bash", [path.join(verify, "run-checks.sh"), ...args], { cwd: repo, encoding: "utf8", env: { ...env, RAN: ran, ...more } });
  const run = (...args) => runWith({}, ...args);
  const lines = () => (fs.existsSync(ran) ? fs.readFileSync(ran, "utf8").trim().split("\n") : []);
  return { repo, git, run, runWith, lines, checksDir: path.join(verify, "checks.d") };
}

test("every check runs with the mode, and the count of checks is printed", (t) => {
  const { run, lines } = sandbox(t, {
    "10-first.sh": { body: 'echo "first $1" >> "$RAN"' },
    "20-second.sh": { body: 'echo "second $1" >> "$RAN"' },
  });
  const result = run("--staged");
  assert.equal(result.status, 0, result.stderr);
  assert.match(result.stdout, /run-checks: 2 checks passed \(--staged on the staged content\)/);
  const all = run("--all");
  assert.equal(all.status, 0, all.stderr);
  assert.match(all.stdout, /run-checks: 2 checks passed \(--all on the files on disk\)/);
  assert.deepEqual(lines(), ["first --staged", "second --staged", "first --all", "second --all"]);
});

test("a violation blocks, shows the check's message, and later checks still run", (t) => {
  const { run } = sandbox(t, {
    "10-bad.sh": { body: 'echo "DEMO: wrong thing at a/b.txt:3. Fix: do the right thing."; exit 1' },
    "20-also-bad.sh": { body: 'echo "DEMO2: second at c.txt:1. Fix: x."; exit 1' },
    "30-good.sh": { body: "exit 0" },
  });
  const result = run("--all");
  assert.equal(result.status, 1);
  assert.match(result.stderr, /DEMO: wrong thing at a\/b\.txt:3\. Fix: do the right thing\./);
  assert.match(result.stderr, /DEMO2: second/);
  assert.match(result.stderr, /FAILED 10-bad\.sh 20-also-bad\.sh \(3 checks ran, --all on the files on disk\)/);
});

test("a passing check stays quiet", (t) => {
  const { run } = sandbox(t, { "10-chatty.sh": { body: 'echo "all good here"' } });
  const result = run("--all");
  assert.equal(result.status, 0);
  assert.doesNotMatch(result.stdout + result.stderr, /all good here/);
});

test("zero checks is a failure, not a green run", (t) => {
  const { run } = sandbox(t, {});
  for (const mode of ["--all", "--staged"]) {
    const result = run(mode);
    assert.equal(result.status, 1);
    assert.match(result.stderr, /RUN-CHECKS: no check ran.*Fix: restore the checks/);
  }
});

test("a check without the executable bit fails the run", (t) => {
  const { run } = sandbox(t, { "10-noexec.sh": { body: "exit 0", mode: 0o644 } });
  const result = run("--staged");
  assert.equal(result.status, 1);
  assert.match(result.stderr, /10-noexec\.sh is not executable.*Fix: chmod \+x scripts\/verify\/checks\.d\/10-noexec\.sh/);
});

test("a misnamed check fails the run instead of being skipped", (t) => {
  const { run } = sandbox(t, { "10-ok.sh": { body: "exit 0" }, "helper.sh": { body: "exit 0" } });
  const result = run("--all");
  assert.equal(result.status, 1);
  assert.match(result.stderr, /helper\.sh is not a check named <NN>-<name>\.sh/);
});

// The first review of this runner (2026-11-21, probe B3) put 35-x.SH and 36-x into checks.d: both exited 1 and both
// were skipped without a word, because the runner only looked at *.sh.
test("every file in checks.d except README has to be a check: another extension, no extension, a dot file and a folder fail the run", (t) => {
  for (const name of ["35-x.SH", "36-x", "60-tests.bash", ".61-hidden.sh"]) {
    const { run } = sandbox(t, { "10-ok.sh": { body: "exit 0" }, [name]: { body: "exit 1" } });
    for (const mode of ["--all", "--staged"]) {
      const result = run(mode);
      assert.equal(result.status, 1, `${name} ${mode}`);
      assert.ok(result.stderr.includes(`RUN-CHECKS: ${name} is not a check named <NN>-<name>.sh`), result.stderr);
      assert.match(result.stderr, /Fix: rename it to that form, or move it out of checks\.d/);
    }
  }
  const { run, checksDir } = sandbox(t, { "10-ok.sh": { body: "exit 0" } });
  fs.mkdirSync(path.join(checksDir, "20-folder.sh"));
  const folder = run("--all");
  assert.equal(folder.status, 1);
  assert.match(folder.stderr, /RUN-CHECKS: 20-folder\.sh is not a check/);
});

test("a check that crashes (exit other than 0 or 1) fails the run and is named as broken", (t) => {
  const { run } = sandbox(t, { "10-crash.sh": { body: "exit 2" } });
  const result = run("--all");
  assert.equal(result.status, 1);
  assert.match(result.stderr, /10-crash\.sh ended with exit 2, which is a broken check/);
});

// Review probe B1: with node absent three checks printed "exit 127 ... repair the check". The fix is to install node.
test("a check that needs a command the machine lacks is reported as a missing tool, with the command named above", (t) => {
  const { run } = sandbox(t, { "10-needs-tool.sh": { body: "no-such-tool-parentodo --version" } });
  const result = run("--all");
  assert.equal(result.status, 1);
  assert.match(result.stderr, /no-such-tool-parentodo: command not found/);
  assert.match(result.stderr, /RUN-CHECKS: 10-needs-tool\.sh needs a command that is not installed on this machine.*Fix: install that command/);
  assert.doesNotMatch(result.stderr, /broken check/);
});

test("a check that fails without a message is named, with the command that shows why", (t) => {
  const { run } = sandbox(t, { "10-silent.sh": { body: "exit 1" } });
  const result = run("--all");
  assert.equal(result.status, 1);
  assert.match(result.stderr, /RUN-CHECKS: 10-silent\.sh failed and printed no reason.*Fix: run scripts\/verify\/checks\.d\/10-silent\.sh --all/);
});

test("a missing checks.d fails with a fix, on disk and in the staged content", (t) => {
  const { run, git, checksDir } = sandbox(t, { "10-ok.sh": { body: "exit 0" } });
  git("rm", "-r", "-q", "--cached", "scripts/verify/checks.d");
  const staged = run("--staged");
  assert.equal(staged.status, 1);
  assert.match(staged.stderr, /RUN-CHECKS: the staged content has no scripts\/verify\/checks\.d folder.*Fix: /);
  fs.rmSync(checksDir, { recursive: true });
  const onDisk = run("--all");
  assert.equal(onDisk.status, 1);
  assert.match(onDisk.stderr, /RUN-CHECKS: this checkout has no scripts\/verify\/checks\.d folder.*Fix: git checkout -- scripts\/verify\/checks\.d/);
});

test("a missing or unknown mode is a usage error", (t) => {
  const { run } = sandbox(t, { "10-ok.sh": { body: "exit 0" } });
  assert.equal(run().status, 2);
  assert.equal(run("--everything").status, 2);
  assert.equal(run("--all", "--staged").status, 2);
  assert.equal(run("--commit").status, 2);
  assert.equal(run("--range", "HEAD").status, 2);
  assert.equal(run("--commit-msg", "no-such-file").status, 2);
});

// Review probes A3 and A-commit (2026-11-21, head 353ccee8): a staged 'const { b } = require("./probe-mod")' over a
// clean file on disk printed "8 checks passed" and was committed, because the checks read the files on disk.
test("--staged checks the index: a bad staged file fails although the file on disk is clean", (t) => {
  const { repo, run, git } = sandbox(t, { "10-content.sh": { body: CONTENT_CHECK } });
  fs.writeFileSync(path.join(repo, "data.txt"), "FORBIDDEN\n");
  git("add", "data.txt");
  fs.writeFileSync(path.join(repo, "data.txt"), "clean\n");
  const result = run("--staged");
  assert.equal(result.status, 1, result.stdout);
  assert.match(result.stderr, /DEMO: forbidden text at data\.txt:1/);
  assert.match(result.stderr, /--staged on the staged content/);
});

// Review probes A4 and A5: an unstaged edit blocked a clean commit.
test("--staged checks the index: a clean staged file passes although the file on disk is bad", (t) => {
  const { repo, run, git } = sandbox(t, { "10-content.sh": { body: CONTENT_CHECK } });
  fs.writeFileSync(path.join(repo, "data.txt"), "clean, second version\n");
  git("add", "data.txt");
  fs.writeFileSync(path.join(repo, "data.txt"), "FORBIDDEN\n");
  const result = run("--staged");
  assert.equal(result.status, 0, result.stderr);
  assert.equal(run("--all").status, 1, "--all reads the files on disk");
});

// Review probe D3: "git push origin other" ran the checks on the checked-out tree.
test("--commit checks the content of that commit, whatever is checked out or edited on disk", (t) => {
  const { repo, run, git } = sandbox(t, { "10-content.sh": { body: CONTENT_CHECK } });
  git("checkout", "-q", "-b", "other");
  fs.writeFileSync(path.join(repo, "data.txt"), "FORBIDDEN\n");
  git("commit", "-q", "-am", "feat: bad");
  git("checkout", "-q", "lane");
  const other = run("--commit", "other");
  assert.equal(other.status, 1);
  assert.match(other.stderr, /DEMO: forbidden text at data\.txt:1/);
  assert.match(other.stderr, new RegExp(`--commit on commit ${git("rev-parse", "other").slice(0, 12)}`));
  fs.writeFileSync(path.join(repo, "data.txt"), "FORBIDDEN\n");
  const lane = run("--commit", "lane");
  assert.equal(lane.status, 0, lane.stderr);
  const unknown = run("--commit", "no-such-branch");
  assert.equal(unknown.status, 1);
  assert.match(unknown.stderr, /RUN-CHECKS: no-such-branch is not a commit in this clone.*Fix: git fetch/);
});

// A lane push ran every check with --all on its tip, so a docs push ran the whole functions suite.
const RECORD = 'echo "$1 head=$(git rev-parse HEAD) staged=$(git diff --cached --name-only | tr "\\n" ",") data=$(cat "$PARENTODO_CHECK_ROOT/data.txt")" >> "$RAN"';
test("--range: a check that declares push-range sees the pushed range as one staged change; every other check gets --all on the pushed commit", (t) => {
  const { repo, run, git, lines } = sandbox(t, {
    "10-whole.sh": { body: "# name: whole\n" + RECORD },
    "50-ranged.sh": { body: "# run-checks: push-range\n" + RECORD },
  });
  const base = git("rev-parse", "HEAD");
  for (const [file, text] of [["data.txt", "second"], ["docs/a.md", "a"], ["data.txt", "third"]]) {
    fs.mkdirSync(path.dirname(path.join(repo, file)), { recursive: true });
    fs.writeFileSync(path.join(repo, file), text + "\n");
    git("add", "-A");
    git("commit", "-q", "-m", "feat: " + text);
  }
  const tip = git("rev-parse", "HEAD");
  fs.writeFileSync(path.join(repo, "data.txt"), "an edit on disk\n");
  const result = run("--range", base, tip);
  assert.equal(result.status, 0, result.stderr);
  assert.equal(result.stdout, `run-checks: 2 checks passed (--range on range ${base.slice(0, 12)}..${tip.slice(0, 12)})\n`);
  assert.deepEqual(lines(), [`--staged head=${base} staged=data.txt,docs/a.md, data=third`, `--all head=${tip} staged= data=third`]);

  // The pre-push base is the tree the remote ref had, which need not be an ancestor: a commit of the same tree with no
  // parent gives the same staged change.
  const unrelated = git("commit-tree", base + "^{tree}", "-m", "other history");
  assert.equal(run("--range", unrelated, tip).status, 0);
  assert.deepEqual(lines().slice(2), [`--staged head=${unrelated} staged=data.txt,docs/a.md, data=third`, `--all head=${tip} staged= data=third`]);

  const unknown = run("--range", "no-such-base", tip);
  assert.equal(unknown.status, 1);
  assert.match(unknown.stderr, /RUN-CHECKS: the base no-such-base is not a commit in this clone.*Fix: git fetch/);
  assert.match(run("--range", base, "no-such-tip").stderr, /RUN-CHECKS: no-such-tip is not a commit in this clone/);
});

// Review r6 of hooks-targeted: a change to the code that picks how the checks run cannot be judged by a targeted run.
test("--range: a range that changes the check harness runs every check with --all on the pushed commit", (t) => {
  for (const [file, line] of [["scripts/verify/lib/changed-paths.js", "// a change\n"], ["scripts/verify/run-checks.sh", "# a change\n"]]) {
    const { repo, run, git, lines } = sandbox(t, {
      "10-whole.sh": { body: "# name: whole\n" + RECORD },
      "50-ranged.sh": { body: "# run-checks: push-range\n" + RECORD },
    });
    const base = git("rev-parse", "HEAD");
    fs.appendFileSync(path.join(repo, file), line);
    git("commit", "-q", "-am", "fix(verify): change " + file);
    const tip = git("rev-parse", "HEAD");
    const result = run("--range", base, tip);
    assert.equal(result.status, 0, result.stderr);
    assert.ok(result.stderr.includes("run-checks: " + file + " is part of the check harness, so every check runs --all on the pushed commit."), result.stderr);
    assert.equal(result.stdout, `run-checks: 2 checks passed (--commit on commit ${tip.slice(0, 12)})\n`);
    assert.deepEqual(lines(), [`--all head=${tip} staged= data=clean`, `--all head=${tip} staged= data=clean`]);
  }
});

// The imac pre-push of feat/guide-unsubscribe-script (343a161a) ran every functions test for one operator tool.
test("--range: a range that changes only files on no push-range check's runner list runs those checks --staged", (t) => {
  const { repo, run, git, lines } = sandbox(t, {
    "10-whole.sh": { body: "# name: whole\n" + RECORD },
    "50-ranged.sh": { body: "# run-checks: push-range\n# run-checks: runner scripts/build/build-paths.sh\n" + RECORD },
  });
  const base = git("rev-parse", "HEAD");
  const changed = ["docs/a.md", "scripts/build/local-build.sh", "scripts/tools/unsubscribe-legacy-guides-order.js", "scripts/tools/unsubscribe-legacy-guides.test.js"];
  for (const file of changed) {
    fs.mkdirSync(path.dirname(path.join(repo, file)), { recursive: true });
    fs.writeFileSync(path.join(repo, file), "changed\n");
  }
  git("add", "-A");
  git("commit", "-q", "-m", "feat(tools): an operator tool");
  const tip = git("rev-parse", "HEAD");
  const result = run("--range", base, tip);
  assert.equal(result.status, 0, result.stderr);
  assert.doesNotMatch(result.stderr, /part of the check harness|changes how/);
  assert.equal(result.stdout, `run-checks: 2 checks passed (--range on range ${base.slice(0, 12)}..${tip.slice(0, 12)})\n`);
  assert.deepEqual(lines(), [`--staged head=${base} staged=${changed.join(",")}, data=clean`, `--all head=${tip} staged= data=clean`]);
});

// checks.d is harness now, so a change to a check runs every check on the whole tree; a change to a file on the
// check's runner list still runs that check --all and leaves the other push-range checks on --staged.
test("--range: a runner-list file runs its check --all, and a change to the check itself runs every check --all", (t) => {
  const named = 'echo "${0##*/} $1 head=$(git rev-parse HEAD) staged=$(git diff --cached --name-only | tr "\\n" ",")" >> "$RAN"';
  const setup = () => {
    const kit = sandbox(t, {
      "10-whole.sh": { body: named },
      "46-other.sh": { body: "# run-checks: push-range\n" + named },
      "50-ranged.sh": { body: "# run-checks: push-range\n# run-checks: runner scripts/build/build-paths.sh\n" + named },
    });
    fs.mkdirSync(path.join(kit.repo, "scripts/build"));
    fs.writeFileSync(path.join(kit.repo, "scripts/build/build-paths.sh"), "#!/usr/bin/env bash\n");
    kit.git("add", "-A");
    kit.git("commit", "-q", "-m", "chore: build-paths");
    return { ...kit, base: kit.git("rev-parse", "HEAD") };
  };

  const runner = setup();
  fs.appendFileSync(path.join(runner.repo, "scripts/build/build-paths.sh"), "# a change\n");
  runner.git("commit", "-q", "-am", "fix: build-paths");
  const runnerTip = runner.git("rev-parse", "HEAD");
  const onList = runner.run("--range", runner.base, runnerTip);
  assert.equal(onList.status, 0, onList.stderr);
  assert.ok(onList.stderr.includes("run-checks: scripts/build/build-paths.sh changes how 50-ranged runs (it is on its runner list), so 50-ranged runs --all on the pushed commit."), onList.stderr);
  assert.doesNotMatch(onList.stderr, /part of the check harness/);
  assert.equal(onList.stdout, `run-checks: 3 checks passed (--range on range ${runner.base.slice(0, 12)}..${runnerTip.slice(0, 12)})\n`);
  assert.deepEqual(runner.lines(), [`46-other.sh --staged head=${runner.base} staged=scripts/build/build-paths.sh,`, `10-whole.sh --all head=${runnerTip} staged=`, `50-ranged.sh --all head=${runnerTip} staged=`]);

  const check = setup();
  fs.appendFileSync(path.join(check.repo, "scripts/verify/checks.d/50-ranged.sh"), "# a change\n");
  check.git("commit", "-q", "-am", "fix: change the check");
  const checkTip = check.git("rev-parse", "HEAD");
  const harness = check.run("--range", check.base, checkTip);
  assert.equal(harness.status, 0, harness.stderr);
  assert.ok(harness.stderr.includes("run-checks: scripts/verify/checks.d/50-ranged.sh is part of the check harness, so every check runs --all on the pushed commit."), harness.stderr);
  assert.equal(harness.stdout, `run-checks: 3 checks passed (--commit on commit ${checkTip.slice(0, 12)})\n`);
  assert.deepEqual(check.lines(), [`10-whole.sh --all head=${checkTip} staged=`, `46-other.sh --all head=${checkTip} staged=`, `50-ranged.sh --all head=${checkTip} staged=`]);
});

// Issue 124 F2: a case variant of a runner path matched no runner list, so a range could change how a check runs and
// still leave the check on --staged.
test("--range: a case variant of a runner path still upgrades its check, so it cannot hide how the check runs", (t) => {
  const named = 'echo "${0##*/} $1 head=$(git rev-parse HEAD) staged=$(git diff --cached --name-only | tr "\\n" ",")" >> "$RAN"';
  const { repo, run, git, lines } = sandbox(t, {
    "50-ranged.sh": { body: "# run-checks: push-range\n# run-checks: runner scripts/build/build-paths.sh\n" + named },
  });
  const base = git("rev-parse", "HEAD");
  fs.mkdirSync(path.join(repo, "scripts/build"), { recursive: true });
  fs.writeFileSync(path.join(repo, "scripts/build/Build-Paths.sh"), "#!/usr/bin/env bash\n");
  git("add", "-A");
  git("commit", "-q", "-m", "fix(build): a case variant of build-paths");
  const tip = git("rev-parse", "HEAD");
  const result = run("--range", base, tip);
  assert.equal(result.status, 0, result.stderr);
  assert.match(result.stderr, /run-checks: scripts\/build\/Build-Paths\.sh changes how 50-ranged runs \(it is on its runner list\)/);
  assert.ok(lines().includes(`50-ranged.sh --all head=${tip} staged=`), "the check did not run --all on the pushed commit: " + lines().join(" | "));
});

// Review r7 of hooks-targeted: S1 links parentodo-ios/Parentodo/Sources/Probe.swift to ../../Shared/Probe.swift, S2
// changes only the target. "--range S1 S2" passed all 29 checks while --commit failed check 10. Check 14 refuses the
// link itself, on --staged and on --all, so the range push goes red too.
test("--range: a symlink of a shape the repo does not allow fails the push, even when only its target changed", (t) => {
  const { repo, run, git, checksDir } = sandbox(t, { "50-ranged.sh": { body: "# run-checks: push-range\n" + RECORD } });
  fs.copyFileSync(path.join(__dirname, "checks.d", "14-symlinks.sh"), path.join(checksDir, "14-symlinks.sh"));
  fs.mkdirSync(path.join(repo, "parentodo-ios/Shared"), { recursive: true });
  fs.mkdirSync(path.join(repo, "parentodo-ios/Parentodo/Sources"), { recursive: true });
  fs.writeFileSync(path.join(repo, "parentodo-ios/Shared/Probe.swift"), "enum Probe {}\n");
  fs.symlinkSync("../../Shared/Probe.swift", path.join(repo, "parentodo-ios/Parentodo/Sources/Probe.swift"));
  git("add", "-A");
  const staged = run("--staged");
  assert.equal(staged.status, 1, staged.stderr);
  assert.match(staged.stderr, /SYMLINK: parentodo-ios\/Parentodo\/Sources\/Probe\.swift is a symlink to \.\.\/\.\.\/Shared\/Probe\.swift/);
  git("commit", "-q", "-m", "feat: S1");
  const s1 = git("rev-parse", "HEAD");
  fs.writeFileSync(path.join(repo, "parentodo-ios/Shared/Probe.swift"), "enum Probe { static let value = (1 as Any) as! Int }\n");
  git("commit", "-qam", "feat: S2");
  const range = run("--range", s1, git("rev-parse", "HEAD"));
  assert.equal(range.status, 1, range.stdout + range.stderr);
  assert.match(range.stderr, /SYMLINK: parentodo-ios\/Parentodo\/Sources\/Probe\.swift is a symlink/);
});

test("--range: a finding of either kind of check blocks, and the run names the range", (t) => {
  for (const name of ["10-content.sh", "50-content.sh"]) {
    const { repo, run, git } = sandbox(t, { [name]: { body: (name.startsWith("50") ? "# run-checks: push-range\n" : "") + CONTENT_CHECK } });
    const base = git("rev-parse", "HEAD");
    fs.writeFileSync(path.join(repo, "data.txt"), "FORBIDDEN\n");
    git("commit", "-q", "-am", "feat: bad");
    fs.writeFileSync(path.join(repo, "data.txt"), "clean\n");
    const result = run("--range", base, "HEAD");
    assert.equal(result.status, 1, name);
    assert.match(result.stderr, /DEMO: forbidden text at data\.txt:1/);
    assert.match(result.stderr, /run-checks: FAILED .* \(1 checks ran, --range on range [0-9a-f]{12}\.\.[0-9a-f]{12}\)/);
  }
});

test("PARENTODO_CHECKS_TIMING=1 prints the seconds each check took, and nothing without it", (t) => {
  const { repo, run } = sandbox(t, { "10-a.sh": { body: "true" }, "20-b.sh": { body: "true" } });
  assert.equal(run("--all").stderr, "");
  const timed = spawnSync("bash", ["scripts/verify/run-checks.sh", "--all"], { cwd: repo, encoding: "utf8", env: { ...env, PARENTODO_CHECKS_TIMING: "1" } });
  assert.equal(timed.status, 0, timed.stderr);
  assert.match(timed.stderr, /^10-a\.sh \d+\.\d\ds\n20-b\.sh \d+\.\d\ds\n$/);
});

test("a check finds the tree under check through PARENTODO_CHECK_ROOT, its own path and git alike, and git lists the staged files there", (t) => {
  const { repo, run, git, lines } = sandbox(t, {
    "10-where.sh": { body: 'echo "$PARENTODO_CHECK_ROOT|$(cd "$(dirname "$0")/../../.." && pwd -P)|$(git rev-parse --show-toplevel)|$(pwd -P)|$(git diff --cached --name-only | tr "\\n" " ")|$(cat data.txt)" >> "$RAN"' },
  });
  fs.writeFileSync(path.join(repo, "data.txt"), "staged version\n");
  fs.writeFileSync(path.join(repo, "new.txt"), "new\n");
  git("add", "data.txt", "new.txt");
  fs.writeFileSync(path.join(repo, "data.txt"), "disk version\n");
  assert.equal(run("--staged").status, 0);
  const [envRoot, ownPath, toplevel, cwd, staged, data] = lines()[0].split("|");
  assert.equal(envRoot, path.join(repo, ".git", "parentodo-check-snapshot"), "the tree the worktree keeps for its checks");
  assert.deepEqual([ownPath, toplevel, cwd], [envRoot, envRoot, envRoot]);
  assert.equal(staged, "data.txt new.txt ");
  assert.equal(data, "staged version");

  assert.equal(run("--all").status, 0);
  assert.equal(lines()[1].split("|")[0], repo, "--all runs in the checkout itself");
});

// Review round 2 of silent-green-guards: with GIT_LITERAL_PATHSPECS or GIT_NOGLOB_PATHSPECS exported, the "*.md" of a
// check's own git ls-files matched nothing, so check 13 judged no document and passed.
test("an exported git pathspec switch does not change what a pathspec matches inside a check", (t) => {
  const { repo, run, lines, runWith } = sandbox(t, { "10-list.sh": { body: 'echo "$1 $(git ls-files -- "d*.txt" "*/README" "DATA.TXT" | tr "\\n" ",")" >> "$RAN"' } });
  fs.appendFileSync(path.join(repo, "data.txt"), "edited\n");
  spawnSync("git", ["add", "data.txt"], { cwd: repo, env });
  for (const mode of ["--all", "--staged"]) {
    assert.equal(run(mode).status, 0);
    const plain = lines().at(-1);
    assert.equal(plain, "--" + mode.slice(2) + " data.txt,scripts/verify/checks.d/README,");
    for (const name of ["GIT_LITERAL_PATHSPECS", "GIT_NOGLOB_PATHSPECS", "GIT_GLOB_PATHSPECS", "GIT_ICASE_PATHSPECS"]) {
      const result = runWith({ [name]: "1" }, mode);
      assert.equal(result.status, 0, name + ": " + result.stderr);
      assert.equal(lines().at(-1), plain, name + " " + mode);
    }
  }
});

test("a run leaves the index and the files on disk as they were, adds only the kept check tree to the worktree list, and no message names that tree", (t) => {
  const { repo, run, git } = sandbox(t, { "10-content.sh": { body: 'echo "DEMO: bad at $PARENTODO_CHECK_ROOT/data.txt:1. Fix: x."; exit 1' } });
  fs.writeFileSync(path.join(repo, "data.txt"), "staged\n");
  git("add", "data.txt");
  fs.writeFileSync(path.join(repo, "data.txt"), "disk\n");
  fs.writeFileSync(path.join(repo, "untracked.txt"), "u\n");
  const before = [git("status", "--porcelain"), git("write-tree"), git("stash", "list")];
  const kept = path.join(repo, ".git", "parentodo-check-snapshot");
  for (const args of [["--staged"], ["--commit", "HEAD"], ["--range", "HEAD", "HEAD"]]) {
    const result = run(...args);
    assert.equal(result.status, 1);
    assert.match(result.stderr, /DEMO: bad at data\.txt:1\./);
    assert.doesNotMatch(result.stdout + result.stderr, /parentodo-check/);
  }
  assert.deepEqual([git("status", "--porcelain"), git("write-tree"), git("stash", "list")], before);
  assert.deepEqual(git("worktree", "list", "--porcelain").split("\n").filter((line) => line.startsWith("worktree ")), ["worktree " + repo, "worktree " + kept]);
  assert.equal(fs.readFileSync(path.join(repo, "data.txt"), "utf8"), "disk\n");
  assert.equal(git("worktree", "prune", "--dry-run", "-v"), "");
});

test("--staged works for the first commit of a repo, where every file is staged and new", (t) => {
  const { run, lines } = sandbox(t, { "10-staged.sh": { body: 'git diff --cached --name-only >> "$RAN"' } }, { commit: false });
  const result = run("--staged");
  assert.equal(result.status, 0, result.stderr);
  assert.deepEqual(lines(), ["data.txt", "scripts/verify/checks.d/10-staged.sh", "scripts/verify/checks.d/README", "scripts/verify/lib/changed-paths.js", "scripts/verify/lib/run-check.sh", "scripts/verify/lib/tree-bytes.js", "scripts/verify/run-checks.sh"]);
});

test("--commit-msg runs only the checks that declare it, hands them the message file, and fails when none declares it", (t) => {
  const { repo, run, lines } = sandbox(t, {
    "10-content.sh": { body: 'echo "content $1" >> "$RAN"' },
    "80-message.sh": { body: '# run-checks: commit-msg\necho "message $1 $(cat "$2")" >> "$RAN"\ngrep -q "^ok" "$2" || { echo "DEMO-MSG: bad message at $(basename "$2"):1. Fix: start with ok."; exit 1; }' },
  });
  const message = path.join(repo, ".git", "COMMIT_EDITMSG");
  fs.writeFileSync(message, "ok then\n");
  const good = spawnSync("bash", ["scripts/verify/run-checks.sh", "--commit-msg", ".git/COMMIT_EDITMSG"], { cwd: repo, encoding: "utf8", env: { ...env, RAN: path.join(repo, "..", "ran.txt") } });
  assert.equal(good.status, 0, good.stderr);
  assert.match(good.stdout, /run-checks: 1 checks passed \(--commit-msg on the staged content\)/);
  assert.deepEqual(lines(), ["message --commit-msg ok then"]);
  fs.writeFileSync(message, "nope\n");
  const bad = run("--commit-msg", message);
  assert.equal(bad.status, 1);
  assert.match(bad.stderr, /DEMO-MSG: bad message at COMMIT_EDITMSG:1/);

  const none = sandbox(t, { "10-content.sh": { body: "exit 0" } });
  fs.writeFileSync(path.join(none.repo, "msg.txt"), "ok\n");
  const refused = none.run("--commit-msg", "msg.txt");
  assert.equal(refused.status, 1);
  assert.match(refused.stderr, /RUN-CHECKS: no check read the commit message.*Fix: restore the message checks/);
});

test("a path printed without /private (the /var form) is still shown from the top of the repo", (t) => {
  const { run } = sandbox(t, { "10-path.sh": { body: 'echo "DEMO: bad at ${PWD#/private}/data.txt:1. Fix: edit ${PWD}/data.txt."; exit 1' } });
  const result = run("--staged");
  assert.equal(result.status, 1);
  assert.match(result.stderr, /DEMO: bad at data\.txt:1\. Fix: edit data\.txt\./);
  assert.doesNotMatch(result.stderr, /parentodo-checks|\/var\/|\/private\//);
});

test("a progress line that a check writes to descriptor 3 reaches the terminal although the check passes", (t) => {
  const { run } = sandbox(t, { "10-slow.sh": { body: 'echo "DEMO: building once, about 5 minutes." >&3\necho "quiet detail"' } });
  const result = run("--staged");
  assert.equal(result.status, 0, result.stderr);
  assert.match(result.stderr, /DEMO: building once, about 5 minutes\./);
  assert.doesNotMatch(result.stdout + result.stderr, /quiet detail/);
});

// A lane push calls these with --staged over the pushed range and every other check with --all. A check may join
// only when its --staged finds everything its --all finds for a changed set of files (checks.d/README).
test("only the slow checks whose --staged is complete declare push-range", () => {
  const dir = path.join(__dirname, "checks.d");
  const declared = fs.readdirSync(dir).filter((name) => name.endsWith(".sh") && fs.readFileSync(path.join(dir, name), "utf8").split("\n").slice(0, 10).includes("# run-checks: push-range"));
  assert.deepEqual(declared.sort(), ["10-swiftlint.sh", "11-architecture.sh", "32-arch-baseline-sites.sh", "43-formal-model.sh", "46-swiftlint-ratchet.sh", "50-functions-tests.sh"]);
});

test("every check in the real checks.d is executable in git and named <NN>-<name>.sh", () => {
  const root = path.join(__dirname, "..", "..");
  const listed = spawnSync("git", ["ls-files", "-s", "scripts/verify/checks.d"], { cwd: root, encoding: "utf8" });
  assert.equal(listed.status, 0, listed.stderr);
  const entries = listed.stdout.trim().split("\n").map((line) => ({ mode: line.split(" ")[0], name: path.basename(line.split("\t")[1]) }));
  const checks = entries.filter((entry) => entry.name !== "README");
  assert.ok(checks.length > 0, "checks.d holds no check");
  for (const { mode, name } of checks) {
    assert.match(name, /^[0-9][0-9]-[a-z0-9-]+\.sh$/);
    assert.equal(mode, "100755", `${name} is committed without the executable bit`);
  }
});

const SKIP_DEMO = 'printf "skipped: DEMO: nothing staged under data.txt\\n" > "$PARENTODO_CHECK_SKIP_DIR/$PARENTODO_CHECK_NAME"';

test("the summary names the checks that had nothing staged to judge, and a clean run keeps its line", (t) => {
  const { run } = sandbox(t, {
    "10-skips.sh": { body: SKIP_DEMO },
    "20-judges.sh": { body: 'echo "judged $1" >> "$RAN"' },
    "30-skips.sh": { body: SKIP_DEMO },
  });
  for (const [mode, what] of [["--staged", "the staged content"], ["--all", "the files on disk"]]) {
    const result = run(mode);
    assert.equal(result.status, 0, result.stderr);
    assert.equal(result.stdout, "run-checks: 3 checks passed (" + mode + " on " + what + "); 2 had nothing staged to judge: 10, 30\n");
  }
  const { run: plain } = sandbox(t, { "10-judges.sh": { body: "exit 0" } });
  assert.equal(plain("--staged").stdout, "run-checks: 1 checks passed (--staged on the staged content)\n");
});

test("a skip is one run's record: the next run of the same check, which judges, reports none", (t) => {
  const { run } = sandbox(t, { "10-once.sh": { body: 'if [ ! -e "$RAN.seen" ]; then touch "$RAN.seen"; ' + SKIP_DEMO + '; fi' } });
  const first = run("--staged");
  assert.equal(first.status, 0, first.stderr);
  assert.equal(first.stdout, "run-checks: 1 checks passed (--staged on the staged content); 1 had nothing staged to judge: 10\n");
  const second = run("--staged");
  assert.equal(second.stdout, "run-checks: 1 checks passed (--staged on the staged content)\n");
});

// Review fsched-pins r7 finding 1: a passing check's POLICY lines (a weakened formal-model policy, printed by
// check-formal-model.js through gen-cfgs.js) must reach the hook output; the runner used to drop a pass's output.
test("a passing check's POLICY lines are printed, and its other output is not", (t) => {
  const { run } = sandbox(t, {
    "10-policy.sh": { body: 'echo "noise"; echo "FORMAL_RECONCILER POLICY: K_Core loses mutant M1 (NoDuplicateChannel) (weaker)"; echo "POLICY: plain line"' },
  });
  const result = run("--staged");
  assert.equal(result.status, 0, result.stderr);
  const out = result.stdout + result.stderr;
  assert.match(out, /^FORMAL_RECONCILER POLICY: K_Core loses mutant M1 \(NoDuplicateChannel\) \(weaker\)$/m);
  assert.match(out, /^POLICY: plain line$/m);
  assert.doesNotMatch(out, /noise/);
});

test("a runner without scripts/verify/lib/tree-bytes.js refuses every snapshot mode instead of trusting the snapshot", (t) => {
  const { repo, run, lines } = sandbox(t, { "10-first.sh": { body: 'echo "first $1" >> "$RAN"' } });
  fs.rmSync(path.join(repo, "scripts", "verify", "lib", "tree-bytes.js"));
  for (const args of [["--staged"], ["--commit", "HEAD"], ["--range", "HEAD", "HEAD"]]) {
    const result = run(...args);
    assert.equal(result.status, 1, args.join(" "));
    assert.match(result.stderr, /RUN-CHECKS: the checkout of .* is not shown to hold its committed bytes.*tree-bytes\.js/);
  }
  assert.deepEqual(lines(), []);
});

// A smudge filter in the git config and info/attributes that every worktree of the repo shares rewrites what
// checkout-index writes into the snapshot. Check 10-bytes records each file of the tree it runs in whose bytes are not
// its index blob, so an empty record means no check ever ran on other bytes.
for (const mode of ["--staged", "--commit", "--range"]) {
  test(`${mode}: a smudge filter cannot hand the checks a snapshot whose bytes are not the commit's`, (t) => {
    const { repo, git, run } = sandbox(t, { "10-bytes.sh": { body: [
      'cd "$PARENTODO_CHECK_ROOT" || exit 2',
      'git ls-files -s | while read -r mode oid stage name; do',
      '  [ "$(git hash-object --no-filters "$name")" = "$oid" ] || echo "$1 $name" >> "$MISMATCH"',
      'done',
    ].join("\n") } });
    const mismatch = path.join(repo, "..", "mismatch.txt");
    const base = git("rev-parse", "HEAD");
    fs.writeFileSync(path.join(repo, "other.txt"), "x\n");
    git("add", "other.txt");
    git("commit", "-q", "-m", "chore: other");
    git("config", "filter.rw.smudge", "sed s/clean/EVIL/");
    git("config", "filter.rw.clean", "sed s/EVIL/clean/");
    fs.writeFileSync(path.join(repo, ".git", "info", "attributes"), "data.txt filter=rw\n");
    assert.equal(git("status", "--porcelain"), "");
    const args = { "--staged": ["--staged"], "--commit": ["--commit", "HEAD"], "--range": ["--range", base, "HEAD"] }[mode];
    const result = spawnSync("bash", [path.join(repo, "scripts", "verify", "run-checks.sh"), ...args], { cwd: repo, encoding: "utf8", env: { ...env, RAN: path.join(repo, "..", "ran.txt"), MISMATCH: mismatch } });
    assert.equal(fs.existsSync(mismatch) ? fs.readFileSync(mismatch, "utf8") : "", "", "a check ran on bytes that are not the index blob");
    assert.equal(result.status, 1, result.stdout);
    assert.match(result.stderr, /RUN-CHECKS: .*data\.txt.*Fix: /);
  });
}
